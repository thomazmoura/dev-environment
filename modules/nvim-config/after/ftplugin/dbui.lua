-- <Tab> on a buffer or saved query in DBUI's drawer opens it in the query window, as <CR>
-- does, with the cursor kept in the drawer to go on browsing (autoload/dbui_buffers.vim)
vim.keymap.set('n', '<Tab>', function() vim.fn['dbui_buffers#preview']() end,
  { buffer = true, desc = 'Preview query' })

-- The Buffers section lists the newest entries first (autoload/dbui_buffers.vim). Set here,
-- as the drawer opens: this runs before its first render
vim.fn['dbui_buffers#newest_first']()

-- SQL Server's schemas and tables are read at once, and New query on a database whose
-- connection was interrupted connects it first (autoload/dbui_buffers.vim)
vim.fn['dbui_buffers#connections']()
