return {
  'nvim-telescope/telescope.nvim',
  version = '0.2.*',
  cmd = 'Telescope',
  dependencies = {
    'nvim-lua/plenary.nvim',
    { 'nvim-telescope/telescope-fzf-native.nvim', build = 'make' },
    'nvim-telescope/telescope-ui-select.nvim',
    'nvim-telescope/telescope-dap.nvim',
  },
  -- ui-select replaces vim.ui.select, so it has to be there before the first
  -- code action rather than on the first :Telescope
  event = 'VeryLazy',
  -- Files and grep mute, with Inquerier's connections in the drawer, the files that would open without a database
  -- connection (config/inquerier_pickers.lua)
  keys = {
    { '<Leader>/', function() require('config.inquerier_pickers').find_files() end, desc = 'Find files' },
    { '<C-p>', function() require('config.inquerier_pickers').find_files() end, desc = 'Find files' },
    { '<Leader>*', function() require('config.inquerier_pickers').live_grep() end, desc = 'Grep' },
    { '<C-f>', function() require('config.inquerier_pickers').live_grep() end, desc = 'Grep' },
    { '<Leader>?', '<cmd>Telescope buffers<cr>', desc = 'Buffers' },
    { '<Leader><C-p>', '<cmd>Telescope buffers<cr>', desc = 'Buffers' },
    { '<Leader>h', '<cmd>Telescope help_tags<cr>', desc = 'Help' },
    {
      '<Leader>,',
      function()
        require('telescope.builtin').find_files({ cwd = vim.fn.expand(vim.env.CODE_FOLDER or '~/code') .. '/dotfiles' })
      end,
      desc = 'Find dotfiles',
    },
  },
  config = function()
    local find_command = { 'fd', '--type', 'file', '-L', '--hidden', '--exclude', '.git' }
    if vim.env.FZF_IGNORE_FOLDER then
      vim.list_extend(find_command, { '--exclude', vim.env.FZF_IGNORE_FOLDER })
    end

    local telescope = require('telescope')
    telescope.setup({
      pickers = {
        find_files = { find_command = find_command },
        buffers = { ignore_current_buffer = true, sort_lastused = true, sort_mru = true },
      },
      extensions = { fzf = {} },
    })
    for _, extension in ipairs({ 'fzf', 'ui-select', 'dap', 'noice' }) do
      pcall(telescope.load_extension, extension)
    end
  end,
}
