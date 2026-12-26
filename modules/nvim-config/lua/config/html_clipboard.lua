-- HTML to the clipboard of the device you're typing on, as text/html, so what it is pasted in
-- (Teams, Outlook, Word) takes it formatted: <Leader>yaT's table in Inquerier's results (plugins/inquerier.lua).
--
-- "+ (config/clipboard.lua) carries text only, as does the OSC 52 it uses for other devices. Here
-- it goes to wl-copy on this machine's display, or over the link's ssh master on the linked
-- machine in front (config/front_client.lua), as config/paste_image.lua reads images; to
-- Windows's clipboard under WSL. Over a plain ssh, on the phone or in a container there is no way.
local M = {}

-- Over ssh to a linked machine: more than a round trip on the rare call that has to connect
local REMOTE_TIMEOUT_MS = 5000

local function run(cmd, opts, timeout)
  local ok, result = pcall(function() return vim.system(cmd, opts):wait(timeout) end)
  return ok and result.code == 0
end

local function to_windows(html)
  local path = vim.fn.tempname() .. '.html'
  local file = io.open(path, 'wb')
  if not file then return false end
  file:write(html)
  file:close()
  local ok, wslpath = pcall(function() return vim.system({ 'wslpath', '-w', path }, { text = true }):wait(1000) end)
  local copied = ok and wslpath.code == 0 and run({
    'powershell.exe', '-NoProfile', '-NonInteractive', '-Command',
    ("$ErrorActionPreference = 'Stop'; Set-Clipboard -AsHtml -Value (Get-Content -Raw -Encoding UTF8 -LiteralPath '%s')")
      :format((vim.trim(wslpath.stdout):gsub("'", "''"))),
  }, {}, 10000)
  os.remove(path)
  return copied
end

--- Whether the HTML got to the clipboard
---@param html string
---@return boolean
function M.copy(html)
  if vim.env.WSLENV then return to_windows(html) end

  local front_client = require('config.front_client')
  local front = front_client.get()
  if front.peer then
    -- Under sh, as the login shell may be anything; an ssh login, and a tmux server started over
    -- ssh, lack the desktop's variables. wl-copy stays in the background serving the copy, so
    -- its output is closed, or ssh would wait for it
    return run({
      'ssh', '-o', 'ControlMaster=no', '-o', 'ControlPath=' .. vim.fn.expand('~/.ssh') .. '/tmux-%C',
      '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=3', front.peer,
      "sh -c 'export XDG_RUNTIME_DIR=\"${XDG_RUNTIME_DIR:-/run/user/$(id -u)}\""
        .. " WAYLAND_DISPLAY=\"${WAYLAND_DISPLAY:-wayland-0}\"; exec wl-copy --type text/html >/dev/null 2>&1'",
    }, { stdin = html }, REMOTE_TIMEOUT_MS)
  end

  local display = front.kind == 'local' and front_client.wayland_display(front)
  if not display then return false end
  -- --foreground: it serves the copy until the next one takes over
  return (pcall(vim.system, { 'wl-copy', '--foreground', '--type', 'text/html' },
    { stdin = html, stdout = false, stderr = false, detach = true, env = { WAYLAND_DISPLAY = display } }))
end

return M
