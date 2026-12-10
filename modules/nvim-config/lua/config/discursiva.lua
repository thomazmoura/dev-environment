-- Treino de discursiva: :Discursiva [arquivo] abre um buffer (o arquivo, ou um
-- buffer novo sem nome, que :w nome grava) para digitar a resposta como se fosse
-- a folha da prova, que comporta ~90 caracteres por linha. Na janela do buffer:
--   number e norelativenumber, nowrap (linha longa não se disfarça em duas)
--   colorcolumn na 91: a borda da folha, visível
--   todo caractere da coluna 91 em diante em vermelho (DiscursivaExcesso)
-- Não há quebra automática (textwidth=0): passar do limite fica a seu critério.
-- O destaque é um matchadd, que é da janela e não do buffer: sincronizar() o põe
-- nas janelas que mostram o buffer e o tira das que passam a mostrar outro.
local M = {}

local LIMITE = 90
local GRUPO = 'DiscursivaExcesso'

local augroup = vim.api.nvim_create_augroup('Discursiva', { clear = true })

local function definir_destaque()
  vim.api.nvim_set_hl(0, GRUPO, { fg = '#ff5555', bold = true })
end

--- O id do destaque de excesso na janela atual, se houver
local function match_atual()
  for _, m in ipairs(vim.fn.getmatches()) do
    if m.group == GRUPO then return m.id end
  end
end

--- Põe ou tira o destaque e as opções da janela atual conforme o buffer dela
local function sincronizar()
  local id = match_atual()
  if not vim.b.discursiva then
    if id then vim.fn.matchdelete(id) end
    return
  end
  vim.opt_local.number = true
  vim.opt_local.relativenumber = false
  vim.opt_local.wrap = false
  vim.opt_local.colorcolumn = tostring(LIMITE + 1)
  vim.opt_local.textwidth = 0
  vim.opt_local.formatoptions:remove('t')
  if not id then
    vim.fn.matchadd(GRUPO, ([[\%%>%dv.]]):format(LIMITE))
  end
end

--- Abre o arquivo (ou um buffer novo) como discursiva na janela atual
---@param arquivo string|nil
function M.abrir(arquivo)
  if arquivo and arquivo ~= '' then
    vim.cmd.edit(vim.fn.fnameescape(arquivo))
  else
    vim.cmd.enew()
  end
  vim.b.discursiva = true
  sincronizar()
end

definir_destaque()
vim.api.nvim_create_autocmd('ColorScheme', { group = augroup, callback = definir_destaque })
vim.api.nvim_create_autocmd({ 'BufWinEnter', 'WinEnter' }, { group = augroup, callback = sincronizar })

vim.api.nvim_create_user_command('Discursiva', function(opts)
  M.abrir(opts.args)
end, { nargs = '?', complete = 'file', desc = 'Abre um buffer de treino de discursiva (90 colunas)' })

return M
