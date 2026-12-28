-- <CR> and <Tab> on a * in a sql buffer with an Inquerier connection: "Expand *", without
-- going through <Leader>.'s menu. It is a code action of sqlserver-assist and postgres-assist
-- (modules/sql-assist), which find out whether the * is a select list's.
-- Anywhere else the keys do what they would without this: the global mapping there is at that
-- moment (a debug session's <CR>, config/dap_session_keys.lua), or Vim's own.
-- config/sql_dialect.lua calls M.attach for each sql buffer.
local M = {}

local SERVERS = { 'sqlserver_assist', 'postgres_assist' }
local ACTIONS = { ['sqlserver.expandStar'] = true, ['postgres.expandStar'] = true }

--- Whether the cursor is on a * its server could expand: b:inquerier is set only with a
--- connection, and while Inquerier is on
local function on_star(buf)
  local col = vim.api.nvim_win_get_cursor(0)[2] + 1
  if not vim.b[buf].inquerier or vim.api.nvim_get_current_line():sub(col, col) ~= '*' then return false end
  return vim.iter(SERVERS):any(function(name) return #vim.lsp.get_clients({ bufnr = buf, name = name }) > 0 end)
end

--- What the key does without the buffer's mapping
local function fallback(lhs)
  for _, map in ipairs(vim.api.nvim_get_keymap('n')) do
    if map.lhs == lhs and map.callback then return map.callback() end
  end
  vim.api.nvim_feedkeys(vim.v.count1 .. vim.keycode(lhs), 'n', false)
end

function M.attach(buf)
  for _, lhs in ipairs({ '<CR>', '<Tab>' }) do
    vim.keymap.set('n', lhs, function()
      if not on_star(buf) then return fallback(lhs) end
      vim.lsp.buf.code_action({
        apply = true,
        filter = function(action) return action.data ~= nil and ACTIONS[action.data.id] == true end,
      })
    end, { buffer = buf, desc = 'SQL: Expand * (on a *)' })
  end
end

return M
