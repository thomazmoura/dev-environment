-- Treino de discursiva, digitando a resposta como se fosse a folha da prova, que
-- comporta ~90 caracteres por linha:
--   :Discursiva          - busca fuzzy (Telescope) nas questões de todos os
--                          *discursivas.yaml do projeto (raiz git do cwd), pelo
--                          título e pelo enunciado. A escolhida abre com o enunciado
--                          numa janela de 5 linhas acima e, abaixo dela, a folha
--                          (à esquerda) e um rascunho (à direita).
--                          Na lista, a cor do texto é a chance da questão:
--                          vermelho alta, amarelo média, azul baixa
--   :Discursiva arquivo  - só a folha, com o arquivo (sem a busca)
-- Os YAML são lidos por python3 + PyYAML (lista `questoes`, com `enunciado`) em
-- discursiva_leitor.py, que antes dá um GUID a cada questão sem `id` e regrava o
-- arquivo; um `id` que já existe é usado como está.
-- Na janela da folha:
--   number e norelativenumber, nowrap (linha longa não se disfarça em duas)
--   colorcolumn na 91: a borda da folha, visível
--   todo caractere da coluna 91 em diante em vermelho (DiscursivaExcesso)
-- Não há quebra automática (textwidth=0): passar do limite fica a seu critério.
-- Nem autocomplete: o filetype `discursiva` fica fora do Copilot (plugins/ai.lua)
-- e b:completion = false desliga o blink.cmp.
-- A folha de uma questão nasce sem arquivo: o primeiro texto digitado a grava em
-- docs/study/discursivas/<aaaa-mm-dd>-<yaml>-<id>.txt, em que <yaml> é o nome do
-- arquivo sem .discursivas.yaml e <id> o id da questão, os dois exatamente como
-- estão, só com % + hexa no lugar do que não vale em nome de arquivo (/ \ : * ? "
-- < > |, controle e o próprio %). O rascunho vai ao lado, em <mesmo nome>.rascunho.txt,
-- também a partir do primeiro texto. Se a questão já tem resposta ou rascunho, de
-- qualquer dia, abre-se o mais recente em vez de criar outro. Daí em diante, folha
-- e rascunho salvam sozinhos ao sair do modo de inserção, ao sair da janela e
-- quando o NeoVim perde o foco.
-- A folha de uma questão tem as linhas da prova: 30 na Q1, 60 na Q2. Ela já abre
-- com elas (numeradas, vazias), e o que passar delas fica em vermelho, número e
-- texto. Uma linha nova no meio empurra a última: se a que sobrou além do limite
-- está vazia (e o cursor não está nela), ela some; se dd encurta a folha, linhas
-- vazias voltam ao fim. Assim aparecem sempre as 30/60 linhas válidas.
-- <Leader>dw, só na folha: grava e gera <mesmo nome>.pdf para impressão, com o texto
-- nas folhas de texto definitivo (30 linhas numeradas por folha), pelo
-- scripts/discursivas-pdf.py --resposta do projeto (Chrome headless).
-- A folha tem de 90 a 100 colunas de texto (fora a numeração): 100 enquanto
-- sobrarem 30 para o rascunho, menos até 90 numa tela estreita. Refeito a cada
-- redimensionamento do NeoVim (VimResized). O rascunho não tem numeração nem
-- limite, usa wrap e também fica sem autocomplete (filetype discursiva_rascunho,
-- fora do Copilot); fechar a folha fecha o enunciado e o rascunho.
-- O destaque é um matchadd, que é da janela e não do buffer: sincronizar() o põe
-- nas janelas que mostram a folha e o tira das que passam a mostrar outro buffer.
local M = {}

local LIMITE = 90
local ALTURA_ENUNCIADO = 5
local LARGURA_MINIMA, LARGURA_MAXIMA = 90, 100
local RASCUNHO_MINIMO = 30
local PASTA = 'docs/study/discursivas'
local LINHAS_POR_VAGA = { Q1 = 30, Q2 = 60 }
local ns_linhas = vim.api.nvim_create_namespace('DiscursivaLinhas')
local GRUPO = 'DiscursivaExcesso'

-- Cor da questão na busca, pela `chance` do YAML
local CORES_CHANCE = {
  alta = { grupo = 'DiscursivaChanceAlta', fg = '#ff5555' },
  ['média'] = { grupo = 'DiscursivaChanceMedia', fg = '#f1fa8c' },
  media = { grupo = 'DiscursivaChanceMedia', fg = '#f1fa8c' },
  baixa = { grupo = 'DiscursivaChanceBaixa', fg = '#6cb6ff' },
}

local augroup = vim.api.nvim_create_augroup('Discursiva', { clear = true })

-- Lê os YAML (gerando antes o id que faltar) e imprime as questões em JSON
local LEITOR = vim.fs.joinpath(vim.fs.dirname(debug.getinfo(1, 'S').source:sub(2)), 'discursiva_leitor.py')

local function definir_destaque()
  vim.api.nvim_set_hl(0, GRUPO, { fg = '#ff5555', bold = true })
  for _, cor in pairs(CORES_CHANCE) do
    vim.api.nvim_set_hl(0, cor.grupo, { fg = cor.fg })
  end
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

local function raiz_projeto()
  return vim.fs.root(vim.fn.getcwd(), '.git') or vim.fn.getcwd()
end

--- O texto como está, com %XX no lugar do que não vale em nome de arquivo
--- (no Linux, no Windows ou no Drive) e do próprio %, para dar para reverter
local function escapar(texto)
  return (texto:gsub('[%%/\\:%*%?"<>|%c]', function(c) return ('%%%02X'):format(c:byte()) end))
end

--- Identificador da questão no nome do arquivo: <yaml sem .discursivas.yaml>-<id>
local function identificador(q)
  local yaml = vim.fs.basename(q.arquivo):gsub('%.?discursivas%.yaml$', '')
  return (yaml ~= '' and escapar(yaml) .. '-' or '') .. escapar(q.id)
end

--- Caminho, sem a extensão, da resposta da questão: o da mais recente que já
--- existe em PASTA (folha ou rascunho, de qualquer dia), ou um novo com a data de hoje
local function base_resposta(raiz, nome)
  local pasta = ('%s/%s'):format(raiz, PASTA)
  local mais_recente
  if vim.uv.fs_stat(pasta) then
    for arquivo in vim.fs.dir(pasta) do
      local data, resto = arquivo:match('^(%d%d%d%d%-%d%d%-%d%d)%-(.+)$')
      if data and (resto == nome .. '.txt' or resto == nome .. '.rascunho.txt')
        and (not mais_recente or data > mais_recente) then
        mais_recente = data
      end
    end
  end
  return ('%s/%s-%s'):format(pasta, mais_recente or os.date('%Y-%m-%d'), nome)
end

--- Grava a folha se tiver arquivo e mudanças
local function salvar(buf)
  if not vim.api.nvim_buf_is_valid(buf) or vim.api.nvim_buf_get_name(buf) == '' then return end
  if not vim.bo[buf].modified then return end
  vim.api.nvim_buf_call(buf, function() vim.cmd('silent! update') end)
end

--- No buffer sem arquivo, o primeiro texto o grava em b:discursiva_caminho
local function gravar_primeira_vez(buf)
  if not vim.api.nvim_buf_is_valid(buf) or vim.api.nvim_buf_get_name(buf) ~= '' then return true end
  local caminho = vim.b[buf].discursiva_caminho
  if not caminho then return false end
  local linhas = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  if table.concat(linhas):match('^%s*$') then return false end
  vim.fn.mkdir(vim.fs.dirname(caminho), 'p')
  vim.api.nvim_buf_set_name(buf, caminho)
  vim.api.nvim_buf_call(buf, function() vim.cmd('silent write') end)
  vim.notify('Discursiva: gravando em ' .. vim.fn.fnamemodify(caminho, ':~:.'))
  return true
end

--- Gravação automática do buffer: ao sair do modo de inserção, da janela ou do
--- buffer e quando o NeoVim perde o foco; sem arquivo, a partir do primeiro texto
local function autosalvar(buf)
  if vim.b[buf].discursiva_autosave then return end
  vim.b[buf].discursiva_autosave = true
  if vim.api.nvim_buf_get_name(buf) == '' then
    vim.api.nvim_create_autocmd({ 'TextChangedI', 'TextChanged' }, {
      group = augroup,
      buffer = buf,
      callback = function() return gravar_primeira_vez(buf) end, -- true remove o autocmd
    })
  end
  vim.api.nvim_create_autocmd({ 'InsertLeave', 'WinLeave', 'BufLeave', 'FocusLost' }, {
    group = augroup,
    buffer = buf,
    callback = function() salvar(buf) end,
  })
end

--- Grava a folha e gera o PDF de impressão ao lado dela
local function gerar_pdf(buf)
  local arquivo = vim.api.nvim_buf_get_name(buf)
  if arquivo == '' then
    return vim.notify('Discursiva: a folha ainda não tem texto nem arquivo', vim.log.levels.WARN)
  end
  vim.api.nvim_buf_call(buf, function() vim.cmd('silent update') end)
  local raiz = raiz_projeto()
  local script = raiz .. '/scripts/discursivas-pdf.py'
  if not vim.uv.fs_stat(script) then
    return vim.notify('Discursiva: não achei ' .. script, vim.log.levels.ERROR)
  end
  local comando = { 'python3', script, '--resposta', arquivo }
  local yaml, id = vim.b[buf].discursiva_yaml, vim.b[buf].discursiva_questao
  if yaml and id then
    vim.list_extend(comando, { '--selecao', vim.fs.joinpath(raiz, yaml), '--id', id })
  elseif vim.b[buf].discursiva_vaga then
    vim.list_extend(comando, { '--vaga', vim.b[buf].discursiva_vaga })
  end
  vim.notify('Discursiva: gerando o PDF...')
  vim.system(comando, { cwd = raiz, text = true }, vim.schedule_wrap(function(r)
    if r.code ~= 0 then
      return vim.notify('Discursiva: falha ao gerar o PDF\n' .. (r.stderr or ''), vim.log.levels.ERROR)
    end
    local pdf = arquivo:gsub('%.txt$', '') .. '.pdf'
    vim.notify('Discursiva: PDF em ' .. vim.fn.fnamemodify(pdf, ':~:.'))
  end))
end

--- Configura o buffer atual como folha: sem autocomplete, com gravação automática
--- e com <Leader>dw para gerar o PDF
local function preparar_folha()
  local buf = vim.api.nvim_get_current_buf()
  vim.b.discursiva = true
  vim.b.completion = false
  vim.bo.filetype = 'discursiva'
  vim.keymap.set('n', '<Leader>dw', function() gerar_pdf(buf) end,
    { buffer = buf, desc = 'Discursiva: gerar PDF para impressão' })
  autosalvar(buf)
end

--- Mantém a folha com `total` linhas e pinta de vermelho as que passarem dele
local function ajustar_linhas(buf, total)
  if not vim.api.nvim_buf_is_valid(buf) then return end
  local cursor = 0
  if vim.api.nvim_get_current_buf() == buf then cursor = vim.api.nvim_win_get_cursor(0)[1] end
  local contagem = vim.api.nvim_buf_line_count(buf)
  local mudou = false
  -- Vazias além do limite, abaixo do cursor: sobra de uma linha nova acima
  while contagem > total and contagem > cursor
    and vim.api.nvim_buf_get_lines(buf, contagem - 1, contagem, false)[1] == '' do
    if not mudou then pcall(vim.cmd.undojoin) end
    vim.api.nvim_buf_set_lines(buf, contagem - 1, contagem, false, {})
    contagem, mudou = contagem - 1, true
  end
  if contagem < total then
    if not mudou then pcall(vim.cmd.undojoin) end
    local vazias = {}
    for _ = contagem + 1, total do table.insert(vazias, '') end
    vim.api.nvim_buf_set_lines(buf, contagem, contagem, false, vazias)
    contagem = total
  end

  vim.api.nvim_buf_clear_namespace(buf, ns_linhas, 0, -1)
  local excedentes = vim.api.nvim_buf_get_lines(buf, total, -1, false)
  for i, linha in ipairs(excedentes) do
    vim.api.nvim_buf_set_extmark(buf, ns_linhas, total + i - 1, 0, {
      end_col = #linha,
      hl_group = GRUPO,
      number_hl_group = GRUPO,
    })
  end
end

--- Limita a folha atual às linhas da vaga (Q1 = 30, Q2 = 60), se conhecida
local function limitar_linhas(vaga)
  local total = LINHAS_POR_VAGA[vaga]
  if not total then return end
  local buf = vim.api.nvim_get_current_buf()
  if vim.b.discursiva_linhas then return ajustar_linhas(buf, total) end
  vim.b.discursiva_linhas = total
  -- As linhas iniciais não entram no desfazer
  local niveis = vim.bo.undolevels
  vim.bo.undolevels = -1
  ajustar_linhas(buf, total)
  vim.bo.undolevels = niveis
  vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, {
    group = augroup,
    buffer = buf,
    callback = function() ajustar_linhas(buf, total) end,
  })
end

--- Abre o arquivo (ou um buffer novo) como folha na janela atual
---@param arquivo string|nil
function M.abrir(arquivo)
  if arquivo and arquivo ~= '' then
    vim.cmd.edit(vim.fn.fnameescape(arquivo))
  else
    vim.cmd.enew()
  end
  preparar_folha()
  sincronizar()
end

--- As questões de todos os *discursivas.yaml do projeto, ou nil e o erro
---@return table[]|nil, string|nil
local function carregar_questoes()
  local raiz = raiz_projeto()
  local busca = vim.system({ 'rg', '--files', '--glob', '*discursivas.yaml' }, { cwd = raiz, text = true }):wait()
  local arquivos = vim.split(vim.trim(busca.stdout or ''), '\n', { trimempty = true })
  if #arquivos == 0 then return nil, 'nenhum *discursivas.yaml em ' .. raiz end

  local comando = { 'python3', LEITOR }
  vim.list_extend(comando, arquivos)
  local leitura = vim.system(comando, { cwd = raiz, text = true }):wait()
  if leitura.code ~= 0 then return nil, 'falha ao ler os YAML: ' .. (leitura.stderr or '') end
  if leitura.stderr and leitura.stderr ~= '' then
    vim.notify('Discursiva: ' .. vim.trim(leitura.stderr), vim.log.levels.WARN)
  end
  local ok, questoes = pcall(vim.json.decode, leitura.stdout)
  if not ok then return nil, 'saída inválida do leitor: ' .. questoes end
  if #questoes == 0 then return nil, 'nenhuma questão com enunciado nos YAML' end
  return questoes
end

--- Linhas do enunciado com um cabeçalho (título · vaga · bloco)
local function linhas_enunciado(q)
  local cabecalho = { q.titulo or q.id }
  if q.vaga and q.vaga ~= vim.NIL then table.insert(cabecalho, q.vaga) end
  if q.bloco and q.bloco ~= vim.NIL then table.insert(cabecalho, q.bloco) end
  if type(q.chance) == 'string' then table.insert(cabecalho, 'chance ' .. q.chance) end
  local linhas = { table.concat(cabecalho, ' · '), '' }
  vim.list_extend(linhas, vim.split(q.enunciado, '\n'))
  return linhas
end

--- Largura da folha: 90 a 100 colunas de texto, além da numeração, deixando ao
--- rascunho ao lado o que sobrar (100 só enquanto ele ficar com 30 ou mais)
local function ajustar_largura(folha, rascunho)
  if not (vim.api.nvim_win_is_valid(folha) and vim.api.nvim_win_is_valid(rascunho)) then return end
  local margem = vim.fn.getwininfo(folha)[1].textoff
  local total = vim.api.nvim_win_get_width(folha) + vim.api.nvim_win_get_width(rascunho) + 1
  local texto = math.max(LARGURA_MINIMA, math.min(LARGURA_MAXIMA, total - 1 - RASCUNHO_MINIMO - margem))
  vim.api.nvim_win_set_width(folha, texto + margem)
end

--- Janela de rascunho à direita da folha: sem número, com wrap, gravado em
--- `caminho` (aberto, se já existe; senão criado no primeiro texto)
local function abrir_rascunho(folha, caminho)
  vim.api.nvim_set_current_win(folha)
  vim.cmd('rightbelow vsplit')
  local janela = vim.api.nvim_get_current_win()
  if vim.uv.fs_stat(caminho) then
    vim.cmd.edit(vim.fn.fnameescape(caminho))
  else
    vim.cmd.enew()
    vim.b.discursiva_caminho = caminho
  end
  local buf = vim.api.nvim_get_current_buf()
  vim.b[buf].completion = false
  vim.bo[buf].filetype = 'discursiva_rascunho'
  autosalvar(buf)
  vim.wo[janela].number = false
  vim.wo[janela].relativenumber = false
  vim.wo[janela].wrap = true
  vim.wo[janela].linebreak = true
  vim.wo[janela].colorcolumn = ''
  vim.wo[janela].winfixwidth = false
  vim.wo[folha].winfixwidth = true
  return janela
end

--- O enunciado numa janela de 5 linhas acima, e abaixo dele a folha (na janela
--- atual) e o rascunho à direita
local function abrir_questao(q)
  local base = base_resposta(raiz_projeto(), identificador(q))
  local resposta = base .. '.txt'
  if vim.uv.fs_stat(resposta) then
    M.abrir(resposta)
  else
    M.abrir()
    vim.b.discursiva_caminho = resposta
  end
  vim.b.discursiva_questao = q.id
  vim.b.discursiva_yaml = q.arquivo
  vim.b.discursiva_vaga = q.vaga
  limitar_linhas(q.vaga)
  local folha = vim.api.nvim_get_current_win()

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, linhas_enunciado(q))
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].modifiable = false
  vim.cmd(('aboveleft %dsplit'):format(ALTURA_ENUNCIADO))
  local janela = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(janela, buf)
  vim.wo[janela].winfixheight = true
  vim.wo[janela].wrap = true
  vim.wo[janela].linebreak = true
  vim.wo[janela].number = false
  vim.wo[janela].relativenumber = false
  vim.wo[janela].colorcolumn = ''
  vim.wo[janela].cursorline = false

  local rascunho = abrir_rascunho(folha, base .. '.rascunho.txt')
  ajustar_largura(folha, rascunho)
  local redimensionar = vim.api.nvim_create_autocmd('VimResized', {
    group = augroup,
    callback = function() ajustar_largura(folha, rascunho) end,
  })

  -- Fechar a folha fecha o enunciado e o rascunho junto
  vim.api.nvim_create_autocmd('WinClosed', {
    group = augroup,
    pattern = tostring(folha),
    once = true,
    callback = function()
      pcall(vim.api.nvim_del_autocmd, redimensionar)
      vim.schedule(function()
        for _, w in ipairs({ janela, rascunho }) do
          if vim.api.nvim_win_is_valid(w) and #vim.api.nvim_list_wins() > 1 then
            vim.api.nvim_win_close(w, true)
          end
        end
      end)
    end,
  })
  vim.api.nvim_set_current_win(folha)
end

--- Busca fuzzy nas questões e abre a escolhida
function M.escolher()
  local questoes, erro = carregar_questoes()
  if not questoes then return vim.notify('Discursiva: ' .. erro, vim.log.levels.WARN) end

  local pickers = require('telescope.pickers')
  local finders = require('telescope.finders')
  local previewers = require('telescope.previewers')
  local conf = require('telescope.config').values
  local actions = require('telescope.actions')
  local action_state = require('telescope.actions.state')

  pickers.new({}, {
    prompt_title = ('Discursivas (%d)'):format(#questoes),
    finder = finders.new_table({
      results = questoes,
      entry_maker = function(q)
        local enunciado = q.enunciado:gsub('%s+', ' ')
        local vaga = (q.vaga and q.vaga ~= vim.NIL) and q.vaga or '  '
        local texto = ('%s  %s — %s'):format(vaga, q.titulo or q.id, enunciado)
        local cor = type(q.chance) == 'string' and CORES_CHANCE[q.chance:lower()]
        return {
          value = q,
          ordinal = (q.titulo or '') .. ' ' .. enunciado,
          display = function()
            if not cor then return texto end
            return texto, { { { 0, #texto }, cor.grupo } }
          end,
        }
      end,
    }),
    sorter = conf.generic_sorter({}),
    previewer = previewers.new_buffer_previewer({
      title = 'Enunciado',
      define_preview = function(self, item)
        vim.api.nvim_buf_set_lines(self.state.bufnr, 0, -1, false, linhas_enunciado(item.value))
        vim.wo[self.state.winid].wrap = true
        vim.wo[self.state.winid].linebreak = true
      end,
    }),
    attach_mappings = function(prompt_bufnr)
      actions.select_default:replace(function()
        local item = action_state.get_selected_entry()
        actions.close(prompt_bufnr)
        if item then abrir_questao(item.value) end
      end)
      return true
    end,
  }):find()
end

definir_destaque()
vim.api.nvim_create_autocmd('ColorScheme', { group = augroup, callback = definir_destaque })
vim.api.nvim_create_autocmd({ 'BufWinEnter', 'WinEnter' }, { group = augroup, callback = sincronizar })

vim.api.nvim_create_user_command('Discursiva', function(opts)
  if opts.args ~= '' then
    M.abrir(opts.args)
  else
    M.escolher()
  end
end, { nargs = '?', complete = 'file', desc = 'Treino de discursiva: busca a questão e abre a folha (90 colunas)' })

return M
