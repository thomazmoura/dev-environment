-- <Leader>/ (<C-p>) and <Leader>* (<C-f>), telescope's find_files and live_grep, from
-- plugins/telescope.lua. In the DBUI tab (a window of the drawer in it), or inquerier.nvim's, a file that would
-- open without a database connection is listed muted (DbuiPickerMuted, Comment by default):
-- only the query location's entries named after a database and the saved queries in a
-- database's folder open ready to run (config/dbui_buffers.lua's connectable(), or Inquerier's own); the rest, as
-- .drafts/, connections.json or loose .sql files, open as plain text. Elsewhere, unchanged
local M = {}

vim.api.nvim_set_hl(0, 'DbuiPickerMuted', { link = 'Comment', default = true })

-- The drawers' filetypes, and the module telling which files connect
local DRAWERS = { dbui = 'config.dbui_buffers', inquerier = 'inquerier.queries' }

--- What tells which files connect in the current tab, by the drawer it holds; nil without one
local function connectable_here()
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local module = DRAWERS[vim.bo[vim.api.nvim_win_get_buf(win)].filetype]
    if module then return require(module).connectable end
  end
end

--- Telescope's entry maker with each entry's display muted, whole, when its file won't connect.
--- Decided when it is drawn, so only for the entries on screen, and once per file
local function muting(make, connectable)
  local known = {}
  return function(line)
    local entry = make(line)
    if not entry then return end
    local display = entry.display
    entry.display = function(e)
      local text, style = display(e)
      local path = e.path
      if known[path] == nil then known[path] = connectable(path) end
      if known[path] then return text, style end
      return text, { { { 0, #text }, 'DbuiPickerMuted' } }
    end
    return entry
  end
end

function M.find_files()
  local builtin = require('telescope.builtin')
  local connectable = connectable_here()
  if not connectable then return builtin.find_files() end
  local opts = {}
  opts.entry_maker = muting(require('telescope.make_entry').gen_from_file(opts), connectable)
  builtin.find_files(opts)
end

function M.live_grep()
  local builtin = require('telescope.builtin')
  local connectable = connectable_here()
  if not connectable then return builtin.live_grep() end
  local opts = {}
  opts.entry_maker = muting(require('telescope.make_entry').gen_from_vimgrep(opts), connectable)
  builtin.live_grep(opts)
end

return M
