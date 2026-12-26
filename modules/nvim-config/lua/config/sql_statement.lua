-- The statements of a sql buffer, for inquerier.nvim's <Leader>r (its statements hook,
-- plugins/inquerier.lua), which runs the one under the cursor.
--
-- Where a statement starts and ends comes from the buffer's dialect (config/sql_dialect.lua):
-- ScriptDom's parse for SQL Server (sqlserver-assist's sqlserver/statements, from
-- modules/sql-assist), psql's rules for Postgres (config/sql_split_postgres.lua). So a query
-- with blank lines inside runs whole, and two on one line run apart.
--
-- Pressed while sqlserver-assist is still starting (the .NET server takes a few seconds),
-- the statements come once it is ready.
local M = {}

-- How long <Leader>r waits for a starting sqlserver-assist
local START_TIMEOUT_MS = 30000

--- callback({{start, end}, ...}) with byte offsets, the end excluded, or callback(nil, error),
--- given the buffer's text, its lines' start offsets and the cursor's (row, col)
local SPLITTERS
SPLITTERS = {
  sqlserver = function(buf, lines, starts, row, col, callback)
    local client = vim.lsp.get_clients({ bufnr = buf, name = 'sqlserver_assist' })[1]
    if not client then
      -- get_clients leaves out the clients that haven't answered initialize yet
      local pending = vim.lsp.get_clients({ bufnr = buf, name = 'sqlserver_assist', _uninitialized = true })[1]
      if not pending then
        return callback(nil, 'sqlserver-assist is not running for this buffer (:checkhealth vim.lsp)')
      end
      vim.notify('Run statement: sqlserver-assist is starting, the statement runs when it is ready', vim.log.levels.INFO)
      local done = false
      local autocmd = vim.api.nvim_create_autocmd('LspAttach', {
        buffer = buf,
        callback = function(args)
          if done or args.data.client_id ~= pending.id then return end
          done = true
          SPLITTERS.sqlserver(buf, lines, starts, row, col, callback)
          return true
        end,
      })
      vim.defer_fn(function()
        if done then return end
        done = true
        pcall(vim.api.nvim_del_autocmd, autocmd)
        if not vim.api.nvim_buf_is_valid(buf) then return end
        callback(nil, ('sqlserver-assist did not start within %d s'):format(START_TIMEOUT_MS / 1000))
      end, START_TIMEOUT_MS)
      return
    end
    local position = { line = row - 1, character = vim.str_utfindex(lines[row], 'utf-16', col, false) }
    client:request('sqlserver/statements', { textDocument = { uri = vim.uri_from_bufnr(buf) }, position = position },
      function(err, ranges)
        if err then return callback(nil, err.message) end
        local function offset(p)
          local line = lines[p.line + 1] or ''
          return starts[p.line + 1] + vim.str_byteindex(line, 'utf-16', math.min(p.character, vim.str_utfindex(line, 'utf-16')), false)
        end
        callback(vim.tbl_map(function(r) return { offset(r.start), offset(r['end']) } end, ranges))
      end, buf)
  end,
  postgres = function(_, lines, _, _, _, callback)
    callback(require('config.sql_split_postgres').split(table.concat(lines, '\n')))
  end,
}

--- The lines' start offsets in the text they make together
local function line_starts(lines)
  local starts, offset = {}, 0
  for i, line in ipairs(lines) do
    starts[i] = offset
    offset = offset + #line + 1
  end
  return starts
end

--- The statements of sql, buf's text, by its dialect. cursor is { row, col }; callback({{start, end}, ...})
--- with byte offsets, the end excluded, or callback(nil, error)
function M.statements(buf, sql, cursor, callback)
  local lines = vim.split(sql, '\n', { plain = true })
  SPLITTERS[vim.b[buf].sql_dialect or 'sqlserver'](buf, lines, line_starts(lines), cursor[1], cursor[2], callback)
end

return M
