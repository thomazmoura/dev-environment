-- Settings per project folder, kept on this machine (not in the projects' repos), edited in
-- steward.nvim's :Steward settings (its settings/parse.lua lists the settings read here):
--
--     ${XDG_CONFIG_HOME:-~/.config}/dev-environment/project-settings.json
--
--     {
--       "version": 1,
--       "projects": {
--         "RelentlessBadger": { "sql": { "dialect": "postgres" } },
--         "~/work/client-x":  { "sql": { "dialect": "sqlserver" } }
--       }
--     }
--
-- A project's key is a path relative to the code folder (config/code_folder.lua, so one
-- entry fits machines whose code folders differ), ~/..., or absolute, as projects.json's
-- are. A file takes the settings of the deepest project holding it. Each tool reads its
-- own section: today "sql" (config/sql_dialect.lua). The file is read again when it
-- changes, so an edit applies to the next buffer checked without restarting NeoVim.
local M = {}

local VERSION = 1

-- The file as last read: its mtime and the projects, as real paths → settings
local cache = { mtime = nil, projects = {} }

function M.path()
  local config = vim.env.XDG_CONFIG_HOME or vim.fn.expand('~/.config')
  return config .. '/dev-environment/project-settings.json'
end

local function warn(message)
  vim.notify('project-settings.json: ' .. message, vim.log.levels.WARN)
end

--- A key as a real path: ~ expanded, relative ones under the code folder
local function resolve(key, root)
  local path = vim.fn.expand(vim.trim(key))
  if path:sub(1, 1) ~= '/' then path = root .. '/' .. path end
  path = vim.fs.normalize(path)
  return vim.uv.fs_realpath(path) or path
end

--- path → settings of every project the file lists; empty when it is missing or broken
local function projects()
  local file = M.path()
  local stat = vim.uv.fs_stat(file)
  if not stat then
    cache = { mtime = nil, projects = {} }
    return cache.projects
  end
  local mtime = stat.mtime.sec .. '.' .. stat.mtime.nsec
  if cache.mtime == mtime then return cache.projects end

  -- Warned once per version of the file: a broken one is no settings
  cache = { mtime = mtime, projects = {} }
  local ok, lines = pcall(vim.fn.readfile, file)
  local decoded_ok, data = pcall(vim.json.decode, ok and table.concat(lines, '\n') or '')
  if not decoded_ok or type(data) ~= 'table' then
    warn('ignored, not valid JSON')
    return cache.projects
  end
  if data.version ~= nil and data.version ~= VERSION then
    warn('ignored, version ' .. tostring(data.version) .. ' is not ' .. VERSION)
    return cache.projects
  end
  if type(data.projects) ~= 'table' then return cache.projects end

  local root = require('config.code_folder')()
  for key, settings in pairs(data.projects) do
    if type(key) == 'string' and key ~= '' and type(settings) == 'table' then
      cache.projects[resolve(key, root)] = settings
    end
  end
  return cache.projects
end

--- The `section` settings of the deepest project holding `path` (a file or folder), or nil
function M.for_path(path, section)
  path = vim.fs.normalize(path)
  -- A new file isn't there yet: its folder is, as a real path like the projects'
  local dir = vim.uv.fs_realpath(vim.fs.dirname(path))
  path = vim.uv.fs_realpath(path) or (dir and (dir .. '/' .. vim.fs.basename(path))) or path
  local best, best_length
  for project, settings in pairs(projects()) do
    local inside = path == project or vim.startswith(path, project:gsub('/$', '') .. '/')
    if inside and type(settings[section]) == 'table' and (not best_length or #project > best_length) then
      best, best_length = settings[section], #project
    end
  end
  return best
end

--- The `section` settings for the buffer's file, or for the working directory when it has none
function M.for_buffer(buf, section)
  local name = vim.api.nvim_buf_get_name(buf)
  if name == '' or name:match('^%a[%w+.-]*://') then name = vim.fn.getcwd() end
  return M.for_path(name, section)
end

return M
