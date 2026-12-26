-- Connects the SQL language servers to a sql buffer's database: its inquerier.nvim connection's
-- (which hands its password over when asked), or its dadbod one's. A sqlserver: URL:
-- - SqlToolsService (sqlserver_ls) with connection/connect, as VS Code's mssql extension
--   does. Without it the server only parses the text: with it, hover (gh, K) shows a column's
--   type and nullability, and gd on a table or view opens its CREATE script, which the server
--   writes to a temporary file;
-- - sqlserver-assist (sqlserver_assist, modules/sql-assist) with sqlserver/connection, a
--   SqlClient connection string, for "Expand *" and the join/INSERT completions.
-- A postgres: or postgresql: URL: postgres-assist (postgres_assist, modules/sql-assist) with
-- postgres/connection, an Npgsql connection string, for the same features. postgres_lsp gets
-- none (plugins/lsp.lua turns its connection off).
-- config/sql_dialect.lua calls M.sync when it attaches the servers to a buffer, and LspAttach
-- does when one starts. A write does too: a buffer written under a new name (dbui_buffers.lua
-- moves query buffers) is reopened by NeoVim under its new URI, which the servers connect again. The password comes from config/dadbod_locksmith.lua, as it does
-- for dadbod's queries. It goes over each server's stdin only, and never while the LSP log
-- level is DEBUG or below, where NeoVim writes every message to lsp.log in plain text
local M = {}

-- Each server, in the order they are connected, and the dialect of the URLs it gets
local SERVERS = { 'sqlserver_ls', 'sqlserver_assist', 'postgres_assist' }
local DIALECT = { sqlserver_ls = 'sqlserver', sqlserver_assist = 'sqlserver', postgres_assist = 'postgres' }
local SCHEMES = { sqlserver = 'sqlserver', postgres = 'postgres', postgresql = 'postgres' }

-- dadbod's authentication= → SqlToolsService's authenticationType. The others (Azure AD
-- interactive...) take a token the server asks its client for: those buffers stay unconnected
local METHODS = { SqlPassword = 'SqlLogin', ActiveDirectoryPassword = 'ActiveDirectoryPassword' }

-- dadbod's encrypt= (sqlcmd's -N) → SqlToolsService's encrypt. Anything else, or none, is
-- Optional: encrypted when the server asks for it, as sqlcmd does by default
local ENCRYPT = { ['true'] = 'Mandatory', yes = 'Mandatory', mandatory = 'Mandatory', strict = 'Strict' }

-- client id → buffer → { url, uri } it was connected to (a dadbod URL, or an Inquerier connection's
-- id and database) and under
local connected = {}

-- Whether the warning about the LSP log level was given this session
local warned_log = false

--- SqlToolsService's connection options for a sqlserver: URL, nil when it can't connect to it
local function sqlserver_options(url)
  local parsed = vim.fn['db#url#parse'](url)
  local params = type(parsed.params) == 'table' and parsed.params or {}
  local auth = params.authentication and METHODS[params.authentication]
    or (not params.authentication and (parsed.user and 'SqlLogin' or 'Integrated'))
  if not auth then return end
  if auth ~= 'Integrated' and not parsed.password then
    url = require('config.dadbod_locksmith').with_password(url)
    if not url then return end
    parsed = vim.fn['db#url#parse'](url)
  end
  local database = (parsed.path or ''):gsub('^/', '')
  return {
    server = (parsed.host or 'localhost') .. (parsed.port and (',' .. parsed.port) or ''),
    database = database ~= '' and database or nil,
    user = parsed.user,
    password = parsed.password,
    authenticationType = auth,
    encrypt = ENCRYPT[(params.encrypt or ''):lower()] or 'Optional',
    trustServerCertificate = (params.trustServerCertificate or ''):match('^[1tTyY]') ~= nil,
    applicationName = 'nvim',
  }
end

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
  local parts = {
    { 'Server', opts.server },
    { 'Database', opts.database },
    { 'Encrypt', opts.encrypt },
    { 'TrustServerCertificate', opts.trustServerCertificate },
    { 'Application Name', opts.applicationName },
  }
  if opts.authenticationType == 'Integrated' then
    table.insert(parts, { 'Integrated Security', true })
  else
    if opts.authenticationType == 'ActiveDirectoryPassword' then
      table.insert(parts, { 'Authentication', 'Active Directory Password' })
    end
    table.insert(parts, { 'User ID', opts.user })
    table.insert(parts, { 'Password', opts.password })
  end
  return join(parts)
end

-- libpq's sslmode= → Npgsql's SSL Mode
local SSL_MODES = {
  disable = 'Disable', allow = 'Allow', prefer = 'Prefer', require = 'Require',
  ['verify-ca'] = 'VerifyCA', ['verify-full'] = 'VerifyFull',
}

--- postgres-assist's options for a postgres[ql]: URL: its Npgsql connection string, and the
--- password in it (nil when the server needs none: trust, ~/.pgpass and $PGPASSWORD, which
--- Npgsql reads as psql does). nil when no password was typed
local function postgres_options(url)
  url = require('config.dadbod_locksmith').with_password(url)
  if not url then return end
  local parsed = vim.fn['db#url#parse'](url)
  local params = type(parsed.params) == 'table' and parsed.params or {}
  local database = (parsed.path or ''):gsub('^/', '')
  -- psql's default without a host: the local server's socket
  local host = parsed.host or (vim.uv.fs_stat('/var/run/postgresql') and '/var/run/postgresql') or 'localhost'
  return {
    connection_string = join({
      { 'Host', host },
      { 'Port', parsed.port },
      { 'Database', database ~= '' and database or nil },
      { 'Username', parsed.user },
      { 'Password', parsed.password },
      { 'SSL Mode', params.sslmode and SSL_MODES[params.sslmode:lower()] },
      { 'Application Name', 'nvim' },
    }),
    password = parsed.password,
  }
end

-- The options each dialect's servers are connected with, asked once for all of them (it may
-- ask for the password); nil when they can't be connected
local OPTIONS = { sqlserver = sqlserver_options, postgres = postgres_options }

-- The same from an Inquerier connection, password included
local INQUERIER_OPTIONS = {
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
  local dialects = require('config.sql_dialect')
  local connection = dialects.inquerier(buf)
  if connection then
    return table.concat({ 'inquerier', connection.id, connection.server, connection.database or '' }, ' '), connection.type,
      function(callback)
        require('inquerier').connection_for(buf, function(full)
          callback(full and INQUERIER_OPTIONS[full.type](full))
        end)
      end
  end
  local url = dialects.dadbod_url(buf)
  if not url then return end
  require('lazy').load({ plugins = { 'vim-dadbod' } })
  url = vim.fn['db#resolve'](url)
  local dialect = SCHEMES[url:match('^(%w+):') or '']
  -- Asked once for all the dialect's servers (it may ask for the password)
  local opts
  return url, dialect, function(callback)
    if opts == nil then opts = OPTIONS[dialect](url) or false end
    callback(opts or nil)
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
  local url, dialect, options = target_of(buf)
  local uri = vim.uri_from_bufnr(buf)
  for _, name in ipairs(SERVERS) do
    local client = vim.lsp.get_clients({ bufnr = buf, name = name })[1]
    local target = dialect == DIALECT[name] and url or nil
    local buffers = client and (connected[client.id] or {})
    local current = buffers and buffers[buf]
    if client and ((current and current.url) ~= target or (current and current.uri ~= uri)) then
      connected[client.id] = buffers
      if current then DISCONNECT[name](client, current.uri) end
      local wanted = target and { url = target, uri = uri } or nil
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
      if connection then
        -- Scheduled: once it is read
        return vim.schedule(function()
          if vim.api.nvim_buf_is_valid(args.buf) then require('inquerier.queries').connect(args.buf, connection) end
        end)
      end
      vim.b[args.buf].db = require('config.sql_dialect').dadbod_url(from)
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
