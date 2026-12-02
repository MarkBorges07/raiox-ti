#Requires -Version 5.1
<#
    RaioX.Html.psm1 - o visual dos relatórios.

    Gera páginas HTML autocontidas: todo o CSS vai dentro do arquivo, sem
    buscar nada na internet. Isso é obrigatório aqui, porque o relatório
    roda de um pendrive, muitas vezes numa máquina sem rede, e o cliente
    pode querer abrir em casa depois.

    Decisões de desenho, e o motivo de cada uma:

      - Uma página por assunto, mais um índice. O cliente que só quer saber
        "quanto vai custar" não deveria ter que rolar por tabela de slot
        PCI Express.
      - Impressão pensada desde o começo (@media print). O "de acordo" do
        cliente muitas vezes é em papel, e orçamento que imprime cortado
        não fecha serviço.
      - Cor com significado fixo: vermelho é peça com defeito, âmbar é
        atenção, cinza é anotação, verde é está tudo bem. A mesma cor quer
        dizer a mesma coisa nas três páginas.
      - Nada de JavaScript. Menos coisa para quebrar, e abre em qualquer
        navegador, inclusive em máquina antiga.

    SOMENTE LEITURA: este módulo só monta texto. Quem grava o arquivo é
    quem chama.
#>

# --------------------------------------------------------------------------
# Escapar é obrigatório: nome de arquivo e de programa podem conter < > &
# e quebrariam a página (ou pior, sairiam renderizados errado no laudo).
# --------------------------------------------------------------------------
function Protect-RxHtml {
    param([string] $Texto)
    if ($null -eq $Texto) { return '' }
    return ([string] $Texto).
        Replace('&', '&amp;').
        Replace('<', '&lt;').
        Replace('>', '&gt;').
        Replace('"', '&quot;').
        Replace("'", '&#39;')
}

# --------------------------------------------------------------------------
# Número em formato brasileiro.
#
# Isto não é frescura: o PowerShell escreve 15.8 quando se interpola um
# número dentro de texto ("$valor"), porque ele usa formato invariante, não
# o do Windows em português. Num documento que vai para o cliente, "15.8 GB"
# e "174797 arquivos" parecem erro. Com vírgula e ponto de milhar, parece
# relatório.
# --------------------------------------------------------------------------
$script:PtBr = [Globalization.CultureInfo]::GetCultureInfo('pt-BR')

function Format-RxNumero {
    param($Valor, [int] $Casas = 1)

    if ($null -eq $Valor -or "$Valor" -eq '') { return '—' }
    try {
        $d = [double] $Valor
        $texto = $d.ToString("N$Casas", $script:PtBr)
        # Tira zero inútil à direita: "16,00" vira "16" e "15,80" vira "15,8".
        if ($Casas -gt 0 -and $texto.Contains(',')) {
            $texto = $texto.TrimEnd('0').TrimEnd(',')
        }
        return $texto
    } catch {
        return "$Valor"
    }
}

function Format-RxGB {
    param($Valor)
    if ($null -eq $Valor -or "$Valor" -eq '') { return '—' }
    return (Format-RxNumero $Valor 2) + ' GB'
}

function Format-RxInteiro {
    param($Valor)
    return Format-RxNumero $Valor 0
}

function Get-RxCss {
    return @'
:root{
  --fundo:#f4f6f8; --cartao:#ffffff; --texto:#15181c; --fraco:#5a626b;
  --borda:#e2e6ea; --borda-forte:#cfd5db;
  --azul:#1f5fd0; --azul-fundo:#eaf1fd;
  --vermelho:#b5281c; --vermelho-fundo:#fdeceb;
  --ambar:#9a6400; --ambar-fundo:#fdf4e1;
  --verde:#15713a; --verde-fundo:#e8f6ed;
  --cinza:#5a626b; --cinza-fundo:#f0f2f5;
  --sombra:0 1px 2px rgba(16,24,40,.06),0 1px 3px rgba(16,24,40,.08);
}
@media (prefers-color-scheme:dark){
  :root{
    --fundo:#14171a; --cartao:#1c2024; --texto:#e8eaed; --fraco:#9aa3ad;
    --borda:#2b3137; --borda-forte:#3a424a;
    --azul:#6fa3f5; --azul-fundo:#17243a;
    --vermelho:#f08b80; --vermelho-fundo:#36201e;
    --ambar:#e0b254; --ambar-fundo:#332a16;
    --verde:#6ec98f; --verde-fundo:#17301f;
    --cinza:#9aa3ad; --cinza-fundo:#23282d;
    --sombra:none;
  }
}
*{box-sizing:border-box}
body{
  margin:0;background:var(--fundo);color:var(--texto);
  font:15px/1.6 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,Arial,sans-serif;
  -webkit-text-size-adjust:100%;
}
.pagina{max-width:1080px;margin:0 auto;padding:24px 20px 64px}

/* ---------- topo ---------- */
.topo{
  background:var(--cartao);border:1px solid var(--borda);border-radius:12px;
  padding:20px 22px;margin-bottom:18px;box-shadow:var(--sombra);
}
.topo h1{margin:0 0 4px;font-size:22px;letter-spacing:-.01em}
.topo .sub{color:var(--fraco);font-size:13.5px}
.identidade{
  display:grid;grid-template-columns:repeat(auto-fit,minmax(190px,1fr));
  gap:10px 22px;margin-top:16px;padding-top:16px;border-top:1px solid var(--borda);
}
.identidade div{font-size:13.5px}
.identidade span{display:block;color:var(--fraco);font-size:11.5px;text-transform:uppercase;letter-spacing:.05em}
.identidade b{font-weight:600}

/* ---------- navegação ---------- */
nav.abas{display:flex;flex-wrap:wrap;gap:8px;margin-bottom:18px}
nav.abas a{
  display:block;padding:9px 15px;border-radius:9px;text-decoration:none;
  background:var(--cartao);border:1px solid var(--borda);color:var(--texto);
  font-size:13.5px;font-weight:500;box-shadow:var(--sombra);
}
nav.abas a:hover{border-color:var(--borda-forte)}
nav.abas a.atual{background:var(--azul);border-color:var(--azul);color:#fff}
@media (prefers-color-scheme:dark){nav.abas a.atual{color:#0e1116}}

/* ---------- veredito ---------- */
.veredito{
  border-radius:12px;padding:20px 22px;margin-bottom:18px;
  border:1px solid var(--borda);border-left:6px solid var(--cinza);
  background:var(--cartao);box-shadow:var(--sombra);
}
.veredito .rotulo{
  font-size:11.5px;text-transform:uppercase;letter-spacing:.07em;
  color:var(--fraco);margin-bottom:6px;
}
.veredito h2{margin:0 0 10px;font-size:20px;line-height:1.3}
.veredito p{margin:0 0 8px;max-width:72ch}
.veredito p:last-child{margin-bottom:0}
.veredito.ruim{border-left-color:var(--vermelho);background:var(--vermelho-fundo)}
.veredito.ruim h2{color:var(--vermelho)}
.veredito.atencao{border-left-color:var(--ambar);background:var(--ambar-fundo)}
.veredito.atencao h2{color:var(--ambar)}
.veredito.bom{border-left-color:var(--verde);background:var(--verde-fundo)}
.veredito.bom h2{color:var(--verde)}
.veredito.neutro{border-left-color:var(--azul);background:var(--azul-fundo)}
.veredito.neutro h2{color:var(--azul)}

/* ---------- blocos ---------- */
section.bloco{
  background:var(--cartao);border:1px solid var(--borda);border-radius:12px;
  padding:20px 22px;margin-bottom:18px;box-shadow:var(--sombra);
}
section.bloco > h2{
  margin:0 0 4px;font-size:17px;letter-spacing:-.01em;
}
section.bloco > .ajuda{color:var(--fraco);font-size:13.5px;margin:0 0 16px;max-width:76ch}
h3.sub{
  margin:22px 0 10px;font-size:13px;text-transform:uppercase;
  letter-spacing:.06em;color:var(--fraco);
  padding-bottom:6px;border-bottom:1px solid var(--borda);
}
h3.sub:first-of-type{margin-top:4px}

/* ---------- números em destaque ---------- */
.numeros{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:12px;margin:4px 0 6px}
.numero{
  border:1px solid var(--borda);border-radius:10px;padding:13px 15px;
  background:var(--fundo);
}
.numero .valor{font-size:24px;font-weight:650;line-height:1.15;letter-spacing:-.02em}
.numero .nome{color:var(--fraco);font-size:12px;margin-top:3px;line-height:1.35}
.numero.ruim .valor{color:var(--vermelho)}
.numero.atencao .valor{color:var(--ambar)}
.numero.bom .valor{color:var(--verde)}

/* ---------- barra ---------- */
.barra{height:8px;border-radius:99px;background:var(--cinza-fundo);overflow:hidden;margin-top:8px}
.barra i{display:block;height:100%;border-radius:99px;background:var(--azul)}
.barra i.ruim{background:var(--vermelho)}
.barra i.atencao{background:var(--ambar)}
.barra i.bom{background:var(--verde)}

/* ---------- etiquetas ---------- */
.etiqueta{
  display:inline-block;padding:2px 9px;border-radius:99px;
  font-size:11.5px;font-weight:650;letter-spacing:.03em;white-space:nowrap;
  border:1px solid transparent;
}
.et-critico{background:var(--vermelho-fundo);color:var(--vermelho);border-color:var(--vermelho)}
.et-atencao{background:var(--ambar-fundo);color:var(--ambar);border-color:var(--ambar)}
.et-info{background:var(--cinza-fundo);color:var(--cinza);border-color:var(--borda-forte)}
.et-bom{background:var(--verde-fundo);color:var(--verde);border-color:var(--verde)}
.et-azul{background:var(--azul-fundo);color:var(--azul);border-color:var(--azul)}
.et-p1{background:var(--vermelho-fundo);color:var(--vermelho);border-color:var(--vermelho)}
.et-p2{background:var(--ambar-fundo);color:var(--ambar);border-color:var(--ambar)}
.et-p3{background:var(--cinza-fundo);color:var(--cinza);border-color:var(--borda-forte)}

/* ---------- achado ---------- */
.achado{
  border:1px solid var(--borda);border-left:4px solid var(--cinza);
  border-radius:10px;padding:15px 17px;margin-bottom:12px;background:var(--fundo);
}
.achado.critico{border-left-color:var(--vermelho)}
.achado.atencao{border-left-color:var(--ambar)}
.achado.info{border-left-color:var(--borda-forte)}
.achado .cabeca{display:flex;flex-wrap:wrap;gap:8px;align-items:center;margin-bottom:9px}
.achado .cabeca h4{margin:0;font-size:15.5px;font-weight:650;flex:1 1 280px;line-height:1.35}
.achado .evidencia{
  font:12.5px/1.55 ui-monospace,SFMono-Regular,Consolas,"Liberation Mono",monospace;
  background:var(--cartao);border:1px solid var(--borda);border-radius:7px;
  padding:9px 11px;margin-bottom:10px;overflow-x:auto;white-space:pre-wrap;word-break:break-word;
}
.achado .evidencia b{color:var(--fraco);font-weight:600}
.achado .cliente{margin:0;max-width:76ch}
.resolve{font-size:12.5px;color:var(--fraco);margin-top:9px}
.resolve b{color:var(--texto)}

/* ---------- tabela ---------- */
.rolagem{overflow-x:auto;margin:4px 0 2px;-webkit-overflow-scrolling:touch}
table{border-collapse:collapse;width:100%;font-size:13.5px;min-width:420px}
th,td{padding:9px 11px;text-align:left;border-bottom:1px solid var(--borda);vertical-align:top}
th{
  font-size:11.5px;text-transform:uppercase;letter-spacing:.05em;
  color:var(--fraco);font-weight:650;background:var(--fundo);
  border-bottom:1px solid var(--borda-forte);
}
tbody tr:last-child td{border-bottom:none}
td.num{text-align:right;font-variant-numeric:tabular-nums;white-space:nowrap}
td.mono{font-family:ui-monospace,SFMono-Regular,Consolas,monospace;font-size:12.5px;white-space:nowrap}
tr.destaque td{background:var(--vermelho-fundo)}

/* ---------- lista de conferência ---------- */
.conferir{list-style:none;padding:0;margin:4px 0}
.conferir li{
  display:flex;gap:11px;align-items:flex-start;padding:8px 0;
  border-bottom:1px solid var(--borda);font-size:13.5px;
}
.conferir li:last-child{border-bottom:none}
.conferir .caixa{
  flex:0 0 16px;width:16px;height:16px;margin-top:3px;
  border:1.5px solid var(--borda-forte);border-radius:4px;background:var(--cartao);
}
.conferir .texto{flex:1}
.conferir .peso{color:var(--fraco);font-variant-numeric:tabular-nums;white-space:nowrap}

/* ---------- orçamento ---------- */
.orcamento{width:100%;border-collapse:collapse;font-size:14px}
.orcamento td{padding:10px 11px;border-bottom:1px solid var(--borda)}
.orcamento td.valor{
  width:150px;text-align:right;white-space:nowrap;color:var(--fraco);
  border-bottom:1px solid var(--borda-forte);font-size:13px;
}
.orcamento tr.total td{font-weight:700;font-size:15px;border-top:2px solid var(--borda-forte)}
.grupo-orc{
  font-size:11.5px;text-transform:uppercase;letter-spacing:.06em;
  color:var(--fraco);font-weight:650;padding-top:18px !important;
}
.assinatura{
  margin-top:22px;padding-top:18px;border-top:1px solid var(--borda);
  display:grid;grid-template-columns:repeat(auto-fit,minmax(230px,1fr));gap:22px 28px;
}
.assinatura .linha{border-bottom:1px solid var(--borda-forte);height:34px;margin-bottom:5px}
.assinatura small{color:var(--fraco);font-size:12px}

/* ---------- aviso ---------- */
.aviso{
  border:1px solid var(--ambar);background:var(--ambar-fundo);color:var(--ambar);
  border-radius:9px;padding:13px 15px;margin:14px 0;font-size:13.5px;
}
.aviso.perigo{border-color:var(--vermelho);background:var(--vermelho-fundo);color:var(--vermelho)}
.aviso.ok{border-color:var(--verde);background:var(--verde-fundo);color:var(--verde)}
.aviso b{display:block;margin-bottom:4px}
.aviso p{margin:0;max-width:76ch}

/* ---------- índice ---------- */
.cartoes{display:grid;grid-template-columns:repeat(auto-fit,minmax(290px,1fr));gap:14px}
a.cartao{
  display:block;text-decoration:none;color:inherit;background:var(--cartao);
  border:1px solid var(--borda);border-radius:12px;padding:19px 20px;box-shadow:var(--sombra);
}
a.cartao:hover{border-color:var(--azul)}
a.cartao .n{
  font:600 11.5px/1 ui-monospace,Consolas,monospace;color:var(--azul);
  letter-spacing:.08em;text-transform:uppercase;
}
a.cartao h3{margin:7px 0 6px;font-size:17px}
a.cartao p{margin:0 0 12px;color:var(--fraco);font-size:13.5px;max-width:42ch}
a.cartao .marcas{display:flex;flex-wrap:wrap;gap:6px}

/* ---------- pé ---------- */
footer{
  margin-top:28px;padding-top:16px;border-top:1px solid var(--borda);
  color:var(--fraco);font-size:12.5px;
}
footer p{margin:0 0 5px;max-width:80ch}
code{
  font-family:ui-monospace,SFMono-Regular,Consolas,monospace;font-size:.92em;
  background:var(--cinza-fundo);padding:1px 5px;border-radius:4px;
}

/* ---------- impressão ---------- */
@media print{
  :root{
    --fundo:#fff;--cartao:#fff;--texto:#000;--fraco:#444;
    --borda:#bbb;--borda-forte:#888;--sombra:none;
    --vermelho-fundo:#fff;--ambar-fundo:#fff;--verde-fundo:#fff;
    --azul-fundo:#fff;--cinza-fundo:#fff;
  }
  body{background:#fff;font-size:11pt}
  .pagina{max-width:100%;padding:0}
  nav.abas{display:none}
  section.bloco,.veredito,.topo{
    box-shadow:none;border:1px solid #bbb;break-inside:avoid;page-break-inside:avoid;
  }
  .achado{break-inside:avoid;page-break-inside:avoid}
  .numero{break-inside:avoid}
  h3.sub{break-after:avoid;page-break-after:avoid}
  a{color:#000;text-decoration:none}
  @page{margin:14mm}
}
'@
}

# --------------------------------------------------------------------------
function New-RxPaginaHtml {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Titulo,
        [string] $Subtitulo = '',
        [string] $Identidade = '',
        [string] $Navegacao = '',
        [Parameter(Mandatory)] [string] $Conteudo,
        [string] $Rodape = ''
    )

    $css = Get-RxCss

    return @"
<!DOCTYPE html>
<html lang="pt-BR">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>$(Protect-RxHtml $Titulo)</title>
<style>
$css
</style>
</head>
<body>
<div class="pagina">

<div class="topo">
  <h1>$(Protect-RxHtml $Titulo)</h1>
  <div class="sub">$(Protect-RxHtml $Subtitulo)</div>
  $Identidade
</div>

$Navegacao

$Conteudo

<footer>
$Rodape
</footer>

</div>
</body>
</html>
"@
}

# --------------------------------------------------------------------------
function New-RxIdentidade {
    param([hashtable] $Campos, [string[]] $Ordem)

    if (-not $Ordem) { $Ordem = @($Campos.Keys) }

    $itens = foreach ($k in $Ordem) {
        if (-not $Campos.ContainsKey($k)) { continue }
        $v = $Campos[$k]
        if ($null -eq $v -or "$v" -eq '') { $v = '-' }
        "    <div><span>$(Protect-RxHtml $k)</span><b>$(Protect-RxHtml $v)</b></div>"
    }

    return "  <div class=`"identidade`">`n$($itens -join "`n")`n  </div>"
}

function New-RxNavegacao {
    param([string] $Atual)

    $paginas = @(
        @{ Arquivo = 'index.html';           Nome = 'Início' },
        @{ Arquivo = '01-diagnostico.html';  Nome = '1. Diagnóstico do PC' },
        @{ Arquivo = '02-memoria.html';      Nome = '2. Memória' },
        @{ Arquivo = '03-placa-mae.html';    Nome = '3. Placa-mãe e upgrades' }
    )

    $links = foreach ($p in $paginas) {
        $classe = if ($p.Arquivo -eq $Atual) { ' class="atual"' } else { '' }
        "  <a href=`"$($p.Arquivo)`"$classe>$($p.Nome)</a>"
    }

    return "<nav class=`"abas`">`n$($links -join "`n")`n</nav>"
}

# --------------------------------------------------------------------------
function New-RxVeredito {
    param(
        [string] $Rotulo = 'Conclusão',
        [Parameter(Mandatory)] [string] $Titulo,
        [string] $Texto = '',
        [ValidateSet('ruim', 'atencao', 'bom', 'neutro')] [string] $Tom = 'neutro'
    )

    $paragrafos = ''
    if ($Texto) {
        # Linha vazia separa parágrafo; quebra solta vira espaço.
        foreach ($p in ($Texto -split "(?:\r?\n)\s*(?:\r?\n)")) {
            $limpo = ($p -replace '\s+', ' ').Trim()
            if ($limpo) { $paragrafos += "  <p>$(Protect-RxHtml $limpo)</p>`n" }
        }
    }

    return @"
<div class="veredito $Tom">
  <div class="rotulo">$(Protect-RxHtml $Rotulo)</div>
  <h2>$(Protect-RxHtml $Titulo)</h2>
$paragrafos</div>
"@
}

function New-RxBloco {
    param(
        [Parameter(Mandatory)] [string] $Titulo,
        [string] $Ajuda = '',
        [Parameter(Mandatory)] [string] $Conteudo
    )
    $ajudaHtml = if ($Ajuda) { "  <p class=`"ajuda`">$(Protect-RxHtml $Ajuda)</p>`n" } else { '' }
    return @"
<section class="bloco">
  <h2>$(Protect-RxHtml $Titulo)</h2>
$ajudaHtml$Conteudo
</section>
"@
}

function New-RxSubtitulo {
    param([Parameter(Mandatory)] [string] $Texto)
    return "  <h3 class=`"sub`">$(Protect-RxHtml $Texto)</h3>`n"
}

# --------------------------------------------------------------------------
function New-RxNumeros {
    param([array] $Itens)   # @{ Valor=; Nome=; Tom='ruim|atencao|bom|' }

    $blocos = foreach ($i in $Itens) {
        $tom = if ($i.Tom) { " $($i.Tom)" } else { '' }
        "    <div class=`"numero$tom`"><div class=`"valor`">$(Protect-RxHtml $i.Valor)</div><div class=`"nome`">$(Protect-RxHtml $i.Nome)</div></div>"
    }
    return "  <div class=`"numeros`">`n$($blocos -join "`n")`n  </div>`n"
}

function New-RxBarra {
    param([int] $Porcento, [string] $Tom = '')
    $p = [Math]::Max(0, [Math]::Min(100, $Porcento))
    $classe = if ($Tom) { " class=`"$Tom`"" } else { '' }
    return "  <div class=`"barra`"><i$classe style=`"width:$p%`"></i></div>`n"
}

function New-RxTabela {
    param(
        # AllowEmptyString porque coluna sem titulo e uso legitimo: a coluna
        # que so carrega etiqueta nao precisa de cabecalho. Sem isto, o
        # PowerShell recusa o array inteiro por causa de uma string vazia.
        [Parameter(Mandatory)] [AllowEmptyString()] [string[]] $Colunas,
        [Parameter(Mandatory)] [array] $Linhas,   # array de array de celulas
        [string[]] $Classes = @()                 # classe por coluna: '', 'num', 'mono'
    )

    $cabeca = foreach ($c in $Colunas) { "<th>$(Protect-RxHtml $c)</th>" }

    $corpo = foreach ($linha in $Linhas) {
        $destaque = ''
        $celulas = @()
        for ($i = 0; $i -lt $linha.Count; $i++) {
            $valor = $linha[$i]
            # Célula já em HTML (etiqueta, por exemplo) começa com '<'.
            $conteudo = if ("$valor".StartsWith('<')) { "$valor" } else { Protect-RxHtml $valor }
            $classe = if ($i -lt $Classes.Count -and $Classes[$i]) { " class=`"$($Classes[$i])`"" } else { '' }
            $celulas += "<td$classe>$conteudo</td>"
        }
        "      <tr$destaque>$($celulas -join '')</tr>"
    }

    return @"
  <div class="rolagem">
    <table>
      <thead><tr>$($cabeca -join '')</tr></thead>
      <tbody>
$($corpo -join "`n")
      </tbody>
    </table>
  </div>
"@
}

function New-RxEtiqueta {
    param([Parameter(Mandatory)] [string] $Texto, [string] $Tipo = 'info')
    return "<span class=`"etiqueta et-$Tipo`">$(Protect-RxHtml $Texto)</span>"
}

function New-RxAviso {
    param(
        [Parameter(Mandatory)] [string] $Titulo,
        [string] $Texto = '',
        [ValidateSet('', 'perigo', 'ok')] [string] $Tom = ''
    )
    $classe = if ($Tom) { "aviso $Tom" } else { 'aviso' }
    $p = if ($Texto) { "<p>$(Protect-RxHtml (($Texto -replace '\s+', ' ').Trim()))</p>" } else { '' }
    return "  <div class=`"$classe`"><b>$(Protect-RxHtml $Titulo)</b>$p</div>`n"
}

# --------------------------------------------------------------------------
# Um achado do motor de regras, em cartão.
# --------------------------------------------------------------------------
function New-RxAchadoHtml {
    param([Parameter(Mandatory)] $Achado, [switch] $SemResolve)

    $classe = switch ($Achado.Gravidade) {
        'CRITICO' { 'critico' }
        'ATENCAO' { 'atencao' }
        default   { 'info' }
    }
    $tomGrav = switch ($Achado.Gravidade) {
        'CRITICO' { 'critico' }
        'ATENCAO' { 'atencao' }
        default   { 'info' }
    }
    $tomTipo = switch ($Achado.Tipo) {
        'HARDWARE' { 'critico' }
        'SOFTWARE' { 'azul' }
        'LIMITE'   { 'atencao' }
        default    { 'info' }
    }

    $etiquetas = (New-RxEtiqueta -Texto $Achado.Tipo -Tipo $tomTipo) +
                 (New-RxEtiqueta -Texto $Achado.Gravidade -Tipo $tomGrav)

    $resolve = ''
    if (-not $SemResolve -and $Achado.Formatar) {
        $resolve = "  <div class=`"resolve`">Formatar resolve? <b>$(Protect-RxHtml $Achado.Formatar)</b></div>`n"
    }

    $cliente = ''
    if ($Achado.ParaOCliente) {
        $t = ($Achado.ParaOCliente -replace '\s+', ' ').Trim()
        $cliente = "  <p class=`"cliente`">$(Protect-RxHtml $t)</p>`n"
    }

    return @"
  <div class="achado $classe">
    <div class="cabeca"><h4>$(Protect-RxHtml $Achado.Titulo)</h4>$etiquetas</div>
    <div class="evidencia"><b>Evidência:</b> $(Protect-RxHtml $Achado.Evidencia)</div>
$cliente$resolve  </div>
"@
}

Export-ModuleMember -Function Protect-RxHtml, Format-RxNumero, Format-RxGB, Format-RxInteiro,
                              Get-RxCss, New-RxPaginaHtml, New-RxIdentidade,
                              New-RxNavegacao, New-RxVeredito, New-RxBloco, New-RxSubtitulo,
                              New-RxNumeros, New-RxBarra, New-RxTabela, New-RxEtiqueta,
                              New-RxAviso, New-RxAchadoHtml
