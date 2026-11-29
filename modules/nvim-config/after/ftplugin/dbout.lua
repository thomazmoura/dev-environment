-- Absolute line numbers in results, not relative ones (<Leader>L still toggles them)
vim.opt_local.number = true
vim.opt_local.relativenumber = false

-- yic in dadbod's results yanks the whole value under the cursor, line breaks included, not
-- only what its column shows: config/dbout_compact.lua keeps it. Other operators, and results
-- it did not lay out, get dadbod-ui's own ic (the cell as shown)
vim.keymap.set('o', 'ic', function()
  if vim.v.operator == 'y' then
    local dbout = require('config.dbout_compact')
    -- The cursor's display column from the text: virtcol() counts showbreak's cells on a wrap
    local vcol = vim.api.nvim_strwidth(vim.api.nvim_get_current_line():sub(1, vim.fn.col('.') - 1))
    local value, _, max = dbout.value_at(0, vim.fn.line('.'), vcol)
    if value then
      value = value:gsub('\r\n', '\n')
      vim.fn.setreg(vim.v.register, value, 'c')
      if vim.v.register == '"' then vim.fn.setreg('0', value, 'c') end
      if max and vim.fn.strchars(value) >= max then
        vim.notify(('dadbod: the value may be cut at sqlcmd\'s %d characters'):format(max), vim.log.levels.WARN)
      end
      return '<Esc>'
    end
  end
  return ':call db_ui#dbout#get_cell_value()<CR>'
end, { buffer = true, expr = true, silent = true, desc = 'Cell value' })

-- dadbod-ui's ic, header yank and foreign key jump find a Postgres result's dash line by psql's
-- ---+---, but config/dbout_compact.lua lays it out as sqlcmd's, runs split by spaces: SQL
-- Server's pattern finds both. Its schemes are one dictionary per dialect, changed in place
vim.cmd([[silent! call extend(db_ui#schemas#get('postgresql'),
  \ { 'cell_line_pattern': db_ui#schemas#get('sqlserver').cell_line_pattern })]])

-- The header stays at the top while the rows scroll under it (config/dbout_pin.lua)
vim.schedule(require('config.dbout_pin').sync)

-- H and L move to the previous and next cell of the row, L on the last one to the line's end
-- (config/dbout_move.lua)
for lhs, direction in pairs({ H = -1, L = 1 }) do
  vim.keymap.set('n', lhs, function()
    local count = vim.v.count1
    if not require('config.dbout_move').move(direction, count) then
      vim.cmd.normal({ count .. lhs, bang = true })
    end
  end, { buffer = true, desc = direction < 0 and 'Previous cell' or 'Next cell' })
end
-- > and < grow and shrink the column under the cursor by a character (20> by 20), showing more
-- or less of the values cut there (config/dbout_compact.lua); the cursor stays in its cell, and
-- the window scrolls sideways to show the column's new end
for lhs, sign in pairs({ ['>'] = 1, ['<'] = -1 }) do
  vim.keymap.set('n', lhs, function()
    local line = vim.api.nvim_get_current_line()
    local vcol = vim.api.nvim_strwidth(line:sub(1, vim.fn.col('.') - 1))
    local lnum = vim.fn.line('.')
    local target, dashes, column = require('config.dbout_compact').resize(0, lnum, vcol, sign * vim.v.count1)
    if not target then return end
    -- The column's new end in view, the cursor moved along its cell when it would be left out
    target = math.max(target, require('config.dbout_move').reveal(dashes, target, column[2], true))
    -- Back from a display column to a byte, over the line laid out again
    line = vim.api.nvim_get_current_line()
    local byte, cells = 0, 0
    while byte < #line do
      local next = vim.str_utf_end(line, byte + 1) + byte + 1
      cells = cells + vim.api.nvim_strwidth(line:sub(byte + 1, next))
      if cells > target then break end
      byte = next
    end
    vim.api.nvim_win_set_cursor(0, { lnum, byte })
  end, { buffer = true, desc = sign > 0 and 'Grow the column' or 'Shrink the column' })
end
-- J and K move down and up as j and k, so shift can stay held to move between cells
vim.keymap.set('n', 'J', 'j', { buffer = true, desc = 'Cell below' })
vim.keymap.set('n', 'K', 'k', { buffer = true, desc = 'Cell above' })

-- The whole value under the cursor, JSON and HTML highlighted (config/dbout_cell.lua): <CR> in
-- a popup as big as <Leader>z's zoom, <Leader><CR> alone in a tab as <Leader>Z's. gb opens an
-- HTML cell in the browser, as gb does in the popup and in any html buffer
vim.keymap.set('n', '<CR>', function() require('config.dbout_cell').open('float') end,
  { buffer = true, desc = 'Show the cell in a popup' })
vim.keymap.set('n', '<Leader><CR>', function() require('config.dbout_cell').open('tab') end,
  { buffer = true, desc = 'Show the cell zoomed to a tab' })
vim.keymap.set('n', 'gb', function() require('config.dbout_cell').browse() end,
  { buffer = true, desc = 'Open the HTML cell in the browser' })

-- One of the earlier results of the query buffer these came from (config/dbout_history.lua)
vim.keymap.set('n', '<Leader>d?', function() require('config.dbout_history').pick() end,
  { buffer = true, desc = 'Results history' })
