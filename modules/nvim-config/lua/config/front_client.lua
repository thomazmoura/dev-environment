-- The terminal you're typing on, for the clipboard: config/clipboard.lua (whose
-- clipboard "+ reads and writes) and config/paste_image.lua (whether this
-- machine's clipboard is yours).
--
-- In tmux that's the session's most recently active client, read on every
-- call: the PC, the phone and this machine's own desktop take turns while
-- NeoVim runs. The client process's environment says where it came from:
--
--   termux  LC_TERMINAL=Termux -- the phone, which announces itself
--           (Termux/termux-setup.sh), as for modules/tmux/scripts/Set-PaneBackground.sh
--   remote  SSH_CONNECTION -- another machine's terminal over ssh: a linked
--           machine's Connect-Tmux.sh loop (with `peer`, its address), or a
--           plain ssh + tmux attach
--   local   neither -- a terminal on this machine's own display
--
-- The pane's environment can't tell who is typing: tmux's update-environment
-- copies SSH_CONNECTION into it from whichever client attached last. Nor does
-- it say whether this machine has a display: a tmux server started on the
-- desktop gives its panes WAYLAND_DISPLAY whoever is typing, and one started
-- over ssh (tmux-link starting tmux here, Connect-Tmux.sh --remote, or
-- `ssh <host> vtmux`) gives them none even with the desktop in front, so
-- wayland_display() asks the client, then the desktop's socket.
local M = {}

---@class FrontClient
---@field kind 'termux'|'remote'|'local'
---@field name string|nil tmux's client name (its tty), for refresh-client -t
---@field peer string|nil For a remote client that a linked machine's Connect-Tmux.sh
--- attached: that machine's ssh address, for what OSC 52 can't carry (images,
--- config/paste_image.lua)
---@field wayland string|nil For a local client: the WAYLAND_DISPLAY of the
--- terminal it runs in

--- The ssh address of the linked machine a client came from, from the name its
--- loop gave it (TMUX_LINK_CLIENT=<hostname>-<pid>-<n>) and the machine's
--- identity (<user>@<lowercased hostname>) in ~/.config/tmux-link/aliases, else
--- peers -- the lookup Send-ClipboardImage.sh's linked_peer() makes
---@param environ string
---@return string|nil
local function linked_peer(environ)
  local id = environ:match('%zTMUX_LINK_CLIENT=([^%z]+)')
  local host = id and id:match('^(.+)%-[^-]*%-[^-]*$')
  if not host then return nil end
  host = host:lower()
  if host == (vim.uv.os_gethostname():match('^[^.]+') or ''):lower() then return nil end
  local dir = (vim.env.XDG_CONFIG_HOME or vim.fn.expand('~/.config')) .. '/tmux-link/'
  for _, name in ipairs({ 'aliases', 'peers' }) do
    local ok, lines = pcall(vim.fn.readfile, dir .. name)
    for _, line in ipairs(ok and lines or {}) do
      local identity, address = line:match('^([^\t]*)\t([^\t]+)')
      if identity and identity:match('[^@]*$') == host then
        return address
      end
    end
  end
end

--- Who is typing right now
---@return FrontClient
function M.get()
  if not vim.env.TMUX then
    -- SSH_TTY, not SSH_CONNECTION: only sshd sets it, in the login it serves
    if vim.env.LC_TERMINAL == 'Termux' then return { kind = 'termux' } end
    return { kind = vim.env.SSH_TTY and 'remote' or 'local' }
  end
  local ok, result = pcall(function()
    return vim.system({ 'tmux', 'display-message', '-p', '#{client_pid} #{client_name}' }, { text = true })
      :wait(1000)
  end)
  local pid, name = (ok and result.stdout or ''):match('^(%d+) (%S+)')
  if not pid then return { kind = 'local' } end
  local file = io.open('/proc/' .. pid .. '/environ', 'rb')
  if not file then return { kind = 'local', name = name } end
  local environ = '\0' .. file:read('*a')
  file:close()
  if environ:find('\0LC_TERMINAL=Termux\0', 1, true) then
    return { kind = 'termux', name = name }
  end
  if environ:find('\0SSH_CONNECTION=', 1, true) then
    return { kind = 'remote', name = name, peer = linked_peer(environ) }
  end
  return { kind = 'local', name = name, wayland = environ:match('%zWAYLAND_DISPLAY=([^%z]+)') }
end

--- This machine's Wayland display, for wl-copy and wl-paste: the one of the
--- terminal in front when it is on this machine, else the pane's, else the
--- desktop's default socket -- the wayland-0 paste_image.lua and
--- Send-ClipboardImage.sh fall back to for a tmux server started over ssh.
--- nil with no display or no wl-clipboard (a container: OSC 52 only).
---@param front FrontClient|nil
---@return string|nil
function M.wayland_display(front)
  if vim.fn.executable('wl-copy') ~= 1 or vim.fn.executable('wl-paste') ~= 1 then return nil end
  local display = front and front.wayland or vim.env.WAYLAND_DISPLAY
  if display and display ~= '' then return display end
  local runtime = vim.env.XDG_RUNTIME_DIR
  if not runtime or runtime == '' then runtime = '/run/user/' .. vim.uv.getuid() end
  local stat = vim.uv.fs_stat(runtime .. '/wayland-0')
  return stat and stat.type == 'socket' and 'wayland-0' or nil
end

return M
