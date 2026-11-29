-- Where this machine keeps its projects, as modules/tmux/scripts/code-folder.sh
-- decides: the first that exists of the setting steward.nvim writes
-- (~/.config/dev-environment/code-folder), $CODE_FOLDER, ~/code, ~/git and
-- /Git. $CODE_FOLDER alone is not enough: a shell can hand down one that does
-- not exist here (~/code on the company's machines, whose projects are in
-- /Git), and every plugin would then come from its old GitHub clone.
-- Used by config/lazy.lua (dev plugins) and config/project_settings.lua.
return function()
  local config = vim.env.XDG_CONFIG_HOME or vim.fn.expand('~/.config')
  local ok, lines = pcall(vim.fn.readfile, config .. '/dev-environment/code-folder', '', 1)
  local setting = ok and lines[1] or ''
  for _, candidate in ipairs({ setting, vim.env.CODE_FOLDER or '', '~/code', '~/git', '/Git' }) do
    if candidate ~= '' then
      local path = vim.fn.expand(candidate)
      if vim.fn.isdirectory(path) == 1 then
        return vim.fn.resolve(path)
      end
    end
  end
  return vim.fn.expand('~/code')
end
