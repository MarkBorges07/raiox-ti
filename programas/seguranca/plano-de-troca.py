# -*- coding: utf-8 -*-
"""Gera um plano de troca de senhas a partir do CSV do navegador.

Le o export, descobre quais contas realmente importam, quais senhas estao
vazadas e quais voce repetiu, e escreve um checklist em HTML com link
direto para a pagina de troca de senha de cada site.

NENHUMA SENHA aparece no relatorio nem sai da maquina. A verificacao usa
k-anonymity: so os 5 primeiros caracteres do hash SHA-1 sao enviados.

    python plano-de-troca.py                  acha o CSV sozinho
    python plano-de-troca.py arquivo.csv      usa esse
"""

import csv
import hashlib
import html
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import webbrowser

API = "https://api.pwnedpasswords.com/range/"
CACHE = {}
LARG = 78

# ------------------------------------------------------------ classificacao

GRUPOS = [
    # (peso, rotulo, por que importa, palavras que identificam o dominio)
    (1, "E-mail", "quem controla seu e-mail recupera a senha de todo o resto",
     ("gmail", "google.com", "accounts.google", "outlook", "hotmail", "live.com",
      "yahoo", "icloud", "proton", "zoho", "bol.com", "uol.com", "terra.com",
      "mail.ru", "titan.email", "zimbra")),
    (1, "Dinheiro", "acesso direto ao seu dinheiro",
     ("nubank", "bancointer", "itau", "bradesco", "santander", "caixa.gov",
      "bb.com", "banestes", "sicredi", "sicoob", "banrisul", "original",
      "mercadopago", "picpay", "paypal", "pagseguro", "pagbank", "stone",
      "cielo", "getnet", "binance", "mercadobitcoin", "foxbit", "c6bank",
      "willbank", "neon", "next.me", "safra", "btg", "xpi.com", "rico.com.vc",
      "clear.com", "nuinvest", "banco")),
    (1, "Governo", "CPF, imposto, benefício, multa",
     ("gov.br", "receita.fazenda", "inss", "detran", "esocial", "fgts",
      "meugov", "sefaz", "prefeitura", "tse.jus", "caixa.gov")),
    (1, "Domínio e hospedagem", "quem entra aqui derruba ou rouba seu site",
     ("cloudflare", "registro.br", "godaddy", "hostgator", "locaweb", "kinghost",
      "uolhost", "namecheap", "aws.amazon", "console.aws", "azure", "digitalocean",
      "vercel", "netlify", "github", "gitlab", "bitbucket", "heroku", "hostinger")),
    (1, "Redes e Meta", "identidade, páginas e o WhatsApp do negócio",
     ("facebook", "instagram", "meta.com", "whatsapp", "business.facebook",
      "linkedin", "twitter", "x.com", "tiktok", "youtube")),
    (2, "Compras e assinaturas", "costumam ter cartão salvo",
     ("mercadolivre", "mercadolibre", "amazon", "shopee", "aliexpress", "shein",
      "magazineluiza", "magalu", "americanas", "casasbahia", "submarino",
      "netshoes", "kabum", "pichau", "terabyte", "ifood", "rappi", "uber",
      "99app", "netflix", "spotify", "disneyplus", "primevideo", "globoplay",
      "steampowered", "epicgames", "playstation", "xbox", "nintendo",
      "correios", "melhorenvio")),
    (2, "Trabalho e ferramentas", "dados de cliente e de trabalho",
     ("microsoft", "office.com", "slack", "notion", "trello", "asana", "zoom",
      "dropbox", "onedrive", "drive.google", "figma", "canva", "openai",
      "anthropic", "claude.ai")),
]

# paginas de troca de senha que valem cravar; o resto usa o padrao
DIRETO = {
    "google.com": "https://myaccount.google.com/signinoptions/password",
    "gmail.com": "https://myaccount.google.com/signinoptions/password",
    "accounts.google.com": "https://myaccount.google.com/signinoptions/password",
    "facebook.com": "https://www.facebook.com/settings?tab=security",
    "business.facebook.com": "https://www.facebook.com/settings?tab=security",
    "instagram.com": "https://www.instagram.com/accounts/password/change/",
    "live.com": "https://account.live.com/password/Change",
    "outlook.com": "https://account.live.com/password/Change",
    "hotmail.com": "https://account.live.com/password/Change",
    "microsoft.com": "https://account.live.com/password/Change",
    "cloudflare.com": "https://dash.cloudflare.com/profile/authentication",
    "registro.br": "https://registro.br/painel/",
    "github.com": "https://github.com/settings/security",
    "linkedin.com": "https://www.linkedin.com/psettings/change-password",
    "amazon.com.br": "https://www.amazon.com.br/gp/css/homepage.html",
    "mercadolivre.com.br": "https://myaccount.mercadolivre.com.br/security",
    "netflix.com": "https://www.netflix.com/password",
    "spotify.com": "https://www.spotify.com/account/set-device-password/",
    "gov.br": "https://sso.acesso.gov.br/",
    "openai.com": "https://platform.openai.com/settings",
    "claude.ai": "https://claude.ai/settings/profile",
}

SO_APP = ("nubank", "picpay", "willbank", "neon", "c6bank", "inter")


# ------------------------------------------------------------ consulta HIBP

def consultar(prefixo):
    if prefixo in CACHE:
        return CACHE[prefixo]
    req = urllib.request.Request(
        API + prefixo,
        headers={"User-Agent": "plano-de-troca-local", "Add-Padding": "true"})
    with urllib.request.urlopen(req, timeout=30) as r:
        texto = r.read().decode("utf-8")
    tabela = {}
    for linha in texto.splitlines():
        if ":" in linha:
            suf, cont = linha.split(":", 1)
            try:
                n = int(cont.strip())
            except ValueError:
                continue
            if n > 0:
                tabela[suf.strip().upper()] = n
    CACHE[prefixo] = tabela
    return tabela


def vazamentos(senha):
    h = hashlib.sha1(senha.encode("utf-8")).hexdigest().upper()
    return consultar(h[:5]).get(h[5:], 0)


# ------------------------------------------------------------ leitura

def dominio(url, nome):
    u = (url or "").strip()
    if not u:
        return (nome or "?").strip().lower()
    if "://" not in u:
        u = "https://" + u
    try:
        d = urllib.parse.urlparse(u).netloc.lower()
    except ValueError:
        return (nome or "?").strip().lower()
    return d[4:] if d.startswith("www.") else d or (nome or "?").lower()


def classificar(dom):
    for peso, rotulo, motivo, chaves in GRUPOS:
        if any(k in dom for k in chaves):
            return peso, rotulo, motivo
    return 3, "Outros", "site comum; só importa se a senha for repetida"


def link_troca(dom):
    for chave, url in DIRETO.items():
        if dom.endswith(chave) or chave in dom:
            return url, True
    return "https://%s/.well-known/change-password" % dom, False


def ler(caminho):
    linhas = []
    with open(caminho, newline="", encoding="utf-8-sig", errors="replace") as f:
        leitor = csv.DictReader(f)
        campos = {c.lower().strip(): c for c in (leitor.fieldnames or [])}
        cs = campos.get("password") or campos.get("senha")
        cu = campos.get("url") or campos.get("name")
        cn = campos.get("name") or campos.get("url")
        cl = campos.get("username") or campos.get("login") or campos.get("usuario")
        if not cs:
            raise SystemExit("Não achei a coluna de senha. Colunas: %s" % list(campos))
        for l in leitor:
            senha = l.get(cs) or ""
            if not senha:
                continue
            linhas.append({
                "dom": dominio(l.get(cu, ""), l.get(cn, "")),
                "user": (l.get(cl) or "").strip(),
                "senha": senha,
            })
    return linhas


def achar_csv():
    lar = os.path.expanduser("~")
    cand = []
    for pasta in (os.path.join(lar, "Downloads"), os.path.join(lar, "Desktop"),
                  os.path.join(lar, "OneDrive", "Área de Trabalho"),
                  os.path.dirname(os.path.abspath(__file__))):
        if not os.path.isdir(pasta):
            continue
        for f in os.listdir(pasta):
            if f.lower().endswith(".csv"):
                p = os.path.join(pasta, f)
                try:
                    with open(p, encoding="utf-8-sig", errors="ignore") as fh:
                        if "password" in fh.readline().lower():
                            cand.append((os.path.getmtime(p), p))
                except OSError:
                    pass
    cand.sort(reverse=True)
    return [p for _, p in cand]


# ------------------------------------------------------------ relatorio HTML

CSS = """
:root{--bg:#0d1117;--card:#161b22;--line:#2a3341;--ink:#e6edf3;--mut:#8b949e;
--red:#f85149;--amb:#e3b341;--grn:#3fb950;--cy:#38d1f0}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--ink);
font:15px/1.6 "Segoe UI",system-ui,sans-serif;padding:28px 18px}
.wrap{max-width:960px;margin:0 auto}
h1{font-size:26px;margin:0 0 6px}
.sub{color:var(--mut);margin:0 0 26px}
.res{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));
gap:12px;margin-bottom:30px}
.res div{background:var(--card);border:1px solid var(--line);border-radius:12px;padding:16px}
.res b{display:block;font-size:26px;line-height:1.1}
.res span{color:var(--mut);font-size:12.5px}
h2{font-size:19px;margin:34px 0 4px;display:flex;align-items:center;gap:10px}
h2 .n{font-size:12px;font-weight:700;padding:3px 10px;border-radius:999px;
background:#21262d;color:var(--mut)}
.motivo{color:var(--mut);font-size:13.5px;margin:0 0 14px}
table{width:100%;border-collapse:collapse;background:var(--card);
border:1px solid var(--line);border-radius:12px;overflow:hidden}
th{text-align:left;font-size:11.5px;text-transform:uppercase;letter-spacing:.07em;
color:var(--mut);padding:11px 14px;border-bottom:1px solid var(--line);font-weight:700}
td{padding:11px 14px;border-bottom:1px solid var(--line);font-size:14px;vertical-align:middle}
tr:last-child td{border-bottom:0}
tr.ok td{opacity:.5}
.dom{font-weight:600}
.user{color:var(--mut);font-size:12.5px}
.tag{font-size:11px;font-weight:700;padding:2px 9px;border-radius:999px;white-space:nowrap}
.t-vaz{background:rgba(248,81,73,.16);color:var(--red);border:1px solid rgba(248,81,73,.35)}
.t-rep{background:rgba(227,179,65,.16);color:var(--amb);border:1px solid rgba(227,179,65,.35)}
.t-ok{background:rgba(63,185,80,.14);color:var(--grn);border:1px solid rgba(63,185,80,.32)}
a.bt{display:inline-block;padding:6px 13px;border-radius:8px;text-decoration:none;
font-size:12.5px;font-weight:700;background:rgba(56,209,240,.14);color:var(--cy);
border:1px solid rgba(56,209,240,.4);white-space:nowrap}
a.bt:hover{background:rgba(56,209,240,.26)}
input[type=checkbox]{width:19px;height:19px;accent-color:var(--grn);cursor:pointer}
.nota{background:rgba(56,209,240,.07);border:1px solid rgba(56,209,240,.3);
border-radius:12px;padding:16px 18px;margin:26px 0;font-size:14px}
.nota b{color:#9be7fb}
footer{color:var(--mut);font-size:12.5px;margin-top:40px;border-top:1px solid var(--line);padding-top:18px}
"""

JS = """
(function(){
  var K='plano-troca-senhas';
  var feito={}; try{feito=JSON.parse(localStorage.getItem(K)||'{}')}catch(e){}
  document.querySelectorAll('input[type=checkbox]').forEach(function(c){
    if(feito[c.dataset.id]){c.checked=true;c.closest('tr').classList.add('ok')}
    c.addEventListener('change',function(){
      feito[c.dataset.id]=c.checked;
      c.closest('tr').classList.toggle('ok',c.checked);
      try{localStorage.setItem(K,JSON.stringify(feito))}catch(e){}
      var n=document.querySelectorAll('input[type=checkbox]:checked').length;
      document.getElementById('feitos').textContent=n;
    });
  });
  document.getElementById('feitos').textContent=
    document.querySelectorAll('input[type=checkbox]:checked').length;
})();
"""


def gerar_html(secoes, resumo, destino):
    e = html.escape
    p = []
    p.append("<!doctype html><html lang='pt-BR'><meta charset='utf-8'>")
    p.append("<meta name='viewport' content='width=device-width,initial-scale=1'>")
    p.append("<title>Plano de troca de senhas</title>")
    p.append("<style>%s</style><div class='wrap'>" % CSS)
    p.append("<h1>Plano de troca de senhas</h1>")
    p.append("<p class='sub'>Gerado em %s. Nenhuma senha aparece aqui. "
             "Marque conforme for trocando &mdash; o navegador lembra.</p>"
             % time.strftime("%d/%m/%Y às %H:%M"))

    p.append("<div class='res'>")
    for valor, rot in resumo:
        p.append("<div><b>%s</b><span>%s</span></div>" % (valor, e(rot)))
    p.append("<div><b id='feitos'>0</b><span>já trocadas por você</span></div>")
    p.append("</div>")

    p.append("<div class='nota'><b>A ordem importa.</b> Comece pelo e-mail: "
             "quem tem o seu e-mail recupera a senha de todo o resto, e trocar "
             "as outras antes não adianta nada. Depois dinheiro, depois domínio "
             "e redes. O grupo &ldquo;Outros&rdquo; só é urgente onde a senha "
             "estiver repetida.</div>")

    for titulo, motivo, itens in secoes:
        if not itens:
            continue
        p.append("<h2>%s <span class='n'>%d</span></h2>" % (e(titulo), len(itens)))
        p.append("<p class='motivo'>%s</p>" % e(motivo))
        p.append("<table><tr><th style='width:34px'></th><th>Site</th>"
                 "<th>Situação</th><th style='width:150px'>Trocar</th></tr>")
        for it in itens:
            tags = []
            if it["vaz"]:
                tags.append("<span class='tag t-vaz'>vazada %sx</span>"
                            % f"{it['vaz']:,}".replace(",", "."))
            if it["rep"] > 1:
                tags.append("<span class='tag t-rep'>repetida em %d sites</span>" % it["rep"])
            if not tags:
                tags.append("<span class='tag t-ok'>sem vazamento</span>")
            if any(a in it["dom"] for a in SO_APP):
                alvo = "<span class='user'>trocar pelo app</span>"
            else:
                url, cravado = link_troca(it["dom"])
                alvo = "<a class='bt' href='%s' target='_blank' rel='noopener'>%s</a>" % (
                    e(url), "abrir página" if cravado else "abrir site")
            p.append("<tr><td><input type='checkbox' data-id='%s'></td>"
                     "<td><span class='dom'>%s</span><br><span class='user'>%s</span></td>"
                     "<td>%s</td><td>%s</td></tr>"
                     % (e(it["id"]), e(it["dom"]), e(it["user"] or "—"),
                        " ".join(tags), alvo))
        p.append("</table>")

    p.append("<footer>Este arquivo lista os seus sites e logins. "
             "Não é senha, mas também não é para compartilhar.<br>"
             "Verificação por Have I Been Pwned, via k-anonymity: nenhuma senha "
             "saiu da sua máquina.</footer>")
    p.append("</div><script>%s</script></html>" % JS)
    with open(destino, "w", encoding="utf-8") as f:
        f.write("\n".join(p))


# ------------------------------------------------------------ principal

def main():
    print("=" * LARG)
    print("PLANO DE TROCA DE SENHAS")
    print("=" * LARG)
    print()

    if len(sys.argv) > 1:
        caminho = sys.argv[1]
    else:
        c = achar_csv()
        if not c:
            raise SystemExit(
                "Não achei nenhum CSV de senhas.\n"
                "Exporte pelo Chrome (chrome://password-manager/settings) "
                "e rode de novo.")
        caminho = c[0]
        print("Usando: %s" % caminho)
    if not os.path.exists(caminho):
        raise SystemExit("Arquivo não encontrado: %s" % caminho)

    linhas = ler(caminho)
    print("Entradas com senha: %d" % len(linhas))

    # uma linha por (dominio, usuario) - o export repete muito
    unicos = {}
    for l in linhas:
        unicos.setdefault((l["dom"], l["user"]), l)
    linhas = list(unicos.values())
    print("Contas distintas: %d" % len(linhas))

    reuso = {}
    for l in linhas:
        reuso.setdefault(l["senha"], []).append(l["dom"])

    print("Senhas únicas a consultar: %d" % len(reuso))
    print("Consultando... (nenhuma senha sai daqui)")
    vaz_por_senha, i = {}, 0
    for senha in reuso:
        i += 1
        try:
            vaz_por_senha[senha] = vazamentos(senha)
        except (urllib.error.URLError, urllib.error.HTTPError, TimeoutError):
            vaz_por_senha[senha] = -1
        if i % 40 == 0:
            print("   %d/%d" % (i, len(reuso)))
            time.sleep(0.4)

    itens = []
    for l in linhas:
        peso, rotulo, motivo = classificar(l["dom"])
        v = vaz_por_senha.get(l["senha"], 0)
        r = len(set(reuso[l["senha"]]))
        itens.append({"dom": l["dom"], "user": l["user"], "peso": peso,
                      "grupo": rotulo, "motivo": motivo,
                      "vaz": max(v, 0), "rep": r,
                      "id": "%s|%s" % (l["dom"], l["user"])})

    # "Outros" so entra no plano se estiver vazada ou repetida
    itens = [i for i in itens
             if i["peso"] < 3 or i["vaz"] or i["rep"] > 1]

    ordem = {}
    for it in itens:
        ordem.setdefault((it["peso"], it["grupo"], it["motivo"]), []).append(it)

    secoes = []
    for (peso, grupo, motivo) in sorted(ordem, key=lambda k: (k[0], k[1])):
        lista = sorted(ordem[(peso, grupo, motivo)],
                       key=lambda x: (-x["vaz"], -x["rep"], x["dom"]))
        titulo = {1: "FAÇA HOJE", 2: "ESTA SEMANA", 3: "QUANDO PUDER"}[peso] + " · " + grupo
        secoes.append((titulo, motivo, lista))

    vazadas = sum(1 for i in itens if i["vaz"])
    repetidas = len([s for s, d in reuso.items() if len(set(d)) > 1])
    hoje = sum(len(l) for t, m, l in secoes if t.startswith("FAÇA HOJE"))

    resumo = [(str(len(linhas)), "contas no navegador"),
              (str(len(itens)), "que precisam de ação"),
              (str(hoje), "urgentes, para hoje"),
              (str(vazadas), "com senha vazada"),
              (str(repetidas), "senhas reutilizadas")]

    destino = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                           "plano-de-troca.html")
    gerar_html(secoes, resumo, destino)

    print()
    print("=" * LARG)
    for v, r in resumo:
        print("  %-6s %s" % (v, r))
    print("=" * LARG)
    print()
    print("Plano salvo em: %s" % destino)
    print("Abrindo no navegador...")
    try:
        webbrowser.open("file:///" + destino.replace("\\", "/"))
    except Exception:
        pass
    print()
    print("LEMBRE: apague o CSV depois. Ele tem tudo em texto puro.")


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
        print("\nCancelado.")
    except SystemExit as e:
        if e.code:
            print("\n%s" % e)
    except Exception:
        import traceback
        print("\n" + "!" * LARG)
        print("Deu erro. Copie tudo abaixo e mande para o Claude:")
        print("!" * LARG)
        traceback.print_exc()
    finally:
        _pausa()
