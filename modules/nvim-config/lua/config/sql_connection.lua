-- Connects the SQL language servers to the database of a sql buffer's inquerier.nvim connection
-- (which hands its password over when asked). A SQL Server one:
-- - SqlToolsService (sqlserver_ls) with connection/connect, as VS Code's mssql extension
--   does. Without it the server only parses the text: with it, hover (gh, K) shows a column's
--   type and nullability, and gd on a table or view opens its CREATE script, which the server
--   writes to a temporary file;
-- - sqlserver-assist (sqlserver_assist, modules/sql-assist) with sqlserver/connection, a
--   SqlClient connection string, for "Expand *" and the join/INSERT completions.
-- A Postgres one: postgres-assist (postgres_assist, modules/sql-assist) with
-- postgres/connection, an Npgsql connection string, for the same features. postgres_lsp gets
-- none (plugins/lsp.lua turns its connection off).
-- config/sql_dialect.lua calls M.sync when it attaches the servers to a buffer, and LspAttach
-- does when one starts. A write does too: a buffer written under a new name (Inquerier moves
-- query buffers) is reopened by NeoVim under its new URI, which the servers connect again. The
-- password goes over each server's stdin only, and never while the LSP log level is DEBUG or
-- below, where NeoVim writes every message to lsp.log in plain text
local M = {}

-- Each server, in the order they are connected, and the dialect of the connections it gets
local SERVERS = { 'sqlserver_ls', 'sqlserver_assist', 'postgres_assist' }
local DIALECT = { sqlserver_ls = 'sqlserver', sqlserver_assist = 'sqlserver', postgres_assist = 'postgres' }

-- client id → buffer → { key, uri }: what it was connected to (target_of's key) and under
local connected = {}

-- Whether the warning about the LSP log level was given this session
local warned_log = false

--- A connection string of the parts ({ keyword, value }... with nil values left out), every
--- value quoted, as SqlClient and Npgsql both read them
local function join(parts)
  local function quote(value) return '"' .. (tostring(value):gsub('"', '""')) .. '"' end
  local written = {}
  for _, part in ipairs(parts) do
    if part[2] ~= nil then table.insert(written, part[1] .. '=' .. quote(part[2])) end
  end
  return table.concat(written, ';')
end

--- A SqlClient connection string from SqlToolsService's options
local function connection_string(opts)
  return join({
    { 'Server', opts.server },
    { 'Database', opts.database },
    { 'Encrypt', opts.encrypt },
    { 'TrustServerCertificate', opts.trustServerCertificate },
    { 'Application Name', opts.applicationName },
    { 'User ID', opts.user },
    { 'Password', opts.password },
  })
end

-- What each dialect's servers are connected with, from an Inquerier connection, password included
local OPTIONS = {
  sqlserver = function(connection)
    return {
      server = connection.server .. (connection.port and (',' .. connection.port) or ''),
      database = connection.database,
      user = connection.user,
      password = connection.password,
      authenticationType = 'SqlLogin',
      encrypt = ({ optional = 'Optional', strict = 'Strict' })[connection.encryption] or 'Mandatory',
      trustServerCertificate = connection.trust_certificate == true,
      applicationName = 'nvim',
    }
  end,
  postgres = function(connection)
    return {
      connection_string = join({
        { 'Host', connection.server },
        { 'Port', connection.port },
        { 'Database', connection.database },
        { 'Username', connection.user },
        { 'Password', connection.password },
        { 'SSL Mode', connection.encryption == 'optional' and 'Prefer'
          or connection.trust_certificate and 'Require' or 'VerifyFull' },
        { 'Application Name', 'nvim' },
      }),
      password = connection.password,
    }
  end,
}

--- What the buffer's servers are to be connected to: a key that changes with it, its dialect and
--- options(callback), giving what CONNECT takes, or nil. nil without a connection
local function target_of(buf)
  local connection = require('config.sql_dialect').inquerier(buf)
  if not connection then return end
  local key = table.concat({ connection.id, connection.server, connection.database or '' }, ' ')
  return key, connection.type, function(callback)
    require('inquerier').connection_for(buf, function(full)
      callback(full and OPTIONS[full.type](full))
    end)
  end
end

-- How each server is connected to a buffer's database, and disconnected from it
local CONNECT = {
  sqlserver_ls = function(client, buf, uri, opts, buffers)
    client:request('connection/connect', { ownerUri = uri, connection = { options = opts } }, function(err, accepted)
      if err or not accepted then
        buffers[buf] = nil
        vim.notify('SQL: connection refused by the language server' .. (err and (': ' .. err.message) or ''),
          vim.log.levels.WARN)
      end
    end, buf)
  end,
  sqlserver_assist = function(client, _, uri, opts)
    client:notify('sqlserver/connection', { textDocument = { uri = uri }, connectionString = connection_string(opts) })
  end,
  postgres_assist = function(client, _, uri, opts)
    client:notify('postgres/connection', { textDocument = { uri = uri }, connectionString = opts.connection_string })
  end,
}
local DISCONNECT = {
  sqlserver_ls = function(client, uri) client:notify('connection/disconnect', { ownerUri = uri }) end,
  sqlserver_assist = function(client, uri)
    client:notify('sqlserver/connection', { textDocument = { uri = uri }, connectionString = vim.NIL })
  end,
  postgres_assist = function(client, uri)
    client:notify('postgres/connection', { textDocument = { uri = uri }, connectionString = vim.NIL })
  end,
}

--- Whether NeoVim would write the messages sent, password included, to lsp.log
local function logging_messages()
  return vim.lsp.log.get_level() <= vim.log.levels.DEBUG
end

--- Connects the buffer's servers to its connection, unless they already are: the servers of
--- its dialect, the others to none
function M.sync(buf)
  local key, dialect, options = target_of(buf)
  local uri = vim.uri_from_bufnr(buf)
  for _, name in ipairs(SERVERS) do
    local client = vim.lsp.get_clients({ bufnr = buf, name = name })[1]
    local target = dialect == DIALECT[name] and key or nil
    local buffers = client and (connected[client.id] or {})
    local current = buffers and buffers[buf]
    if client and ((current and current.key) ~= target or (current and current.uri ~= uri)) then
      connected[client.id] = buffers
      if current then DISCONNECT[name](client, current.uri) end
      local wanted = target and { key = target, uri = uri } or nil
      buffers[buf] = wanted
      if wanted then
        options(function(opts)
          -- Closed or connected to another meanwhile
          if buffers[buf] ~= wanted or not vim.api.nvim_buf_is_valid(buf) then return end
          if opts and opts.password and logging_messages() then
            -- Asked again on the next sync, once the level is back up
            buffers[buf] = nil
            if not warned_log then
              warned_log = true
              vim.notify('SQL: not connecting the language servers while the LSP log level is DEBUG:'
                .. ' lsp.log would get the password', vim.log.levels.WARN)
            end
          elseif opts then
            CONNECT[name](client, buf, uri, opts, buffers)
          end
        end)
      end
    end
  end
end

function M.setup()
  vim.lsp.config('sqlserver_ls', {
    handlers = {
      -- The answer to connection/connect: a login or network error lands here
      ['connection/complete'] = function(_, result, ctx)
        -- errorMessage is null (vim.NIL, truthy) on success
        if not result or type(result.errorMessage) ~= 'string' then return end
        local buffers = connected[ctx.client_id]
        -- By the URI it was connected under: the buffer may have been renamed since
        for buf, current in pairs(buffers or {}) do
          if current.uri == result.ownerUri then buffers[buf] = nil end
        end
        vim.notify('SQL: no metadata, the language server could not connect: ' .. result.errorMessage,
          vim.log.levels.WARN)
      end,
    },
  })

  local group = vim.api.nvim_create_augroup('SqlConnection', { clear = true })
  vim.api.nvim_create_autocmd('LspAttach', {
    group = group,
    callback = function(args)
      local client = vim.lsp.get_client_by_id(args.data.client_id)
      if client and DIALECT[client.name] then M.sync(args.buf) end
    end,
  })
  -- Written under a new name: NeoVim's own BufWritePost reopens it in the servers under the
  -- new URI, unconnected. Scheduled, so that it goes first
  vim.api.nvim_create_autocmd('BufWritePost', {
    group = group,
    callback = function(args)
      local uri = vim.uri_from_bufnr(args.buf)
      for _, buffers in pairs(connected) do
        local current = buffers[args.buf]
        if current and current.uri ~= uri then
          return vim.schedule(function()
            if vim.api.nvim_buf_is_valid(args.buf) then M.sync(args.buf) end
          end)
        end
      end
    end,
  })
  -- gd on a table or view opens the CREATE script the server wrote to a temporary file:
  -- it gets the connection of the buffer gd came from (the current one while the script's is
  -- created), so its own gd, hover and <Leader>r reach the same database, as in SSMS
  vim.api.nvim_create_autocmd('BufNew', {
    group = group,
    pattern = '*/mssql_definition_*/*.sql',
    callback = function(args)
      local from = vim.api.nvim_get_current_buf()
      if from == args.buf or vim.bo[from].filetype ~= 'sql' then return end
      local connection = require('config.sql_dialect').inquerier(from)
      if not connection then return end
      -- Scheduled: once it is read
      vim.schedule(function()
        if vim.api.nvim_buf_is_valid(args.buf) then require('inquerier.queries').connect(args.buf, connection) end
      end)
    end,
  })
  vim.api.nvim_create_autocmd('LspDetach', {
    group = group,
    callback = function(args)
      -- The other dialect's servers took the buffer over, or it was closed
      local buffers = connected[args.data.client_id]
      local current = buffers and buffers[args.buf]
      if not current then return end
      buffers[args.buf] = nil
      local client = vim.lsp.get_client_by_id(args.data.client_id)
      if client and not client:is_stopped() and DISCONNECT[client.name] then
        DISCONNECT[client.name](client, current.uri)
      end
    end,
  })
end

return M
