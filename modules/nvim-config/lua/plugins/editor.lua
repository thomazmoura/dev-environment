return {
  -- File explorer, a plugin of my own: a tree of folds edited as text, as Workhorse's screens are
  -- (<Leader><Leader> or :w saves the renames, moves and deletions, once confirmed). Not lazy, so
  -- that `nvim <dir>` opens it in place of netrw. Loaded only where the code folder has its
  -- checkout: it isn't on GitHub.
  {
    'thomazmoura/drawer.nvim',
    cond = vim.fn.isdirectory(vim.fn.expand(vim.env.CODE_FOLDER or '~/code') .. '/drawer.nvim') == 1,
    lazy = false,
    dependencies = { 'nvim-tree/nvim-web-devicons' },
    keys = {
      { '<C-e>', '<cmd>Drawer toggle<cr>', desc = 'File explorer' },
      { '<Leader>e', '<cmd>Drawer toggle<cr>', desc = 'File explorer' },
      { '<Leader>E', '<cmd>Drawer open<cr>', desc = 'Focus file explorer' },
      { '<Leader><C-e>', '<cmd>Drawer reveal<cr>', desc = 'Reveal file in explorer' },
    },
    -- :Steward drawer settings edits them
    opts = {
      -- From the top. Inquerier's connections are only there while it is on; without its name, never
      sections = { 'inquerier', 'files' },
    },
  },

  {
    'mbbill/undotree',
    keys = {
      { '<Leader>u', '<cmd>UndotreeToggle<cr><cmd>UndotreeFocus<cr>', desc = 'Undo tree' },
    },
  },

  {
    'ThePrimeagen/harpoon',
    branch = 'harpoon2',
    dependencies = { 'nvim-lua/plenary.nvim' },
    keys = function()
      local function harpoon() return require('harpoon') end
      local function list() return harpoon():list() end
      local keys = {
        { '<M-h>', function() harpoon().ui:toggle_quick_menu(list()) end, desc = 'Harpoon menu' },
        { '<Leader>hm', function() list():add() end, desc = 'Harpoon: mark file' },
        { '<Leader>hd', function() list():clear() end, desc = 'Harpoon: clear marks' },
        { '<Leader>hn', function() list():next() end, desc = 'Harpoon: next' },
        { '<Leader>hN', function() list():prev() end, desc = 'Harpoon: previous' },
      }
      -- Alt+key jumps to a slot, Alt+Shift+key puts the current file in it
      local slots = { { 'j', 'J' }, { 'k', 'K' }, { 'l', 'L' }, { ';', ':' }, { 'u', 'U' }, { 'i', 'I' }, { 'o', 'O' }, { 'p', 'P' } }
      for index, slot in ipairs(slots) do
        local jump, set = slot[1], slot[2]
        local set_lhs = set == ':' and '<M-:>' or '<M-S-' .. set .. '>'
        table.insert(keys, { '<M-' .. jump .. '>', function() list():select(index) end, desc = 'Harpoon: file ' .. index })
        table.insert(keys, { set_lhs, function() list():replace_at(index) end, desc = 'Harpoon: set file ' .. index })
      end
      return keys
    end,
    config = function()
      require('harpoon'):setup()
    end,
  },

  {
    'smoka7/hop.nvim',
    keys = {
      { 'gj', function() require('hop').hint_char1({ inclusive_jump = false }) end, desc = 'Hop to char' },
      { 'gj', function() require('hop').hint_char1({ inclusive_jump = true }) end, mode = { 'x', 'o' }, desc = 'Hop to char' },
      { 'gJ', function() require('hop').hint_char1({ inclusive_jump = false }) end, mode = { 'n', 'x', 'o' }, desc = 'Hop before char' },
      { '<Leader>j', '<cmd>HopLineStartAC<cr>', desc = 'Hop to line below' },
      { '<Leader>k', '<cmd>HopLineStartBC<cr>', desc = 'Hop to line above' },
    },
    opts = {},
  },

  {
    'thomazmoura/auto-save.nvim',
    event = { 'BufReadPost', 'BufNewFile' },
    opts = {
      enabled = true,
      trigger_events = { 'InsertLeave', 'TextChanged', 'BufLeave' },
      -- Not in Workhorse buffers, where :w sends the changes to Azure DevOps, nor in the
      -- drawer, where it asks to move and delete files
      condition = function(buf)
        if not vim.api.nvim_buf_is_valid(buf) or not vim.bo[buf].modifiable then
          return false
        end
        return not vim.bo[buf].filetype:match('^workhorse')
          and vim.bo[buf].filetype ~= 'drawer'
          and not vim.api.nvim_buf_get_name(buf):find('Workhorse|', 1, true)
      end,
    },
    -- plugin/auto-save.lua turns it on with the default events before setup runs:
    -- turn it on again with these
    config = function(_, opts)
      local auto_save = require('auto-save')
      auto_save.setup(opts)
      auto_save.off()
      auto_save.on()
    end,
  },

  -- Case conversion (<Leader>s + p/c/_/-/u/...)
  {
    'arthurxavierx/vim-caser',
    event = 'VeryLazy',
    init = function()
      vim.g.caser_prefix = '<Leader>s'
    end,
  },

  -- Text objects (also under VS Code)
  {
    'wellle/targets.vim',
    cond = true,
    event = 'VeryLazy',
    init = function()
      -- Keep NeoVim's own tag and angle-bracket objects
      vim.api.nvim_create_autocmd('User', {
        pattern = 'targets#mappings#user',
        callback = function()
          vim.fn['targets#mappings#extend']({ t = vim.empty_dict(), ['<'] = vim.empty_dict(), ['>'] = vim.empty_dict() })
        end,
      })
    end,
  },
  {
    'kylechui/nvim-surround',
    cond = true,
    event = 'VeryLazy',
  },
  { 'tpope/vim-repeat', cond = true, event = 'VeryLazy' },
  { 'tpope/vim-eunuch', cond = true, event = 'VeryLazy' },

  {
    'windwp/nvim-autopairs',
    event = 'InsertEnter',
    opts = {},
  },
}
