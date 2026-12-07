-- The lowest diagnostic level shown in the code (virtual lines or text) per buffer and
-- language server, from the "diagnostics" section of project-settings.json
-- (config/project_settings.lua; edited in :Steward settings):
--
--     "default":            { "diagnostics": { "default": "warn" } },
--     "./RelentlessBadger": { "diagnostics": { "default": "hint", "postgres_lsp": "warn", "sql": "info" } }
--
-- Values: error, warn, info or hint. For a diagnostic of a server in a buffer, the first set of:
-- the project's <server name>, its <filetype>, its default; then the same in default; else hint
-- (everything). Signs, underlines and the float (<Leader>gh) keep every level. <Leader>gH
-- (plugins/lsp.lua) shows them all for a while, ignoring the levels.
local M = {}

local LEVELS = {
  error = vim.diagnostic.severity.ERROR,
  warn = vim.diagnostic.severity.WARN,
  info = vim.diagnostic.severity.INFO,
  hint = vim.diagnostic.severity.HINT,
}

-- The levels found, per buffer and namespace, for the file as read then
local cache = { version = nil, levels = {} }

--- The language server a namespace is a client's diagnostics of (nvim.lsp.<name>.<id>, with a
--- .<pull id> for pulled ones), or nil
local function server_of(namespace)
  local info = vim.diagnostic.get_namespace(namespace)
  local name = info and info.name or ''
  return name:match('^nvim%.lsp%.(.+)%.%d+$') or name:match('^nvim%.lsp%.(.+)%.%d+%.[^.]*$')
end

local function lookup(namespace, bufnr)
  local keys = {}
  local server = server_of(namespace)
  if server then table.insert(keys, server) end
  local filetype = vim.bo[bufnr].filetype
  if filetype ~= '' then table.insert(keys, filetype) end
  table.insert(keys, 'default')
  for _, layer in ipairs(require('config.project_settings').layers_for_buffer(bufnr, 'diagnostics')) do
    for _, key in ipairs(keys) do
      local level = LEVELS[type(layer[key]) == 'string' and layer[key]:lower() or '']
      if level then return level end
    end
  end
  return vim.diagnostic.severity.HINT
end

--- The lowest severity shown in the code for the namespace's diagnostics in the buffer
function M.min_severity(namespace, bufnr)
  local version = require('config.project_settings').version()
  if cache.version ~= version then cache = { version = version, levels = {} } end
  -- With the filetype and file: a buffer's can change after its diagnostics are first shown
  local key = table.concat({ bufnr, namespace, vim.bo[bufnr].filetype, vim.api.nvim_buf_get_name(bufnr) }, ':')
  local level = cache.levels[key]
  if not level then
    level = lookup(namespace, bufnr)
    cache.levels[key] = level
  end
  return level
end

return M
