-- PDFs and EPUBs open as Markdown: reading a *.pdf or *.epub (nvim x.pdf, :e, a
-- picker) fills the buffer with what its converter prints, in the background:
-- modules/pdf's pdf2md for a PDF, pandoc for an EPUB.
-- :e converts again, :w notes.md saves the Markdown.
--
-- The buffer keeps the file's name, so it must never be written: it is 'nowrite'
-- (:w and :w! fail with E382) and not modifiable (which auto-save skips too).
-- Not 'nofile', which markview doesn't render.

local formats = {
  {
    pattern = '*.[pP][dD][fF]',
    name = 'pdf2md',
    -- ~/.local/bin isn't in the PATH of a NeoVim started outside the pwsh profile
    commands = { 'pdf2md', '~/.local/bin/pdf2md' },
    args = function(file) return { '--', file } end,
    install = 'pwsh ~/.modules/pdf/Install-PdfTools.ps1',
  },
  {
    pattern = '*.[eE][pP][uU][bB]',
    name = 'pandoc',
    commands = { 'pandoc' },
    -- -raw_html drops the <span>s and <div>s the EPUB's XHTML would leave behind
    args = function(file)
      return { '--from=epub', '--to=gfm-raw_html', '--wrap=none', '--', file }
    end,
    install = 'sudo apt install pandoc',
  },
}

-- The conversion running for each buffer: only the latest one fills it
local running = {}

local function set_lines(buf, lines)
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].modified = false
end

local function stop(buf)
  local job = running[buf]
  running[buf] = nil
  if job then job:kill('sigterm') end
end

local function converter(format)
  for _, command in ipairs(format.commands) do
    command = vim.fs.normalize(command)
    if vim.fn.executable(command) == 1 then return command end
  end
end

local function open(buf, format)
  local name = vim.api.nvim_buf_get_name(buf)
  -- fugitive://, scp:// and the like have readers of their own
  if name:match('^%a[%w+.-]*://') then return end

  stop(buf)
  local bo = vim.bo[buf]
  bo.buftype = 'nowrite'
  bo.swapfile = false
  bo.undofile = false
  bo.undolevels = -1
  bo.modeline = false -- the text is whatever the file's author wrote
  set_lines(buf, { 'Converting ' .. vim.fs.basename(name):gsub('\n', ' ') .. '…' })
  bo.filetype = 'markdown'
  vim.opt_local.spell = false -- on from after/ftplugin/markdown.lua

  local command = converter(format)
  if not command then
    set_lines(buf, { format.name .. ' is not installed. To install it:', '', '    ' .. format.install })
    return
  end

  local job
  job = vim.system({ command, unpack(format.args(name)) }, { text = true }, vim.schedule_wrap(function(result)
    if running[buf] ~= job then return end
    running[buf] = nil
    if not vim.api.nvim_buf_is_loaded(buf) then return end

    local output = result.stdout
    if result.code ~= 0 or result.signal ~= 0 then
      output = result.stderr ~= '' and result.stderr or format.name .. ' failed'
    end
    set_lines(buf, vim.split((output:gsub('\n$', '')), '\n', { plain = true }))
  end))
  running[buf] = job
end

local group = vim.api.nvim_create_augroup('AsMarkdown', { clear = true })

for _, format in ipairs(formats) do
  vim.api.nvim_create_autocmd('BufReadCmd', {
    group = group,
    pattern = format.pattern,
    nested = true, -- for the FileType event
    callback = function(event) open(event.buf, format) end,
  })
end

vim.api.nvim_create_autocmd('BufWipeout', {
  group = group,
  callback = function(event) stop(event.buf) end,
})
