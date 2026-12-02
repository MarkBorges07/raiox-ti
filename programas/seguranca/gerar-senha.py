# -*- coding: utf-8 -*-
"""Gera senha de demonstracao com data de validade, para mandar ao cliente.

Nao precisa republicar o site: a senha carrega a propria validade dentro dela.
O site confere a data e recusa depois que vencer.

    python gerar-senha.py            vale 3 dias
    python gerar-senha.py 1          vale ate amanha
    python gerar-senha.py 7          vale 7 dias
    python gerar-senha.py 2026-09-15 vale ate essa data
"""

import datetime
import hashlib
import sys

SAL_DEMO = 'lzm-demo-2026'


def gerar(ate):
    d = ate.strftime('%Y%m%d')
    cod = hashlib.sha256((SAL_DEMO + d).encode('utf-8')).hexdigest()[:8]
    return 'lzm-%s-%s' % (d, cod), ate


def main():
    arg = sys.argv[1] if len(sys.argv) > 1 else '3'
    hoje = datetime.date.today()
    if '-' in arg:
        try:
            ate = datetime.date.fromisoformat(arg)
        except ValueError:
            raise SystemExit('Data inválida. Use o formato 2026-09-15.')
    else:
        try:
            ate = hoje + datetime.timedelta(days=int(arg))
        except ValueError:
            raise SystemExit('Use um número de dias (ex.: 3) ou uma data (2026-09-15).')

    if ate < hoje:
        raise SystemExit('Essa data já passou.')

    senha, ate = gerar(ate)
    dias = (ate - hoje).days

    print()
    print('=' * 64)
    print('  SENHA DE DEMONSTRAÇÃO')
    print('=' * 64)
    print()
    print('  %s' % senha)
    print()
    print('  válida até .... %s  (%d dia%s)'
          % (ate.strftime('%d/%m/%Y'), dias, '' if dias == 1 else 's'))
    print('  o que libera .. navegar por todas as telas, somente leitura')
    print('  onde usar ..... https://lzm.api.br/lzm-api')
    print()
    print('-' * 64)
    print('  MENSAGEM PRONTA PARA O CLIENTE')
    print('-' * 64)
    print()
    print('  Segue o acesso para você ver o sistema por dentro:')
    print()
    print('  https://lzm.api.br/lzm-api')
    print('  senha: %s' % senha)
    print()
    print('  O acesso é só para visualizar, e vale até %s.'
          % ate.strftime('%d/%m'))
    print('  Qualquer dúvida me chama por aqui.')
    print()


if __name__ == '__main__':
    try:
        main()
    except SystemExit as e:
        if e.code:
            print('\n%s' % e)
    finally:
        try:
            input('Aperte Enter para fechar...')
        except Exception:
            pass
