-- Editor options, shared by the terminal NeoVim and the VS Code profile
local opt = vim.opt

-- Line numbers and guides
opt.number = true
opt.relativenumber = true
opt.colorcolumn = '120'
opt.signcolumn = 'yes:1'
opt.cursorline = true
-- The default fold, sign and number columns; windows without numbers keep just
-- their fold and sign columns
opt.statuscolumn = "%C%s%{%&nu || &rnu ? '%l ' : ''%}"

-- Wrapping and indentation (per-filetype exceptions live in after/ftplugin)
opt.linebreak = true
-- Wrapped rows keep their line's indentation, then an arrow. Steward puts
-- a blank before it in the windows with tree guides (its own and Workhorse's),
-- where their │ run down past the wrapped rows
opt.breakindent = true
opt.showbreak = '↪ '
opt.tabstop = 2
opt.shiftwidth = 2
opt.expandtab = true

-- Search
opt.ignorecase = true
opt.smartcase = true
opt.hlsearch = true

-- Folding through tree-sitter, open up to 8 levels deep by default
opt.foldmethod = 'expr'
opt.foldexpr = 'v:lua.vim.treesitter.foldexpr()'
opt.foldlevel = 8

-- The mode is in lualine (and noice), not the command line
opt.showmode = false
opt.laststatus = 2

-- No status bar, nor the ruler that takes its place, where NeoVim opens on a
-- plugin's own view: the Workhorse and Paperboy panes start it with
-- --cmd 'let g:no_statusline = 1' (tmux-helpers.sh's pane_kind), and lualine
-- stays unloaded (plugins/ui.lua)
if vim.g.no_statusline then
  opt.laststatus = 0
  opt.ruler = false
end

opt.mouse = 'a'
opt.termguicolors = true
-- The command line with the insert-mode bar, so <Esc> to its normal mode
-- (config/cmdline_normal.lua) shows
opt.guicursor = {
  'n-v:block',
  'c-i-ci-ve:ver25',
  'r-cr:hor20',
  'o:hor50',
  'a:blinkwait700-blinkoff400-blinkon250-Cursor/lCursor',
  'sm:block-blinkwait175-blinkoff150-blinkon175',
}
opt.fillchars:append({ vert = '│' })

-- Swap files in the repo's (git-ignored) modules/vim/swapfiles, behind the
-- ~/.local/share/nvim/site symlink; DevHelpers.psm1 cleans them from there
opt.directory = vim.fn.stdpath('data') .. '/site/swapfiles/'

opt.wildignore:append({ '*.png', '*.jpg', '*/node_modules/**', '*/bin/**', '*/obj/**' })

-- No delay on <Esc>; which-key waits the default second for the rest
opt.ttimeoutlen = 0
opt.timeout = true
opt.timeoutlen = 1000

-- Disable modelines for security reasons
opt.modeline = false
