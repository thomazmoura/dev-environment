-- Markdown tables in windows that wrap, and <CR> on one to read it whole.
--
-- markview gives up on a table in a window with 'wrap' on: it draws | for the borders, and
-- once the table is about as wide as the window it leaves the raw markdown, wrapped over
-- several screen rows a line. 'wrap' is per window, so a table can't have it off on its own.
-- markview calls this module for every table instead (its `renderers` option, set in
-- plugins/ui.lua and notes.lua):
--   * a window that doesn't wrap, or a table that fits: markview's own table, drawn as with
--     'wrap' off (it fits, so it doesn't wrap anyway)
--   * a table wider than the window: its lines hidden (conceal_lines; concealed text alone
--     still takes its wrapped rows) and drawn instead as virtual lines, which never wrap, on
--     the line above it (or below, for a table on the first line): one screen row a line,
--     cut at the window's edge with a … where it goes on. The cells show their text without
--     inline styling (bold, links, code). The cursor on a hidden line shows on the next one
--     drawn, so the table's line under the cursor gets CursorLine's background
-- <CR> on a table (after/ftplugin/markdown.lua) opens it whole in a popup that doesn't wrap,
-- drawn the same way but uncut, as plain text (markview's own tables don't scroll sideways),
-- the size of <Leader>z's zoom float at most, scrolled sideways with zl/zh; <Leader><CR> opens
-- it alone in a tab, as <Leader>Z zooms (config/zoom.lua). <Esc> closes either back on the
-- table, z zooms the popup to a tab, H/L move to the previous/next cell of the row (the line's
-- end, as $, counting as one after the last) and J/K to the cell below/above (as j/k), as <CR>,
-- <Leader><CR>, H/L and J/K do on a dadbod result's cell (config/dbout_cell.lua,
-- config/dbout_move.lua, after/ftplugin/dbout.lua).
local M = {}

-- Buffer → the tables drawn here, by their first row: { mark (the virtual lines' extmark),
-- row (the line it's on), above, first, lines (their chunks), active (the line under the
-- cursor, 0 for none) }. markview's next render deletes the marks, and with them the entry
local drawn = {}

local function markview_table(buffer, item)
  require('markview.renderers.markdown').table(buffer, item)
end

--- markview's table, drawn as in a window that doesn't wrap: 'wrap' goes off for the call,
--- without the OptionSet markview re-renders on
local function markview_table_unwrapped(win, buffer, item)
  local eventignore = vim.o.eventignore
  vim.o.eventignore = 'OptionSet'
  vim.wo[win].wrap = false
  local ok, err = pcall(markview_table, buffer, item)
  vim.wo[win].wrap = true
  vim.o.eventignore = eventignore
  if not ok then error(err) end
end

--- The cells of a table line (markview's parsed row), as shown: their inline markdown
--- rendered to plain text and trimmed
local function cells(buffer, row)
  local tostring = require('markview.renderers.markdown.tostring').tostring
  local out = {}
  for _, part in ipairs(row) do
    if part.class == 'column' then
      table.insert(out, vim.trim(tostring(buffer, part.text)))
    end
  end
  return out
end

--- Each column's width (its widest cell) and the table's
local function measure(header, rows)
  local widths = {}
  for _, values in ipairs(vim.list_extend({ header }, rows)) do
    for c, value in ipairs(values) do
      widths[c] = math.max(widths[c] or 1, vim.fn.strdisplaywidth(value))
    end
  end
  -- │ cell │ cell │: a border, then each cell with a space either side and a border
  local table_width = 1
  for _, w in ipairs(widths) do table_width = table_width + w + 3 end
  return widths, table_width
end

--- text in a cell width wide, as the column is aligned
local function align(text, width, alignment)
  local space = width - vim.fn.strdisplaywidth(text)
  if alignment == 'right' then
    return (' '):rep(space) .. text
  elseif alignment == 'center' then
    local before = math.floor(space / 2)
    return (' '):rep(before) .. text .. (' '):rep(space - before)
  end
  return text .. (' '):rep(space)
end

--- chunks (virtual text) cut to width display columns, a … in the last one when cut
local function cut(chunks, width, hl)
  local total = 0
  for _, chunk in ipairs(chunks) do total = total + vim.fn.strdisplaywidth(chunk[1]) end
  if total <= width then return chunks end

  local out, used = {}, 0
  for _, chunk in ipairs(chunks) do
    local w = vim.fn.strdisplaywidth(chunk[1])
    if used + w > width - 1 then
      -- As much of this chunk as leaves a column for the …
      local text = ''
      for _, char in ipairs(vim.fn.split(chunk[1], '\\zs')) do
        local char_width = vim.fn.strdisplaywidth(char)
        if used + char_width > width - 1 then break end
        text, used = text .. char, used + char_width
      end
      if text ~= '' then table.insert(out, { text, chunk[2] }) end
      break
    end
    table.insert(out, chunk)
    used = used + w
  end
  table.insert(out, { '…', hl })
  return out
end

--- The virtual lines, with the one at index active (0 for none) on CursorLine's background
local function with_cursor(lines, active)
  if active == 0 then return lines end
  local out = vim.list_slice(lines)
  out[active] = vim.tbl_map(function(chunk)
    return { chunk[1], chunk[2] and { chunk[2], 'CursorLine' } or 'CursorLine' }
  end, lines[active])
  return out
end

--- The table's virtual lines, cut to width: the top border, its lines, the bottom border
local function table_lines(alignments, config, header, rows, widths, indent, width)
  local set_hl = require('markview.utils').set_hl
  local parts, hls = config.parts or {}, config.hl or {}
  local function part(from, index)
    return (parts[from] or {})[index] or '', set_hl((hls[from] or {})[index])
  end
  local edge_hl = set_hl((hls.row or {})[1])

  -- A line of cells, between the borders of `from` (header, row)
  local function cell_line(from, values)
    local chunks = {}
    for c, w in ipairs(widths) do
      table.insert(chunks, { part(from, c == 1 and 1 or 2) })
      table.insert(chunks, { ' ' .. align(values[c] or '', w, alignments[c]) .. ' ' })
    end
    table.insert(chunks, { part(from, 3) })
    return chunks
  end

  -- A line of borders (top, separator, bottom): left, fill, right and cross parts. The
  -- separator also shows the alignment markers, as markview does
  local function border_line(from)
    local chunks = {}
    local fill, fill_hl = part(from, 2)
    for c, w in ipairs(widths) do
      table.insert(chunks, { part(from, c == 1 and 1 or 4) })
      local alignment = from == 'separator' and alignments[c] or 'default'
      local left, right = nil, nil
      if alignment == 'left' then
        left = { parts.align_left, set_hl(hls.align_left) }
      elseif alignment == 'right' then
        right = { parts.align_right, set_hl(hls.align_right) }
      elseif alignment == 'center' and type(parts.align_center) == 'table' then
        local center_hl = type(hls.align_center) == 'table' and hls.align_center or {}
        left = { parts.align_center[1], set_hl(center_hl[1]) }
        right = { parts.align_center[2], set_hl(center_hl[2]) }
      end
      local span = w + 2 - (left and 1 or 0) - (right and 1 or 0)
      if left then table.insert(chunks, left) end
      table.insert(chunks, { fill:rep(span), fill_hl })
      if right then table.insert(chunks, right) end
    end
    table.insert(chunks, { part(from, 3) })
    return chunks
  end

  local lines = { border_line('top'), cell_line('header', header), border_line('separator') }
  for _, values in ipairs(rows) do table.insert(lines, cell_line('row', values)) end
  table.insert(lines, border_line('bottom'))
  return vim.tbl_map(function(chunks)
    local line = { { (' '):rep(indent) } }
    return vim.list_extend(line, cut(chunks, width, edge_hl))
  end, lines)
end

--- The index (in the virtual lines) of the table's line under the cursor of buffer's window, 0
--- when it's off the table
local function active_line(win, entry, count)
  local row = vim.api.nvim_win_get_cursor(win)[1] - 1
  if row < entry.first or row >= entry.first + count then return 0 end
  -- After the top border
  return row - entry.first + 2
end

--- Sets (or updates) the table's virtual lines extmark
local function place(buffer, ns, entry)
  entry.mark = vim.api.nvim_buf_set_extmark(buffer, ns, entry.row, 0, {
    id = entry.mark,
    undo_restore = false,
    invalidate = true,
    virt_lines = with_cursor(entry.lines, entry.active),
    virt_lines_above = entry.above,
  })
end

-- Buffers waiting for recheck()'s look at the window
local rechecking = {}

--- markview's signs (headings', with 'signcolumn' at auto) can widen the window's gutter in
--- the same render that cut the tables: once it's done, they're cut again if it did
local function recheck(buffer, win, text_width)
  if rechecking[buffer] then return end
  rechecking[buffer] = true
  vim.schedule(function()
    rechecking[buffer] = nil
    if not vim.api.nvim_win_is_valid(win) or vim.api.nvim_win_get_buf(win) ~= buffer then return end
    if vim.api.nvim_win_get_width(win) - vim.fn.getwininfo(win)[1].textoff ~= text_width then
      require('markview.actions').render(buffer)
    end
  end)
end

--- markview's markdown_table renderer (called without the namespace its post-render gets)
function M.render(buffer, item)
  local ns = require('markview.renderers.markdown').ns
  local first = item.range.row_start
  drawn[buffer] = drawn[buffer] or {}
  drawn[buffer][first] = nil

  local win = require('markview.utils').buf_getwin(buffer)
  if type(win) ~= 'number' or not vim.wo[win].wrap then
    return markview_table(buffer, item)
  end
  local config = require('markview.spec').get({ 'markdown', 'tables' }, { eval_args = { buffer, item } })
  if not config then return end

  local header = cells(buffer, item.header)
  local rows = {}
  for _, row in ipairs(item.rows) do table.insert(rows, cells(buffer, row)) end
  local widths, table_width = measure(header, rows)
  local line = vim.api.nvim_buf_get_lines(buffer, first, first + 1, false)[1] or ''
  local indent = vim.fn.strdisplaywidth(line:sub(1, item.range.col_start))
  local text_width = vim.api.nvim_win_get_width(win) - vim.fn.getwininfo(win)[1].textoff

  local count = 2 + #item.rows
  local last = first + count - 1
  -- Virtual lines on a hidden line are hidden too: they go below the line above the table,
  -- or above the line after it. A table alone in its buffer has neither
  local row, above
  if first > 0 then
    row, above = first - 1, false
  elseif last + 1 < vim.api.nvim_buf_line_count(buffer) then
    row, above = last + 1, true
  end
  if indent + table_width < text_width or not row then
    return markview_table_unwrapped(win, buffer, item)
  end

  for r = first, last do
    vim.api.nvim_buf_set_extmark(buffer, ns, r, 0, {
      undo_restore = false,
      invalidate = true,
      conceal_lines = '',
    })
  end
  local entry = {
    row = row,
    above = above,
    first = first,
    lines = table_lines(item.alignments, config, header, rows, widths, indent, text_width - indent),
  }
  entry.active = active_line(win, entry, count)
  place(buffer, ns, entry)
  drawn[buffer][first] = entry
  recheck(buffer, win, text_width)
end

--- The table under the cursor, from its tree-sitter nodes, if on one: { header, rows (cells
--- as shown, as M.render has them), alignments }
function M.at_cursor()
  local ok, node = pcall(vim.treesitter.get_node)
  while ok and node and node:type() ~= 'pipe_table' do
    node = node:parent()
  end
  if not ok or not node then return nil end

  local tostring = require('markview.renderers.markdown.tostring').tostring
  local buffer = vim.api.nvim_get_current_buf()
  local parsed = { rows = {}, alignments = {} }
  for child in node:iter_children() do
    local kind = child:type()
    if kind == 'pipe_table_delimiter_row' then
      for cell in child:iter_children() do
        if cell:type() == 'pipe_table_delimiter_cell' then
          local left = cell:child(0) and cell:child(0):type() == 'pipe_table_align_left'
          local last = cell:child(cell:child_count() - 1)
          local right = last and last:type() == 'pipe_table_align_right'
          table.insert(parsed.alignments,
            left and right and 'center' or left and 'left' or right and 'right' or 'default')
        end
      end
    elseif kind == 'pipe_table_header' or kind == 'pipe_table_row' then
      local values = {}
      for cell in child:iter_children() do
        if cell:type() == 'pipe_table_cell' then
          table.insert(values, vim.trim(tostring(buffer, vim.treesitter.get_node_text(cell, buffer))))
        end
      end
      if kind == 'pipe_table_header' then parsed.header = values else table.insert(parsed.rows, values) end
    end
  end
  return parsed.header and parsed or nil
end

--- The byte (0-based) of the character at display column vcol (0-based) of line, nil past its end
local function byte_at(line, vcol)
  local width, i = 0, 0
  while i < #line do
    local len = vim.str_utf_end(line, i + 1) + 1
    width = width + vim.api.nvim_strwidth(line:sub(i + 1, i + len))
    if width > vcol then return i end
    i = i + len
  end
end

--- Moves the cursor count cells left (-1) or right (1) in the popup's table, its columns widths
--- wide, onto the value's first character (the cell's first on a border line or an empty cell);
--- the line's end counts as one more cell after the last
local function move(widths, direction, count)
  -- Each cell's first display column, after its border and space (│ cell │ cell │)
  local starts, col = {}, 2
  for c, w in ipairs(widths) do
    starts[c] = col
    col = col + w + 3
  end

  local row, byte = unpack(vim.api.nvim_win_get_cursor(0))
  local line = vim.api.nvim_get_current_line()
  local vcol = vim.api.nvim_strwidth(line:sub(1, byte))
  -- The cell the cursor is in, its border before and space after included
  local current = 1
  for c, start in ipairs(starts) do
    if start - 2 <= vcol then current = c end
  end

  --- The byte a cell is moved onto: its value's first character (the cell's first on a border
  --- line or an empty cell)
  local border = row == 1 or row == 3 or row == vim.api.nvim_buf_line_count(0)
  local function landing(c)
    local first = byte_at(line, starts[c]) or 0
    local last = byte_at(line, starts[c] + widths[c]) or #line
    local blank = not border and line:sub(first + 1, last):find('%S') or nil
    return first + (blank or 1) - 1
  end

  -- The line's end, past the last cell's value, is one more cell, as in dadbod's results: L
  -- goes there from the last cell, as $, and H comes back to the last one
  local last_char = #line - 1 + vim.str_utf_start(line, #line)
  if current == #starts and byte >= last_char and byte > landing(#starts) then
    current = #starts + 1
  end
  local target = math.max(1, math.min(#starts + 1, current + direction * count))
  if target > #starts then
    vim.cmd.normal({ '$', bang = true })
  else
    vim.api.nvim_win_set_cursor(0, { row, landing(target) })
  end
end

--- The table under the cursor drawn whole as text (markview's tables don't scroll sideways), in
--- a popup that doesn't wrap, or zoomed alone in a tab; false when not on a table
---@param mode 'float'|'tab'
function M.open(mode)
  local parsed = M.at_cursor()
  if not parsed then return false end
  local origin, cursor = vim.api.nvim_get_current_win(), vim.api.nvim_win_get_cursor(0)

  local config = require('markview.spec').get({ 'markdown', 'tables' }, { eval_args = { 0, {} } }) or {}
  local widths, table_width = measure(parsed.header, parsed.rows)
  local drawn_lines = table_lines(parsed.alignments, config, parsed.header, parsed.rows, widths, 0, math.huge)

  -- The chunks as text, and their highlights as extmarks
  local buf = vim.api.nvim_create_buf(false, true)
  local texts, highlights = {}, {}
  for row, chunks in ipairs(drawn_lines) do
    local text = ''
    for _, chunk in ipairs(chunks) do
      if chunk[2] then table.insert(highlights, { row - 1, #text, #text + #chunk[1], chunk[2] }) end
      text = text .. chunk[1]
    end
    texts[row] = text
  end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, texts)
  local ns = vim.api.nvim_create_namespace('markdown_table_popup')
  for _, h in ipairs(highlights) do
    vim.api.nvim_buf_set_extmark(buf, ns, h[1], h[2], { end_col = h[3], hl_group = h[4] })
  end
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].modifiable = false
  vim.bo[buf].readonly = true

  local zoom = require('config.zoom')
  local win, leave
  if mode == 'tab' then
    zoom.open_tab(buf, origin)
    win = vim.api.nvim_get_current_win()
  else
    -- As big as the table, within the zoom float's 90%
    local float = zoom.float_config('Table')
    float.style = 'minimal'
    float.width = math.min(float.width, table_width)
    float.height = math.min(float.height, #texts)
    float.col = math.floor((vim.o.columns - 2 - float.width) / 2)
    float.row = math.floor((vim.o.lines - vim.o.cmdheight - 2 - float.height) / 2)
    win = vim.api.nvim_open_win(buf, true, float)
    -- Left any other way, it goes too: out of focus it only covers the buffer
    leave = vim.api.nvim_create_autocmd('WinLeave', {
      buffer = buf,
      once = true,
      callback = function()
        if vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_close(win, true) end
      end,
    })
  end
  vim.wo[win].wrap = false
  vim.wo[win].spell = false

  -- H and L move to the previous and next cell of the row, as in dadbod's results
  -- (config/dbout_move.lua); a count moves that many cells
  for lhs, direction in pairs({ H = -1, L = 1 }) do
    vim.keymap.set('n', lhs, function() move(widths, direction, vim.v.count1) end,
      { buffer = buf, desc = direction < 0 and 'Previous cell' or 'Next cell' })
  end
  -- J and K move to the cell below and above, as j and k, so H J K L all move by cell, as in
  -- dadbod's results (the buffer can't change, so J has no lines to join)
  vim.keymap.set('n', 'J', 'j', { buffer = buf, desc = 'Cell below' })
  vim.keymap.set('n', 'K', 'k', { buffer = buf, desc = 'Cell above' })

  -- Closed with <Esc>, from the popup or its tab, back on the table
  vim.keymap.set('n', '<Plug>(MarkdownTableClose)', function()
    if leave then pcall(vim.api.nvim_del_autocmd, leave) end
    vim.api.nvim_win_close(0, true)
    if vim.api.nvim_win_is_valid(origin) then
      vim.api.nvim_set_current_win(origin)
      pcall(vim.api.nvim_win_set_cursor, origin, cursor)
    end
  end, { buffer = buf })
  -- An expr: :nohlsearch in a function is undone when it returns
  vim.keymap.set('n', '<Esc>', function()
    return vim.v.hlsearch == 1 and '<cmd>nohlsearch<CR>' or '<Plug>(MarkdownTableClose)'
  end, { buffer = buf, expr = true, remap = true, desc = 'Clear the highlight, or close' })

  -- z zooms the popup to a tab of its own, as <Leader><CR> opens it. The popup closes only once the tab shows the
  -- buffer, which goes with its last window. In the tab, z is NeoVim's again (zz, zl...)
  vim.keymap.set('n', '<Plug>(MarkdownTableZoom)', function()
    if leave then pcall(vim.api.nvim_del_autocmd, leave) end
    zoom.open_tab(buf, origin)
    vim.wo.wrap = false
    vim.api.nvim_win_close(win, true)
  end, { buffer = buf })
  vim.keymap.set('n', 'z', function()
    return vim.api.nvim_win_get_config(0).relative == '' and 'z' or '<Plug>(MarkdownTableZoom)'
  end, { buffer = buf, expr = true, remap = true, nowait = true, desc = 'Zoom to a tab' })
  return true
end

local group = vim.api.nvim_create_augroup('MarkdownTable', { clear = true })

-- The table's line under the cursor follows it
vim.api.nvim_create_autocmd('CursorMoved', {
  group = group,
  callback = function(args)
    local tables = drawn[args.buf]
    if not tables or next(tables) == nil then return end
    local ns = require('markview.renderers.markdown').ns
    local win = vim.api.nvim_get_current_win()
    for first, entry in pairs(tables) do
      if #vim.api.nvim_buf_get_extmark_by_id(args.buf, ns, entry.mark, {}) == 0 then
        -- Cleared by markview's next render
        tables[first] = nil
      else
        local active = active_line(win, entry, #entry.lines - 2)
        if active ~= entry.active then
          entry.active = active
          place(args.buf, ns, entry)
        end
      end
    end
  end,
})

-- markview re-renders on 'wrap' changing, not on the window's width: tables are cut again
-- when a markdown window is resized
vim.api.nvim_create_autocmd('WinResized', {
  group = group,
  callback = function()
    local state = package.loaded['markview.state']
    if not state then return end
    local seen = {}
    for _, win in ipairs(vim.v.event.windows or {}) do
      local buf = vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win)
      if buf and not seen[buf] and vim.wo[win].wrap and state.buf_attached(buf) then
        seen[buf] = true
        local buf_state = state.get_buffer_state(buf, false)
        if state.enabled() and buf_state and buf_state.enable
          and require('markview.actions').in_preview_mode() then
          require('markview.actions').render(buf)
        end
      end
    end
  end,
})

return M
