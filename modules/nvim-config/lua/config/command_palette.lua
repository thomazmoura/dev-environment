-- Command palette: <C-S-p> (config/keymaps/init.lua) picks one of the actions
-- below in vim.ui.select, which telescope-ui-select shows as a Telescope picker.
-- For the actions used too rarely to deserve a key; add one by appending to
-- M.entries. legendary.nvim's replacement, as its author suggests in
-- https://github.com/mrjones2014/legendary.nvim/issues/505
local M = {}

---@class PaletteEntry
---@field text string|fun(buf:number, win:number):string
---@field on_selected fun(buf:number, win:number)

--- The buffer's file name through fnamemodify's `modifier` into the clipboard
local function copy_path(buf, modifier, what)
  local name = vim.api.nvim_buf_get_name(buf)
  if name == '' then
    return vim.notify('The buffer has no file', vim.log.levels.WARN)
  end
  local path = vim.fn.fnamemodify(name, modifier)
  vim.fn.setreg('+', path)
  vim.notify(what .. ' copied: ' .. path)
end

--- gitsigns' head for the buffer, else git's own answer from the buffer's folder
local function git_branch(buf)
  local branch = vim.b[buf].gitsigns_head or vim.g.gitsigns_head
  if branch and branch ~= '' then return branch end
  local name = vim.api.nvim_buf_get_name(buf)
  local dir = name ~= '' and vim.fn.fnamemodify(name, ':p:h') or vim.fn.getcwd()
  local result = vim.system({ 'git', '-C', dir, 'branch', '--show-current' }, { text = true }):wait()
  return result.code == 0 and vim.trim(result.stdout) or nil
end

---@type PaletteEntry[]
M.entries = {
  {
    text = ' Keymaps',
    on_selected = function() require('telescope.builtin').keymaps() end,
  },
  {
    text = ' Commands',
    on_selected = function() require('telescope.builtin').commands() end,
  },
  {
    text = ' Copy relative filepath',
    on_selected = function(buf) copy_path(buf, ':.', 'Relative filepath') end,
  },
  {
    text = ' Copy absolute filepath',
    on_selected = function(buf) copy_path(buf, ':p', 'Absolute filepath') end,
  },
  {
    text = '󰊢 Copy git branch name',
    on_selected = function(buf)
      local branch = git_branch(buf)
      if not branch or branch == '' then
        return vim.notify('Could not determine the git branch', vim.log.levels.WARN)
      end
      vim.fn.setreg('+', branch)
      vim.notify('Git branch copied: ' .. branch)
    end,
  },
}

function M.open()
  local buf = vim.api.nvim_get_current_buf()
  local win = vim.api.nvim_get_current_win()
  vim.ui.select(M.entries, {
    prompt = 'Command Palette',
    format_item = function(item --[[@as PaletteEntry]])
      if type(item.text) == 'function' then return item.text(buf, win) end
      return item.text
    end,
  }, function(choice --[[@as PaletteEntry?]])
    local callback = vim.tbl_get(choice or {}, 'on_selected')
    if type(callback) == 'function' then callback(buf, win) end
  end)
end

return M
