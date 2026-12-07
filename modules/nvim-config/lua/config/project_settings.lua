-- Settings per project, kept on this machine (not in the projects' repos), edited in
-- steward.nvim's :Steward settings (its settings/parse.lua lists the settings read here):
--
--     ${XDG_CONFIG_HOME:-~/.config}/dev-environment/project-settings.json
--
--     {
--       "version": 1,
--       "projects": {
--         "default":            { "diagnostics": { "default": "warn" } },
--         "./RelentlessBadger": { "sql": { "dialect": "postgres" },
--                                 "diagnostics": { "postgres_lsp": "hint" } },
--         "~/work/client-x":    { "sql": { "dialect": "sqlserver" } },
--         "ApolloEnv":          { "sql": { "dialect": "postgres" } }
--       }
--     }
--
-- A project's key is read as a themes.json key is (steward's themes/parse.lua, tmux's
-- themes.py):
--   Directory     path-like: it starts with / or ~, or has a /. Relative to the code folder
--                 (config/code_folder.lua, so one entry fits machines whose code folders
--                 differ; ./name for one of its folders), ~/..., or absolute, as projects.json's
--                 paths. The files in it or under it; the deepest one holding a file wins.
--   SessionName   anything else: this NeoVim's tmux session, by its name or prefix+$ label
--                 (~/.cache/tmux/session-names, from Set-SessionLabel.sh).
--   default       the settings of the files no project sets them for.
-- A section comes from the deepest Directory holding the file that has it, else from the
-- session's, else from default. Each tool reads its own section: "sql"
-- (config/sql_dialect.lua) and "diagnostics" (config/diagnostic_levels.lua, which layers a
-- project's keys over default's: layers_for_buffer). The file is read again when it changes,
-- so an edit applies to the next buffer checked without restarting NeoVim.
local M = {}

local VERSION = 1

-- The file as last read: its mtime, the Directory projects (real path → settings), the
-- SessionName ones (name → settings) and default's settings
local cache = { mtime = nil, folders = {}, sessions = {}, default = nil }

-- How long the tmux session's names are kept, in ms: a rename or new label shows after that
local SESSION_TTL = 10000
local session = { at = nil, names = {} }

function M.path()
  local config = vim.env.XDG_CONFIG_HOME or vim.fn.expand('~/.config')
  return config .. '/dev-environment/project-settings.json'
end

local function warn(message)
  vim.notify('project-settings.json: ' .. message, vim.log.levels.WARN)
end

local function path_like(key)
  local first = key:sub(1, 1)
  return first == '/' or first == '~' or key:find('/', 1, true) ~= nil
end

--- A key as a real path: ~ expanded, relative ones under the code folder
local function resolve(key, root)
  local path = vim.trim(key)
  if path == '~' or path:sub(1, 2) == '~/' then
    path = vim.fn.expand('~') .. path:sub(2)
  elseif path:sub(1, 1) ~= '/' then
    path = root .. '/' .. path
  end
  path = vim.fs.normalize(path)
  return vim.uv.fs_realpath(path) or path
end

--- The projects the file lists: { folders, sessions }; empty when it is missing or broken
local function projects()
  local file = M.path()
  local stat = vim.uv.fs_stat(file)
  if not stat then
    cache = { mtime = nil, folders = {}, sessions = {}, default = nil }
    return cache
  end
  local mtime = stat.mtime.sec .. '.' .. stat.mtime.nsec
  if cache.mtime == mtime then return cache end

  -- Warned once per version of the file: a broken one is no settings
  cache = { mtime = mtime, folders = {}, sessions = {}, default = nil }
  local ok, lines = pcall(vim.fn.readfile, file)
  local decoded_ok, data = pcall(vim.json.decode, ok and table.concat(lines, '\n') or '')
  if not decoded_ok or type(data) ~= 'table' then
    warn('ignored, not valid JSON')
    return cache
  end
  if data.version ~= nil and data.version ~= VERSION then
    warn('ignored, version ' .. tostring(data.version) .. ' is not ' .. VERSION)
    return cache
  end
  if type(data.projects) ~= 'table' then return cache end

  local root = require('config.code_folder')()
  for key, settings in pairs(data.projects) do
    if type(key) == 'string' and vim.trim(key) ~= '' and type(settings) == 'table' then
      key = vim.trim(key)
      if key == 'default' then
        cache.default = settings
      elseif path_like(key) then
        cache.folders[resolve(key, root)] = settings
      elseif not key:find('@', 1, true) then
        cache.sessions[key] = settings
      end
    end
  end
  return cache
end

--- This NeoVim's tmux session's name and its prefix+$ label, as a set; empty outside tmux
local function session_names()
  local now = vim.uv.now()
  if session.at and now - session.at < SESSION_TTL then return session.names end
  session = { at = now, names = {} }
  if not vim.env.TMUX or vim.fn.executable('tmux') == 0 then return session.names end
  local ok, result = pcall(function()
    return vim.system({ 'tmux', 'display-message', '-p', '#{session_name}' }, { text = true }):wait(1000)
  end)
  local name = ok and result.code == 0 and vim.trim(result.stdout or '') or ''
  if name == '' then return session.names end
  session.names[name] = true
  -- Set-SessionLabel.sh's file: session name, label, ssh target ('' here), folder
  local cache_home = vim.env.XDG_CACHE_HOME
  cache_home = (cache_home and cache_home ~= '') and cache_home or vim.fn.expand('~/.cache')
  local read_ok, labels = pcall(vim.fn.readfile, cache_home .. '/tmux/session-names')
  for _, line in ipairs(read_ok and labels or {}) do
    local fields = vim.split(line, '\t', { plain = true })
    if fields[1] == name and (fields[3] or '') == '' and (fields[2] or '') ~= '' then
      session.names[fields[2]] = true
    end
  end
  return session.names
end

--- The `section` settings of the deepest Directory project holding `path` (a file or folder)
--- that has it, else of this NeoVim's tmux session's SessionName project, or nil
local function project_section(path, section)
  local listed = projects()
  path = vim.fs.normalize(path)
  -- A new file isn't there yet: its folder is, as a real path like the projects'
  local dir = vim.uv.fs_realpath(vim.fs.dirname(path))
  path = vim.uv.fs_realpath(path) or (dir and (dir .. '/' .. vim.fs.basename(path))) or path
  local best, best_length
  for project, settings in pairs(listed.folders) do
    local inside = path == project or vim.startswith(path, project:gsub('/$', '') .. '/')
    if inside and type(settings[section]) == 'table' and (not best_length or #project > best_length) then
      best, best_length = settings[section], #project
    end
  end
  if best or vim.tbl_isempty(listed.sessions) then return best end
  for name in pairs(session_names()) do
    local settings = listed.sessions[name]
    if settings and type(settings[section]) == 'table' then return settings[section] end
  end
end

local function default_section(section)
  local settings = projects().default
  return settings and type(settings[section]) == 'table' and settings[section] or nil
end

--- The `section` settings for `path` (a file or folder): its project's, else default's, or nil
function M.for_path(path, section)
  return project_section(path, section) or default_section(section)
end

--- The path a buffer's settings are looked up for: its file, or the working directory when it
--- has none
local function buffer_path(buf)
  local name = vim.api.nvim_buf_get_name(buf)
  if name == '' or name:match('^%a[%w+.-]*://') then name = vim.fn.getcwd() end
  return name
end

--- The `section` settings for the buffer's file, or for the working directory when it has none
function M.for_buffer(buf, section)
  return M.for_path(buffer_path(buf), section)
end

--- The `section` settings for the buffer as layers, the most specific first: its project's,
--- then default's (either left out when it hasn't the section)
function M.layers_for_buffer(buf, section)
  local layers = {}
  local project = project_section(buffer_path(buf), section)
  if project then table.insert(layers, project) end
  local default = default_section(section)
  if default then table.insert(layers, default) end
  return layers
end

--- An id of the file as last read, which changes when it does (for callers' caches)
function M.version()
  return projects().mtime
end

return M
