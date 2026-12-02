# -*- coding: utf-8 -*-
"""Verificador de senhas vazadas - roda 100% na sua maquina.

A senha NUNCA sai do computador. O script calcula o SHA-1 dela localmente e
envia apenas os 5 PRIMEIROS caracteres do hash para a API do Have I Been
Pwned. O servidor devolve todos os hashes que comecam com esses 5 caracteres
(entre 500 e 3000) e a comparacao final acontece aqui dentro. O servidor nao
tem como saber qual era a sua senha. Isso se chama k-anonymity.

Nada e gravado em disco. Nada e enviado para nenhum outro lugar.

USO
    python verificar-senhas.py             procura o CSV do navegador sozinho
    python verificar-senhas.py arquivo.csv usa esse arquivo
    python verificar-senhas.py --digitar   digita as senhas na mao
"""

import csv
import getpass
import glob
import hashlib
import os
import sys
import time
import urllib.error
import urllib.request

API = "https://api.pwnedpasswords.com/range/"
CACHE = {}
LARG = 78


# ----------------------------------------------------------------- consulta

def consultar(prefixo):
    """Sufixos de hash conhecidos para um prefixo de 5 caracteres."""
    if prefixo in CACHE:
        return CACHE[prefixo]
    req = urllib.request.Request(
        API + prefixo,
        headers={
            "User-Agent": "verificador-local-de-senhas",
            # mistura registros falsos na resposta, para que nem o tamanho
            # dela entregue alguma pista sobre a senha consultada
            "Add-Padding": "true",
        },
    )
    with urllib.request.urlopen(req, timeout=30) as r:
        texto = r.read().decode("utf-8")
    tabela = {}
    for linha in texto.splitlines():
        if ":" not in linha:
            continue
        sufixo, cont = linha.split(":", 1)
        try:
            n = int(cont.strip())
        except ValueError:
            continue
        if n > 0:                     # os registros de padding vem com 0
            tabela[sufixo.strip().upper()] = n
    CACHE[prefixo] = tabela
    return tabela


def vazamentos(senha):
    h = hashlib.sha1(senha.encode("utf-8")).hexdigest().upper()
    return consultar(h[:5]).get(h[5:], 0)


# ----------------------------------------------------------------- analise

def forca(senha):
    p = []
    if len(senha) < 8:
        p.append("curta demais")
    elif len(senha) < 12:
        p.append("poderia ser mais longa")
    tipos = sum([
        any(c.islower() for c in senha),
        any(c.isupper() for c in senha),
        any(c.isdigit() for c in senha),
        any(not c.isalnum() for c in senha),
    ])
    if tipos <= 2:
        p.append("pouca variedade de caracteres")
    return p


def mascara(s):
    if len(s) <= 2:
        return "*" * len(s)
    return s[0] + "*" * min(len(s) - 2, 9) + s[-1]


def veredito(n):
    if n == 0:
        return "OK", "nao aparece em vazamento conhecido"
    if n < 10:
        return "ATENCAO", "aparece %dx em vazamentos - troque" % n
    if n < 1000:
        return "RUIM", "aparece %sx - troque hoje" % f"{n:,}".replace(",", ".")
    return "CRITICA", "aparece %sx - esta em listas de ataque" % f"{n:,}".replace(",", ".")


CRITICO = ("banco", "caixa", "bb.com", "itau", "bradesco", "santander", "nubank",
           "inter", "gmail", "google", "outlook", "hotmail", "live.com", "mail",
           "facebook", "instagram", "cloudflare", "registro.br", "godaddy",
           "meta.com", "apple", "icloud", "microsoft", "gov.br", "pix")


def prioridade(rotulo):
    r = rotulo.lower()
    return any(k in r for k in CRITICO)


# ----------------------------------------------------------------- relatorio

def relatorio(itens):
    total = len(itens)
    print()
    print("Consultando %d senhas..." % total)
    print("=" * LARG)
    print("%-8s %-28s %-12s %s" % ("SITUACAO", "ONDE", "SENHA", "DIAGNOSTICO"))
    print("=" * LARG)

    vistos, achados, erros = {}, [], 0
    for i, (rotulo, usuario, senha) in enumerate(itens, 1):
        if not senha:
            continue
        try:
            n = vazamentos(senha)
        except (urllib.error.URLError, urllib.error.HTTPError, TimeoutError) as e:
            print("%-8s %-28s %-12s sem conexao: %s" % ("ERRO", rotulo[:28], "", e))
            erros += 1
            continue
        tag, msg = veredito(n)
        extras = forca(senha)
        if extras:
            msg += " | " + ", ".join(extras)
        vistos.setdefault(senha, []).append(rotulo)
        if n:
            achados.append((n, rotulo, prioridade(rotulo)))
        print("%-8s %-28s %-12s %s" % (tag, rotulo[:28], mascara(senha)[:12], msg))
        if i % 25 == 0:
            time.sleep(0.4)           # educado com a API

    repetidas = {s: onde for s, onde in vistos.items() if len(onde) > 1}
    print("=" * LARG)
    print()
    print("verificadas: %d    comprometidas: %d    reutilizadas: %d    erros: %d"
          % (total, len(achados), len(repetidas), erros))

    urgentes = sorted([a for a in achados if a[2]], reverse=True)
    if urgentes:
        print()
        print("!" * LARG)
        print("TROQUE ESTAS PRIMEIRO - sao contas que dao acesso a outras")
        print("!" * LARG)
        for n, rotulo, _ in urgentes:
            print("   %-30s (%sx em vazamentos)" % (rotulo[:30], f"{n:,}".replace(",", ".")))

    if repetidas:
        print()
        print("SENHAS REPETIDAS EM MAIS DE UM LUGAR")
        print("Se um desses sites vazar, todos os outros caem junto.")
        for s, onde in sorted(repetidas.items(), key=lambda x: -len(x[1])):
            print("   %-12s em %d lugares: %s"
                  % (mascara(s)[:12], len(onde), ", ".join(onde[:5])
                     + (" ..." if len(onde) > 5 else "")))

    print()
    print("O QUE FAZER")
    print("  1. Comece pelo e-mail principal. Quem tem o e-mail recupera o resto.")
    print("  2. Depois as marcadas como CRITICA e RUIM.")
    print("  3. Depois as repetidas: senha diferente em cada site.")
    print("  4. Ative verificacao em duas etapas onde houver.")


# ----------------------------------------------------------------- entradas

COLS_SENHA = ("password", "senha")
COLS_SITE = ("url", "name", "site", "nome", "web site", "title")
COLS_USER = ("username", "usuario", "usuário", "login", "user")


def _acha_col(campos, nomes):
    for n in nomes:
        if n in campos:
            return campos[n]
    return None


def parece_csv_de_senha(caminho):
    try:
        with open(caminho, newline="", encoding="utf-8-sig", errors="ignore") as f:
            cab = f.readline().lower()
        return any(c in cab for c in COLS_SENHA)
    except OSError:
        return False


def procurar_csv():
    """Procura CSVs de senha exportados, nas pastas mais provaveis."""
    lar = os.path.expanduser("~")
    pastas = [
        os.path.join(lar, "Downloads"),
        os.path.join(lar, "Desktop"),
        os.path.join(lar, "OneDrive", "Área de Trabalho"),
        os.path.join(lar, "OneDrive", "Desktop"),
        os.path.dirname(os.path.abspath(__file__)),
    ]
    achados = []
    for pasta in pastas:
        if not os.path.isdir(pasta):
            continue
        for c in glob.glob(os.path.join(pasta, "*.csv")):
            if parece_csv_de_senha(c):
                achados.append((os.path.getmtime(c), c))
    achados.sort(reverse=True)
    return [c for _, c in achados]


def do_csv(caminho):
    itens = []
    with open(caminho, newline="", encoding="utf-8-sig", errors="replace") as f:
        leitor = csv.DictReader(f)
        campos = {c.lower().strip(): c for c in (leitor.fieldnames or [])}
        c_senha = _acha_col(campos, COLS_SENHA)
        c_site = _acha_col(campos, COLS_SITE)
        c_user = _acha_col(campos, COLS_USER)
        if not c_senha:
            raise SystemExit("Nao achei coluna de senha em %s.\nColunas: %s"
                             % (os.path.basename(caminho), list(campos)))
        for linha in leitor:
            site = (linha.get(c_site) or "?")
            site = site.replace("https://", "").replace("http://", "").strip("/ ")
            senha = linha.get(c_senha) or ""
            if senha:
                itens.append((site or "?", linha.get(c_user, ""), senha))
    return itens


def do_teclado():
    print("-" * LARG)
    print("Digite as senhas uma a uma. Elas NAO aparecem na tela e NAO sao gravadas.")
    print("Comece pelas que mais importam: e-mail, Facebook, Cloudflare, banco.")
    print("Para TERMINAR, deixe o campo 'Onde e usada' vazio e aperte Enter.")
    print("-" * LARG)
    print()
    itens = []
    while True:
        try:
            rotulo = input("[%d] Onde e usada (ex.: gmail, facebook): " % (len(itens) + 1)).strip()
        except EOFError:
            break
        if not rotulo:
            break
        senha = getpass.getpass("    Senha (nao aparece enquanto digita): ")
        if not senha:
            print("    vazia, ignorada")
            print()
            continue
        itens.append((rotulo, "", senha))
        print()
    return itens


def instrucoes_exportar():
    print("Nao encontrei nenhum CSV de senhas exportado.")
    print()
    print("COMO EXPORTAR (leva 30 segundos):")
    print()
    print("  Chrome  - cole na barra de endereco:")
    print("            chrome://password-manager/settings")
    print("            e clique em 'Baixar arquivo'")
    print()
    print("  Edge    - cole na barra de endereco:")
    print("            edge://wallet/passwords/settings")
    print("            e clique em 'Exportar senhas'")
    print()
    print("  O Windows vai pedir a sua senha do computador. E normal.")
    print("  Salve em Downloads e rode este programa de novo.")
    print()


def apagar_com_seguranca(caminho):
    """Sobrescreve o arquivo antes de apagar, para nao restar no disco."""
    try:
        tam = os.path.getsize(caminho)
        with open(caminho, "r+b") as f:
            for _ in range(3):
                f.seek(0)
                f.write(os.urandom(tam))
                f.flush()
                os.fsync(f.fileno())
        os.remove(caminho)
        return True
    except OSError as e:
        print("Nao consegui apagar: %s" % e)
        return False


# ----------------------------------------------------------------- principal

def main():
    print("=" * LARG)
    print("VERIFICADOR DE SENHAS VAZADAS")
    print("=" * LARG)
    print(__doc__.split("USO")[0].split("\n", 1)[1].strip())
    print("=" * LARG)
    print()

    args = [a for a in sys.argv[1:] if a != "--digitar"]
    forcar_teclado = "--digitar" in sys.argv
    caminho = None

    if forcar_teclado:
        itens = do_teclado()
    elif args:
        caminho = args[0]
        if not os.path.exists(caminho):
            raise SystemExit("Arquivo nao encontrado: %s" % caminho)
        itens = do_csv(caminho)
        print("Lidas %d entradas de %s." % (len(itens), os.path.basename(caminho)))
    else:
        candidatos = procurar_csv()
        if candidatos:
            print("Encontrei estes arquivos de senha exportados:")
            print()
            for i, c in enumerate(candidatos[:9], 1):
                idade = (time.time() - os.path.getmtime(c)) / 3600
                quando = ("%.0f min atras" % (idade * 60)) if idade < 1 else ("%.0f h atras" % idade)
                print("  [%d] %s   (%s)" % (i, c, quando))
            print()
            print("  [d] digitar as senhas na mao")
            print("  [s] sair")
            print()
            esc = input("Qual? (Enter = o primeiro): ").strip().lower()
            if esc == "s":
                return
            if esc == "d":
                itens = do_teclado()
            else:
                idx = int(esc) - 1 if esc.isdigit() and 0 < int(esc) <= len(candidatos) else 0
                caminho = candidatos[idx]
                itens = do_csv(caminho)
                print()
                print("Lidas %d entradas de %s." % (len(itens), os.path.basename(caminho)))
        else:
            instrucoes_exportar()
            if input("Quer digitar as senhas na mao agora? (s/N): ").strip().lower() == "s":
                itens = do_teclado()
            else:
                return

    if not itens:
        print()
        print("Nenhuma senha para verificar.")
        return

    relatorio(itens)

    if caminho:
        print()
        print("!" * LARG)
        print("O ARQUIVO %s GUARDA SUAS SENHAS EM TEXTO PURO." % os.path.basename(caminho))
        print("Ele e o arquivo mais perigoso do seu computador enquanto existir.")
        print("!" * LARG)
        if input("Apagar agora, de forma segura? (S/n): ").strip().lower() != "n":
            if apagar_com_seguranca(caminho):
                print("Apagado e sobrescrito. Esvazie a lixeira por garantia.")
        else:
            print("NAO ESQUECA de apagar %s manualmente." % caminho)


def _pausa():
    try:
        input("\nAperte Enter para fechar esta janela...")
    except Exception:
        pass


if __name__ == "__main__":
    try:
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    except Exception:
        pass
    try:
        main()
    except KeyboardInterrupt:
        print("\nCancelado por voce.")
    except SystemExit as e:
        if e.code:
            print("\nParou: %s" % e)
    except Exception:
        import traceback
        print()
        print("!" * LARG)
        print("O script deu erro. Copie tudo abaixo e mande para o Claude:")
        print("!" * LARG)
        traceback.print_exc()
    finally:
        _pausa()
