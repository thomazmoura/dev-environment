return {
  {
    'christoomey/vim-tmux-navigator',
    lazy = false,
    init = function()
      -- Write all buffers before moving from NeoVim to a tmux pane
      vim.g.tmux_navigator_save_on_switch = 2
    end,
    config = function()
      -- tmux's C-h/j/k/l leave a zoomed pane zoomed when the key comes here
      -- (modules/tmux/common.conf), so the zoom-out is ours when the move
      -- leaves NeoVim. tmux's own zoom (prefix+Z) needs nothing: the plugin's
      -- select-pane, without -Z, drops it. A partial zoom (prefix+z) keeps the
      -- other panes in a stash window, so it is undone first, as the tmux
      -- bindings do, on all but h, which leads to the radar column it keeps.
      local function navigate(direction, command)
        if vim.env.TMUX and vim.env.TMUX_PANE and direction ~= 'h'
            and vim.fn.winnr(direction) == vim.fn.winnr() then
          -- run-shell without -b holds tmux until the panes are back
          vim.fn.system({ 'tmux', 'if-shell', '-F', '-t', vim.env.TMUX_PANE, '#{@zoomed}',
            "run-shell '$HOME/.modules/tmux/scripts/Switch-PaneZoom.sh --restore " .. vim.env.TMUX_PANE .. "'" })
        end
        vim.cmd(command)
      end
      local commands = { h = 'TmuxNavigateLeft', j = 'TmuxNavigateDown', k = 'TmuxNavigateUp', l = 'TmuxNavigateRight' }
      for direction, command in pairs(commands) do
        vim.keymap.set('n', '<C-' .. direction .. '>', function() navigate(direction, command) end,
          { desc = 'Navigate ' .. ({ h = 'left', j = 'down', k = 'up', l = 'right' })[direction] })
      end

      -- The plugin's own terminal-mode maps go through <C-w>:, which the
      -- Claude Code terminal swallows. These leave terminal mode first and
      -- flag the buffer so that coming back resumes it (config/autocmds.lua).
      local function from_terminal(direction)
        return function()
          vim.b.restore_terminal_mode = true
          navigate(direction, commands[direction])
        end
      end
      vim.keymap.set('t', '<C-h>', from_terminal('h'), { desc = 'Navigate left' })
      vim.keymap.set('t', '<C-j>', from_terminal('j'), { desc = 'Navigate down' })
      vim.keymap.set('t', '<C-k>', from_terminal('k'), { desc = 'Navigate up' })
      vim.keymap.set('t', '<C-l>', from_terminal('l'), { desc = 'Navigate right' })
      vim.keymap.set('t', '<C-Space>', '<C-\\><C-n>', { desc = 'Normal mode' })
      -- The plugin maps only normal mode. Visual mode would follow the move
      -- into another split and select from its cursor, so leave it first and
      -- keep the selection: picked up again right away when NeoVim keeps the
      -- focus (a tmux pane, or the edge), or on coming back to the split
      -- (config/autocmds.lua).
      local function from_visual(direction)
        return function()
          local window = vim.api.nvim_get_current_win()
          local selection = {
            buffer = vim.api.nvim_get_current_buf(),
            mode = vim.fn.mode(),
            anchor = vim.fn.getpos('v'),
            cursor = vim.fn.getcurpos(),
          }
          vim.cmd('normal! \27')
          navigate(direction, commands[direction])
          if vim.api.nvim_get_current_win() == window then
            require('config.autocmds').restore_selection(selection)
          else
            vim.w[window].restore_selection = selection
          end
        end
      end
      vim.keymap.set('x', '<C-h>', from_visual('h'), { desc = 'Navigate left' })
      vim.keymap.set('x', '<C-j>', from_visual('j'), { desc = 'Navigate down' })
      vim.keymap.set('x', '<C-k>', from_visual('k'), { desc = 'Navigate up' })
      vim.keymap.set('x', '<C-l>', from_visual('l'), { desc = 'Navigate right' })
    end,
  },

  -- tmux buffers <-> registers. Also on an ssh remote's tmux; WSL never used it.
  {
    'aserowy/tmux.nvim',
    cond = vim.env.TMUX ~= nil and vim.env.WSLENV == nil and not vim.g.vscode,
    event = 'VeryLazy',
    opts = {
      copy_sync = {
        enable = true,
        -- Keep the autodetected wl-copy provider for +, so text copied outside
        -- tmux (browsers and such) is still reachable through "+p
        sync_clipboard = false,
        sync_registers = true,
        -- Writing the unnamed register also writes register 0, so syncing it
        -- would clobber the last yank
        sync_unnamed = false,
        -- tmux buffers land on registers 2 to 9, leaving 0 and 1 alone
        register_offset = 2,
      },
      navigation = { enable_default_keybindings = false },
      resize = { enable_default_keybindings = false },
    },
  },
}
