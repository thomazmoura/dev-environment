-- Inquerier: SQL Server and Postgres queries, a plugin of my own meant to replace dadbod
-- (plugins/database.lua), which stays beside it on <Leader>db. Its queries run through a .NET
-- process of its own (:Inquerier build, once and after changing its C#), so nothing it waits for
-- freezes NeoVim, and its connections and passwords are in locksmith (:Inquerier import copies
-- dadbod's). Loaded only where the code folder has its checkout: it isn't on GitHub.
--
-- They share the folders of auto-saved and saved queries. The drawer in the tab says whose a query
-- opened there is, and b:inquerier marks the buffers Inquerier took (config/dbui_buffers.lua,
-- config/sql_dialect.lua). :Steward inquerier edits the opts below
return {
  'thomazmoura/inquerier.nvim',
  cond = vim.fn.isdirectory(vim.fn.expand(vim.env.CODE_FOLDER or '~/code') .. '/inquerier.nvim') == 1,
  -- The encrypted store holding the connections and passwords, unlocked once per NeoVim
  dependencies = { 'thomazmoura/locksmith.nvim' },
  cmd = 'Inquerier',
  build = function() require('inquerier.backend').build(true) end,
  keys = {
    -- In a new tab; the tmux picker's "Inquerier (database)" pane is :Inquerier alone, its only one
    { '<Leader>DB', '<cmd>Inquerier<cr>', desc = 'Inquerier (database)' },
  },
  opts = {
    folders = {
      queries = '~/.shared/sql-queries',
      saved = '~/.shared/sql-saved-queries',
    },
    hooks = {
      -- <Leader>r's statement: ScriptDom's parse for SQL Server, psql's rules for Postgres
      statements = function(...) require('config.sql_statement').statements(...) end,
      -- <Leader>yaT, for Teams, and gb
      html_clipboard = function(html) return require('config.html_clipboard').copy(html) end,
      open_html = function(html) require('config.html_preview').open_text(html) end,
      -- <CR> and <Leader><CR> on a cell, as <Leader>z's and <Leader>Z's zoom
      float_config = function(title) return require('config.zoom').float_config(title) end,
      open_tab = function(buf, origin) require('config.zoom').open_tab(buf, origin) end,
      -- The SQL language servers of the connection's kind, connected to its database
      on_attach = function(buf) require('config.sql_dialect').refresh(buf) end,
    },
    startup = { query = 'last' },
  },
}
