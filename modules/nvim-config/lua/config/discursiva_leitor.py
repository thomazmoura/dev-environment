"""Leitor dos *discursivas.yaml para o :Discursiva (config/discursiva.lua).

Uso: python3 discursiva_leitor.py arquivo.discursivas.yaml [...]

Para cada arquivo, a questão (item de `questoes`) sem `id`, ou com `id` vazio,
ganha um GUID novo, e o arquivo é regravado antes da leitura. A inserção é feita
no texto, na linha do item, para não reformatar o resto do YAML. Ids repetidos
só geram aviso. Imprime em JSON as questões com enunciado; avisos vão para stderr.
"""
import json
import sys
import uuid
from collections import Counter

import yaml


def vazio(valor):
    return valor is None or (isinstance(valor, str) and not valor.strip())


def gerar_ids(caminho, texto):
    """O texto com um GUID em cada questão sem id e quantos foram gerados."""
    raiz = yaml.compose(texto)
    if not isinstance(raiz, yaml.MappingNode):
        return texto, 0
    questoes = next((v for k, v in raiz.value if k.value == 'questoes'), None)
    if not isinstance(questoes, yaml.SequenceNode):
        return texto, 0

    linhas = texto.split('\n')
    edicoes = []  # (linha, função que reescreve a linha)
    for item in questoes.value:
        if not isinstance(item, yaml.MappingNode):
            continue
        chave_id = next(((k, v) for k, v in item.value if k.value == 'id'), None)
        if chave_id is None:
            linha, coluna = item.start_mark.line, item.start_mark.column
            edicoes.append((linha, lambda l, c=coluna: f'{l[:c]}id: {uuid.uuid4()}\n{" " * c}{l[c:]}'))
        elif isinstance(chave_id[1], yaml.ScalarNode) and vazio(chave_id[1].value):
            linha, coluna = chave_id[0].start_mark.line, chave_id[0].start_mark.column
            edicoes.append((linha, lambda l, c=coluna: f'{l[:c]}id: {uuid.uuid4()}'))

    for linha, reescrever in sorted(edicoes, key=lambda e: e[0], reverse=True):
        linhas[linha] = reescrever(linhas[linha])
    return '\n'.join(linhas), len(edicoes)


def ler(caminho):
    with open(caminho, encoding='utf-8') as f:
        texto = f.read()
    novo, gerados = gerar_ids(caminho, texto)
    if gerados:
        dados = yaml.safe_load(novo)  # confere antes de gravar
        if any(isinstance(q, dict) and vazio(q.get('id')) for q in (dados or {}).get('questoes') or []):
            raise ValueError('falha ao gerar os ids; arquivo não alterado')
        with open(caminho, 'w', encoding='utf-8') as f:
            f.write(novo)
        print(f'{caminho}: {gerados} id(s) gerado(s)', file=sys.stderr)
    else:
        dados = yaml.safe_load(texto)
    return dados or {}


def main():
    saida = []
    for caminho in sys.argv[1:]:
        try:
            dados = ler(caminho)
        except Exception as erro:
            print(f'{caminho}: {erro}', file=sys.stderr)
            continue
        questoes = [q for q in dados.get('questoes') or [] if isinstance(q, dict)]
        repetidos = [i for i, n in Counter(str(q.get('id')) for q in questoes).items() if n > 1]
        if repetidos:
            print(f'{caminho}: ids repetidos: {", ".join(repetidos)}', file=sys.stderr)
        for q in questoes:
            if not q.get('enunciado'):
                continue
            item = {k: q.get(k) for k in ('id', 'vaga', 'titulo', 'bloco', 'chance', 'enunciado')}
            item['id'] = str(item['id'])
            item['arquivo'] = caminho
            saida.append(item)
    print(json.dumps(saida, ensure_ascii=False))


if __name__ == '__main__':
    main()
