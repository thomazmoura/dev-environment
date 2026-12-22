-- H and L in dadbod's results (after/ftplugin/dbout.lua) move to the previous and next cell of
-- the row, onto its value's first character (a count moves that many cells).
--
-- The cells are the runs of the dash line under the result's header, as dadbod-ui's ic reads
-- them: those config/dbout_compact.lua laid out (sqlcmd's and psql's, runs split by spaces)
-- and psql's own aligned table's (by +). They are display columns, matched to the row's text by width, so a ↵, an … or a wide
-- character before the cursor doesn't shift them. Off a result, H and L are NeoVim's. The
-- window scrolls sideways to show the whole cell moved to, not only its first character.
local M = {}

local function is_dashes(line)
  return line ~= nil and line:match('^[+|]?%-[%- +|]*$') ~= nil
end

--- The dash line of the result the line lnum is in, and its number: the line itself, the one
--- under a header, or the nearest above, up to a blank line
local function dash_line(buf, lnum)
  local function get(n) return vim.api.nvim_buf_get_lines(buf, n - 1, n, false)[1] end
  if is_dashes(get(lnum + 1)) then return get(lnum + 1), lnum + 1 end
  for n = lnum, 1, -1 do
    local line = get(n)
    if line == '' then return nil end
    if is_dashes(line) then return line, n end
  end
end

--- Scrolls the current window sideways, as little as it takes, to show display columns from to
--- to (0-based) of the result whose dash line is line dashes, and the │ after them. When they
--- don't both fit, their start wins, or their end with end_first. Measured on the dash line, as
--- wide as every column and plain ASCII, so a byte is a display column; virtcol() counts the
--- frame before it (config/dbout_compact.lua). Returns the first display column shown: one the
--- cursor must be at or after to stay in view, as NeoVim would scroll back to it
function M.reveal(dashes, from, to, end_first)
  local view = vim.fn.winsaveview()
  if vim.wo.wrap then return 0 end
  local win = vim.api.nvim_get_current_win()
  local cells = vim.api.nvim_win_get_width(win) - vim.fn.getwininfo(win)[1].textoff
  -- The frame's cells before the line's first character
  local frame = vim.fn.virtcol({ dashes, 1 }, true)[2] - 1
  local first = vim.fn.virtcol({ dashes, from + 1 }, true)[1] - 1
  -- The end of the column's last cell, 1-based: the │ after it, 0-based
  local last = vim.fn.virtcol({ dashes, to + 1 }, true)[2]
  local left = view.leftcol
  local function start() if first < left then left = first end end
  if end_first then start() end
  if last >= left + cells then left = last - cells + 1 end
  if not end_first then start() end
  if left ~= view.leftcol then vim.fn.winrestview({ leftcol = left }) end
  return math.max(0, left - frame)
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

--- Puts the cursor on the character at display column vcol (0-based) of line lnum, its last past
--- its end: how the cursor keeps its place when a result is laid out again
function M.cursor_to(lnum, vcol)
  local line = vim.api.nvim_buf_get_lines(0, lnum - 1, lnum, false)[1] or ''
  vim.api.nvim_win_set_cursor(0, { lnum, byte_at(line, vcol) or math.max(0, #line - 1) })
end

--- Moves the cursor count cells left (-1) or right (1); false off a result
function M.move(direction, count)
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  local dashes, dashes_lnum = dash_line(0, row)
  if not dashes then return false end
  local cells = {}
  for from, to in dashes:gmatch('()%-+()') do
    table.insert(cells, { from - 1, to - 2 })
  end

  local line = vim.api.nvim_get_current_line()
  local vcol = vim.api.nvim_strwidth(line:sub(1, col))
  local current = 0
  for n, cell in ipairs(cells) do
    if cell[1] <= vcol then current = n end
  end
  local target = cells[math.max(1, math.min(#cells, current + direction * count))]
  if not target then return true end

  -- Onto the value's first character, as numbers are right-aligned; the line's end when the
  -- row stops before the cell (empty values at the end are trimmed)
  local first = byte_at(line, target[1])
  if not first then
    vim.api.nvim_win_set_cursor(0, { row, math.max(0, #line - 1) })
  else
    local last = byte_at(line, target[2] + 1) or #line
    local blank = line:sub(first + 1, last):find('%S')
    vim.api.nvim_win_set_cursor(0, { row, first + (blank or 1) - 1 })
  end
  M.reveal(dashes_lnum, target[1], target[2])
  return true
end

return M
