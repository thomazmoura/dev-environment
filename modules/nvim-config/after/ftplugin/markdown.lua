vim.opt_local.spell = true
vim.opt_local.spelllang = { 'en_us', 'pt_br' }

-- <CR> on a table opens it whole in a popup that doesn't wrap, <Leader><CR> alone in a tab
-- (config/markdown_table.lua); elsewhere they are NeoVim's <CR> and the line break of
-- keymaps/common.lua. Not expr mappings, which can't open windows
vim.keymap.set('n', '<CR>', function()
  if not require('config.markdown_table').open('float') then
    vim.cmd.normal({ vim.v.count1 .. vim.keycode('<CR>'), bang = true })
  end
end, { buffer = true, desc = 'Open the table in a popup' })
vim.keymap.set('n', '<Leader><CR>', function()
  if not require('config.markdown_table').open('tab') then
    vim.cmd.normal({ vim.keycode('i<CR><Esc>'), bang = true })
  end
end, { buffer = true, desc = 'Open the table in a tab, or break the line' })
