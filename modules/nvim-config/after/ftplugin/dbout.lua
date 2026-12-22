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

-- The whole table under the cursor (config/dbout_export.lua): yiT yanks it as CSV, yaT as a
-- Markdown table for a paperboy e-mail, to "+ too. <Leader>yiT saves the CSV to a file and
-- <Leader>yaT copies a table to paste in Teams, both over the global <Leader>y ("+y). Only y
-- takes iT and aT: the results are not for editing
for lhs, spec in pairs({ iT = { 'yank_csv', 'Table (yanked as CSV)' }, aT = { 'yank_markdown', 'Table (yanked as Markdown)' } }) do
  vim.keymap.set('o', lhs, function()
    if vim.v.operator == 'y' then require('config.dbout_export')[spec[1]](vim.v.register) end
    return '<Esc>'
  end, { buffer = true, expr = true, silent = true, desc = spec[2] })
end
vim.keymap.set('n', '<Leader>yiT', function() require('config.dbout_export').save_csv() end,
  { buffer = true, desc = 'Save the table as CSV' })
vim.keymap.set('n', '<Leader>yaT', function() require('config.dbout_export').copy_html() end,
  { buffer = true, desc = 'Copy the table for Teams' })

-- dadbod-ui's ic, header yank and foreign key jump find a Postgres result's dash line by psql's
-- ---+---, but config/dbout_compact.lua lays it out as sqlcmd's, runs split by spaces: SQL
-- Server's pattern finds both. Its schemes are one dictionary per dialect, changed in place
vim.cmd([[silent! call extend(db_ui#schemas#get('postgresql'),
  \ { 'cell_line_pattern': db_ui#schemas#get('sqlserver').cell_line_pattern })]])

-- The header stays at the top while the rows scroll under it (config/dbout_pin.lua)
vim.schedule(require('config.dbout_pin').sync)

-- H and L move to the previous and next cell of the row (config/dbout_move.lua)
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
    require('config.dbout_move').cursor_to(lnum, target)
  end, { buffer = true, desc = sign > 0 and 'Grow the column' or 'Shrink the column' })
end

-- <Right> and <Left> scroll the value under the cursor a character inside its cell (20<Right>
-- by 20), <C-Right> and <C-Left> every value of its column, its header included
-- (config/dbout_compact.lua); the cursor keeps its place on screen. Off a result, NeoVim's
for lhs, spec in pairs({
  ['<Right>'] = { 1, false }, ['<Left>'] = { -1, false },
  ['<C-Right>'] = { 1, true }, ['<C-Left>'] = { -1, true },
}) do
  vim.keymap.set('n', lhs, function()
    local count = vim.v.count1
    local dbout = require('config.dbout_compact')
    local lnum = vim.fn.line('.')
    local vcol = vim.api.nvim_strwidth(vim.api.nvim_get_current_line():sub(1, vim.fn.col('.') - 1))
    local target = dbout.scroll(0, lnum, vcol, spec[1] * count, spec[2])
    if target then
      require('config.dbout_move').cursor_to(lnum, target)
    elseif not dbout.value_at(0, lnum, vcol) then
      vim.cmd.normal({ count .. vim.keycode(lhs), bang = true })
    end
  end, { buffer = true, desc = (spec[2] and 'Scroll the column' or 'Scroll the cell') .. (spec[1] > 0 and ' right' or ' left') })
end

-- Moving inside a cell onto the … in front of its value or after it (h, l, w...) scrolls it by
-- the character hidden there, the cursor onto it (config/dbout_compact.lua's follow): l walks
-- along a long value. Only within a cell, in normal mode, so j, k, H and L landing on a … don't
local follow = vim.api.nvim_create_augroup('dbout_follow', { clear = false })
vim.api.nvim_clear_autocmds({ group = follow, buffer = 0 })
vim.api.nvim_create_autocmd('CursorMoved', {
  group = follow,
  buffer = 0,
  callback = function(args)
    local lnum, col = unpack(vim.api.nvim_win_get_cursor(0))
    -- Byte columns, turned into display columns only on a …
    local last = vim.w.dbout_cursor
    vim.w.dbout_cursor = { args.buf, lnum, col }
    if not last or last[1] ~= args.buf or last[2] ~= lnum or last[3] == col then return end
    local line = vim.api.nvim_get_current_line()
    if line:sub(col + 1, col + 3) ~= '…' or vim.api.nvim_get_mode().mode ~= 'n' then return end
    local target = require('config.dbout_compact').follow(args.buf, lnum,
      vim.api.nvim_strwidth(line:sub(1, last[3])), vim.api.nvim_strwidth(line:sub(1, col)))
    if not target then return end
    require('config.dbout_move').cursor_to(lnum, target)
    vim.w.dbout_cursor = { args.buf, lnum, vim.fn.col('.') - 1 }
  end,
})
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
