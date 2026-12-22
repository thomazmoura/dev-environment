-- The whole result table under the cursor in dadbod's results, out of NeoVim
-- (after/ftplugin/dbout.lua):
--
--   yiT           CSV, header included, to the register given (the yank one by default)
--   yaT           a Markdown table, to "0 and "+: pasted in a paperboy e-mail, which pandoc turns
--                 into HTML when sending, it arrives as a formatted table
--   <Leader>yiT   the CSV to a file, its name asked with the paths completed
--   <Leader>yaT   an HTML table to the clipboard, which Teams pastes as a table
--                 (config/html_clipboard.lua); where only text can get there, the table drawn with
--                 ┌─┬─┐ lines, for a code block
--
-- The values come whole from config/dbout_compact.lua, not as its columns cut them on screen. SQL
-- Server's and Postgres's results only: others are not laid out. NULL is the text NULL, all that
-- sqlcmd and psql tell of it.
local M = {}

--- The result under the cursor ({ columns, rows, right }), its line breaks as \n; nil, saying so,
--- off one
local function current()
  local dbout = require('config.dbout_compact')
  local result = dbout.table_at(0, vim.fn.line('.'))
  if not result then
    vim.notify('dadbod: no result table under the cursor', vim.log.levels.WARN)
    return nil
  end
  local cut = false
  local function clean(values)
    return vim.tbl_map(function(value)
      if result.max and #value >= result.max and vim.fn.strchars(value) >= result.max then cut = true end
      return (value:gsub('\r\n?', '\n'))
    end, values)
  end
  local whole = { columns = clean(result.columns), rows = vim.tbl_map(clean, result.rows), right = result.right }
  if cut then
    vim.notify(('dadbod: some values may be cut at sqlcmd\'s %d characters'):format(result.max), vim.log.levels.WARN)
  end
  return whole
end

--- Every line of the table, the header first, each value through convert
local function converted(result, convert)
  local lines = { vim.tbl_map(convert, result.columns) }
  for _, row in ipairs(result.rows) do
    table.insert(lines, vim.tbl_map(convert, row))
  end
  return lines
end

--- The widest value of each column, in display cells, at least min
local function widths(lines, min)
  local result = {}
  for _, line in ipairs(lines) do
    for c, value in ipairs(line) do
      result[c] = math.max(result[c] or min, vim.api.nvim_strwidth(value))
    end
  end
  return result
end

--- values padded to widths and joined between │ (or bar), the right-aligned columns' on the left
local function padded(values, column_widths, right, bar)
  local parts = {}
  for c, value in ipairs(values) do
    local pad = (' '):rep(column_widths[c] - vim.api.nvim_strwidth(value))
    parts[c] = right[c] and pad .. value or value .. pad
  end
  return ('%s %s %s'):format(bar, table.concat(parts, (' %s '):format(bar)), bar)
end

--- RFC 4180: values with a comma, quote, line break or outer space quoted, quotes doubled
local function csv(result)
  local function field(value)
    -- A lone empty value would be a blank line, which readers skip
    if value:find('[,"\n]') or value:find('^%s') or value:find('%s$') or (value == '' and #result.columns == 1) then
      return '"' .. value:gsub('"', '""') .. '"'
    end
    return value
  end
  return table.concat(vim.tbl_map(function(line) return table.concat(line, ',') end, converted(result, field)), '\n')
end

local function escaped(text)
  return (text
    :gsub('[\\`*%[%]<>|~$]', '\\%0')
    -- An entity (&amp;), an _emphasis_ (not the _ inside a name) and an :emoji: (not a time)
    :gsub('&(#?%w+;)', '\\&%1')
    :gsub('%f[%w_]_', '\\_')
    :gsub('_%f[^%w_]', '\\_')
    :gsub(':([%w_+-]*[%a+-][%w_+-]*:)', '\\:%1')
    :gsub('\n', '<br>')
    :gsub('\t', ' '))
end

--- value as the text of a cell of a GitHub Markdown table, which pandoc's gfm reads back as it is
local function markdown_text(value)
  local out, at = {}, 1
  while true do
    -- URLs as <links>: an escape inside one would be part of it, and an OData one's $ are math
    -- without the <>. The punctuation after one is not its own
    local from, to = value:find('%f[%w]https?://[^%s<>|\\`%[%]]*[^%s<>|\\`%[%].,;:!?\'")]', at)
    table.insert(out, escaped(value:sub(at, (from or 0) - 1)))
    if not from then return table.concat(out) end
    table.insert(out, '<' .. value:sub(from, to) .. '>')
    at = to + 1
  end
end

local function markdown(result)
  local lines = converted(result, markdown_text)
  local column_widths = widths(lines, 3)
  local rule = {}
  for c, w in ipairs(column_widths) do
    rule[c] = result.right[c] and ('-'):rep(w - 1) .. ':' or ('-'):rep(w)
  end
  local out = vim.tbl_map(function(line) return padded(line, column_widths, result.right, '|') end, lines)
  table.insert(out, 2, '| ' .. table.concat(rule, ' | ') .. ' |')
  return out
end

--- The table as text, framed as config/dbout_compact.lua draws it
local function drawn(result)
  local lines = converted(result, function(value) return (value:gsub('\n', '↵'):gsub('\t', ' ')) end)
  local column_widths = widths(lines, 1)
  local function rule(left, joint, right)
    return left .. table.concat(vim.tbl_map(function(w) return ('─'):rep(w + 2) end, column_widths), joint) .. right
  end
  local out = vim.tbl_map(function(line) return padded(line, column_widths, result.right, '│') end, lines)
  table.insert(out, 1, rule('┌', '┬', '┐'))
  table.insert(out, 3, rule('├', '┼', '┤'))
  table.insert(out, rule('└', '┴', '┘'))
  return table.concat(out, '\n')
end

--- Styled on every cell, as a paste keeps inline styles only
local function html(result)
  local entities = { ['&'] = '&amp;', ['<'] = '&lt;', ['>'] = '&gt;', ['"'] = '&quot;' }
  local lines = converted(result, function(value) return (value:gsub('[&<>"]', entities):gsub('\n', '<br>')) end)
  local out = { '<meta charset="utf-8"><table border="1" style="border-collapse:collapse">' }
  for l, line in ipairs(lines) do
    local tag = l == 1 and 'th' or 'td'
    table.insert(out, '<tr>')
    for c, value in ipairs(line) do
      table.insert(out, ('<%s style="border:1px solid #999999;padding:4px 8px;text-align:%s">%s</%s>'):format(
        tag, result.right[c] and 'right' or 'left', value, tag))
    end
    table.insert(out, '</tr>')
  end
  table.insert(out, '</table>')
  return table.concat(out)
end

local function report(result, what)
  vim.notify(('%d row%s %s'):format(#result.rows, #result.rows == 1 and '' or 's', what))
end

--- Sets the register yanked to (""'s is "0, what p pastes next)
local function set(register, lines)
  if register == '"' then
    vim.fn.setreg('0', { regcontents = lines, regtype = 'V', isunnamed = true })
  else
    vim.fn.setreg(register, lines, 'V')
  end
end

--- yiT
---@param register string
function M.yank_csv(register)
  local result = current()
  if not result then return end
  set(register, vim.split(csv(result), '\n', { plain = true }))
  report(result, 'yanked as CSV')
end

--- yaT: also to the register given, when it is another
---@param register string
function M.yank_markdown(register)
  local result = current()
  if not result then return end
  local lines = markdown(result)
  set('"', lines)
  set('+', lines)
  if not register:match('^["0+]$') then set(register, lines) end
  report(result, 'yanked as a Markdown table')
end

-- Where the last CSV went, offered for the next one
local last_dir

--- <Leader>yiT
function M.save_csv()
  local result = current()
  if not result then return end
  local dir = vim.fn.fnamemodify(last_dir or vim.fn.getcwd(), ':~'):gsub('/*$', '/')
  vim.ui.input({ prompt = 'Save CSV as: ', default = dir, completion = 'file' }, function(name)
    name = vim.trim(name or '')
    if name == '' then return end
    -- Only ~ and a relative path resolved: expand() would also take the wildcards in a name
    local path = vim.fs.abspath(vim.fs.normalize(name, { expand_env = false }))
    if name:match('/$') or vim.fn.isdirectory(path) == 1 then
      vim.notify('CSV not saved: ' .. name .. ' is a folder', vim.log.levels.WARN)
      return
    end
    if not vim.fs.basename(path):match('.%.[^.]+$') then path = path .. '.csv' end
    local shown = vim.fn.fnamemodify(path, ':~')
    if vim.uv.fs_stat(path) and vim.fn.confirm(shown .. ' exists. Overwrite it?', '&Yes\n&No', 2) ~= 1 then return end

    pcall(vim.fn.mkdir, vim.fs.dirname(path), 'p')
    local file, err = io.open(path, 'wb')
    local ok = file ~= nil
    if file then
      ok, err = file:write(csv(result), '\n')
      local closed, close_err = file:close()
      if ok and not closed then ok, err = false, close_err end
    end
    if not ok then
      vim.notify('CSV not saved: ' .. tostring(err), vim.log.levels.ERROR)
      return
    end
    last_dir = vim.fs.dirname(path)
    report(result, 'saved to ' .. shown)
  end)
end

--- <Leader>yaT
function M.copy_html()
  local result = current()
  if not result then return end
  if require('config.html_clipboard').copy(html(result)) then
    report(result, 'copied as a table, to paste in Teams')
  else
    vim.fn.setreg('+', drawn(result), 'v')
    report(result, 'copied as text: only that reaches this device\'s clipboard. Paste it in a Teams code block')
  end
end

return M
