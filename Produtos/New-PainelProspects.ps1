<#
.SYNOPSIS
    Raio-X de TI :: Painel comercial de prospects (HTML unico).

.DESCRIPTION
    Cruza a base de empresas (dominio, segmento, cidade, telefone) com o
    resultado da triagem e gera UM arquivo HTML autocontido, com busca,
    filtro por faixa e segmento, gancho pronto para copiar e link direto
    para o WhatsApp quando o numero publico e celular.

    NOTA DE ARQUITETURA - por que este produto NAO usa RaioX.Relatorio.psm1:
    a regra "todo produto usa o motor de relatorio" existe para o material
    que vai para a mao do CLIENTE, onde padronizacao e pontuacao importam.
    Este arquivo e ferramenta interna de trabalho, com necessidade oposta:
    filtrar, buscar, copiar e marcar progresso. Forcar o motor aqui daria
    um relatorio bonito e inutil para a tarefa.

.PARAMETER Base
    CSV com Dominio,Empresa,Segmento,Cidade,Telefone.

.PARAMETER Triagem
    CSV gerado pelo Invoke-TriagemLote.ps1.

.PARAMETER Saida
    Caminho do HTML. Padrao: ..\Relatorios\painel-prospects.html

.EXAMPLE
    .\New-PainelProspects.ps1 -Base ..\Comercial\base-empresas.csv `
        -Triagem ..\Relatorios\triagem-completa.csv -Abrir
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Base,
    [Parameter(Mandatory = $true)][string]$Triagem,
    [string]$Saida,
    [switch]$Abrir
)

$ErrorActionPreference = 'Stop'
$raizSuite = Split-Path -Parent $PSScriptRoot

if (-not $Saida) { $Saida = Join-Path $raizSuite 'Relatorios\painel-prospects.html' }

# ARMADILHA DO POWERSHELL - nao renomeie estas variaveis de volta:
# o parametro e declarado [string]$Triagem, e PowerShell nao diferencia
# maiusculas. Escrever "$triagem = Import-Csv ..." atribui a MESMA variavel,
# que continua com o tipo travado em [string] - e o array de objetos e
# convertido silenciosamente numa unica string. O sintoma aparece so depois,
# como "indice de matriz avaliado como nulo". Variavel de trabalho sempre com
# nome diferente do parametro.
$dadosEmpresas = Import-Csv -Path $Base
$dadosTriagem  = Import-Csv -Path $Triagem

$porDominio = @{}
foreach ($t in $dadosTriagem) { $porDominio[$t.Dominio] = $t }

function Esc([string]$s) {
    if ($null -eq $s) { return '' }
    return ($s -replace '&', '&amp;' -replace '<', '&lt;' -replace '>', '&gt;' -replace '"', '&quot;')
}

# Celular brasileiro publicado pela empresa vira link de WhatsApp; fixo nao.
# 11 digitos com o nono digito = movel. Abaixo disso e fixo, e mandar
# mensagem para fixo so queima a abordagem.
function Get-LinkWhatsapp([string]$Telefone) {
    if (-not $Telefone) { return $null }
    $d = ($Telefone -replace '\D', '')
    if ($d.Length -eq 11 -and $d.Substring(2, 1) -eq '9') { return "https://wa.me/55$d" }
    return $null
}

$linhas = New-Object System.Collections.Generic.List[object]

foreach ($e in $dadosEmpresas) {
    $t = $null
    if ($porDominio.ContainsKey($e.Dominio)) { $t = $porDominio[$e.Dominio] }

    $temp   = -3
    $faixa  = 'NAO TRIADO'
    $nota   = ''
    $gancho = ''
    $achados = ''
    $obs    = ''
    $rel    = ''

    if ($t) {
        $temp    = [int]$t.Temperatura
        $faixa   = $t.Faixa
        $nota    = $t.Nota
        $gancho  = $t.Gancho
        $achados = $t.Achados
        $obs     = $t.Observacao
        $rel     = $t.Relatorio
    }

    $linhas.Add([pscustomobject]@{
        Dominio   = $e.Dominio
        Empresa   = $e.Empresa
        Segmento  = $e.Segmento
        Cidade    = $e.Cidade
        Telefone  = $e.Telefone
        Whatsapp  = Get-LinkWhatsapp $e.Telefone
        Temp      = $temp
        Faixa     = $faixa
        Nota      = $nota
        Gancho    = $gancho
        Achados   = $achados
        Obs       = $obs
        Relatorio = $rel
    })
}

$ordenado = $linhas | Sort-Object -Property Temp -Descending

$totQuente = @($ordenado | Where-Object { $_.Faixa -eq 'QUENTE' }).Count
$totMorno  = @($ordenado | Where-Object { $_.Faixa -eq 'MORNO'  }).Count
$totFrio   = @($ordenado | Where-Object { $_.Faixa -eq 'FRIO'   }).Count
$totMarca  = @($ordenado | Where-Object { $_.Faixa -eq 'MARCA'  }).Count
$totZap    = @($ordenado | Where-Object { $_.Whatsapp }).Count
$totTel    = @($ordenado | Where-Object { $_.Telefone }).Count

$segmentos = ($ordenado | Select-Object -ExpandProperty Segmento -Unique | Sort-Object)
$opcoesSeg = ($segmentos | ForEach-Object { "<option value=""$(Esc $_)"">$(Esc $_)</option>" }) -join ''

$sb = New-Object System.Text.StringBuilder
foreach ($l in $ordenado) {
    $classe = switch ($l.Faixa) {
        'QUENTE'    { 'q' }
        'MORNO'     { 'm' }
        'FRIO'      { 'f' }
        'MARCA'     { 'mc' }
        'DESCARTAR' { 'd' }
        default     { 'n' }
    }

    $conflito = ''
    if ($l.Segmento -like '*CONFLITO*') {
        $conflito = '<span class="alerta">verificar exclusividade</span>'
    }

    $contato = '<span class="vazio">nao coletado</span>'
    if ($l.Whatsapp) {
        $contato = "<a class=""zap"" href=""$(Esc $l.Whatsapp)"" target=""_blank"">$(Esc $l.Telefone)</a>"
    } elseif ($l.Telefone) {
        $contato = "<span class=""fixo"">$(Esc $l.Telefone)</span>"
    }

    $linkRel = ''
    if ($l.Relatorio) {
        $linkRel = "<a class=""rel"" href=""file:///$(Esc ($l.Relatorio -replace '\\','/'))"" target=""_blank"">relatorio</a>"
    }

    $blocoGancho = ''
    if ($l.Gancho) {
        $blocoGancho = @"
<div class="gancho">
  <button class="copiar" data-texto="$(Esc $l.Gancho)">copiar gancho</button>
  <p>$(Esc $l.Gancho)</p>
</div>
"@
    }

    $blocoObs = ''
    if ($l.Obs) { $blocoObs = "<p class=""obs"">$(Esc $l.Obs)</p>" }

    [void]$sb.Append(@"
<tr class="linha $classe" data-seg="$(Esc $l.Segmento)" data-faixa="$(Esc $l.Faixa)"
    data-busca="$(Esc ("$($l.Empresa) $($l.Dominio) $($l.Segmento) $($l.Cidade)".ToLower()))">
  <td class="c-check"><input type="checkbox" class="feito"></td>
  <td class="c-temp"><span class="badge $classe">$($l.Temp)</span></td>
  <td class="c-emp">
    <strong>$(Esc $l.Empresa)</strong> $conflito<br>
    <span class="dom">$(Esc $l.Dominio)</span>
    <span class="meta">$(Esc $l.Segmento) &middot; $(Esc $l.Cidade)</span>
    $blocoGancho
    $blocoObs
  </td>
  <td class="c-not">$(Esc $l.Nota)</td>
  <td class="c-ach">$(Esc $l.Achados)</td>
  <td class="c-con">$contato<br>$linkRel</td>
</tr>
"@)
}

$dataGeracao = Get-Date -Format 'dd/MM/yyyy HH:mm'

$html = @"
<!DOCTYPE html>
<html lang="pt-BR">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Painel de Prospects - Raio-X de TI</title>
<style>
*{box-sizing:border-box}
body{margin:0;font:15px/1.5 -apple-system,Segoe UI,Roboto,sans-serif;color:#1a1a1a;background:#f4f5f7}
header{background:#12263f;color:#fff;padding:22px 28px}
header h1{margin:0 0 4px;font-size:20px}
header p{margin:0;opacity:.75;font-size:13px}
.stats{display:flex;flex-wrap:wrap;gap:10px;padding:18px 28px;background:#fff;border-bottom:1px solid #e0e3e8}
.stat{background:#f4f5f7;border-radius:8px;padding:10px 16px;min-width:104px}
.stat b{display:block;font-size:22px;line-height:1.1}
.stat span{font-size:11px;text-transform:uppercase;letter-spacing:.5px;color:#5a6472}
.controles{display:flex;flex-wrap:wrap;gap:10px;padding:16px 28px;background:#fff;border-bottom:1px solid #e0e3e8;position:sticky;top:0;z-index:5}
input[type=search],select{padding:9px 12px;border:1px solid #c9cfd8;border-radius:7px;font-size:14px;background:#fff}
input[type=search]{flex:1;min-width:220px}
table{width:100%;border-collapse:collapse;background:#fff}
th{text-align:left;font-size:11px;text-transform:uppercase;letter-spacing:.5px;color:#5a6472;padding:10px 12px;border-bottom:2px solid #e0e3e8}
td{padding:12px;border-bottom:1px solid #eceef1;vertical-align:top}
tr.oculto{display:none}
tr.concluido{opacity:.4}
.badge{display:inline-block;min-width:38px;text-align:center;padding:4px 8px;border-radius:6px;font-weight:700;font-size:13px;color:#fff}
.badge.q{background:#c0392b}.badge.m{background:#d68910}.badge.f{background:#5a8dcc}
.badge.mc{background:#7d5ba6}.badge.d,.badge.n{background:#9aa3ad}
.dom{font-family:ui-monospace,Consolas,monospace;font-size:12px;color:#5a6472}
.meta{display:block;font-size:12px;color:#7a828c;margin-top:2px}
.alerta{display:inline-block;background:#fdecea;color:#a4281c;border:1px solid #f5b7b1;border-radius:5px;padding:1px 7px;font-size:11px;font-weight:600}
.gancho{margin-top:9px;background:#f7f9fb;border-left:3px solid #12263f;border-radius:0 6px 6px 0;padding:9px 11px}
.gancho p{margin:6px 0 0;font-size:13px;color:#33404f}
.obs{margin:7px 0 0;font-size:12px;color:#a4281c;font-style:italic}
button.copiar{background:#12263f;color:#fff;border:0;border-radius:5px;padding:4px 10px;font-size:11px;cursor:pointer}
button.copiar:hover{background:#1d3a5c}
.c-temp{width:64px}.c-not{width:52px;font-weight:600}.c-ach{width:190px;font-size:12px;color:#5a6472}
.c-con{width:170px;font-size:13px}.c-check{width:34px}
a.zap{color:#0b7a3b;font-weight:600;text-decoration:none}a.zap:hover{text-decoration:underline}
.fixo{color:#33404f}.vazio{color:#a9b0b8;font-size:12px}
a.rel{font-size:11px;color:#5a8dcc;text-decoration:none}
footer{padding:22px 28px;font-size:12px;color:#5a6472}
@media print{.controles,.c-check,button.copiar{display:none}body{background:#fff}}
</style>
</head>
<body>
<header>
  <h1>Painel de Prospects &mdash; Raio-X de TI</h1>
  <p>Goi&acirc;nia e An&aacute;polis &middot; gerado em $dataGeracao &middot; ordenado por temperatura comercial</p>
</header>

<div class="stats">
  <div class="stat"><b>$($ordenado.Count)</b><span>empresas</span></div>
  <div class="stat"><b>$totQuente</b><span>quente</span></div>
  <div class="stat"><b>$totMorno</b><span>morno</span></div>
  <div class="stat"><b>$totFrio</b><span>frio</span></div>
  <div class="stat"><b>$totMarca</b><span>marca</span></div>
  <div class="stat"><b>$totTel</b><span>com telefone</span></div>
  <div class="stat"><b>$totZap</b><span>com whatsapp</span></div>
</div>

<div class="controles">
  <input type="search" id="busca" placeholder="Buscar empresa, dominio, segmento ou cidade...">
  <select id="fFaixa">
    <option value="">Todas as faixas</option>
    <option value="QUENTE">Quente</option>
    <option value="MORNO">Morno</option>
    <option value="FRIO">Frio</option>
    <option value="MARCA">Marca</option>
    <option value="DESCARTAR">Descartar</option>
  </select>
  <select id="fSeg"><option value="">Todos os segmentos</option>$opcoesSeg</select>
  <label style="display:flex;align-items:center;gap:6px;font-size:13px">
    <input type="checkbox" id="soZap"> so com WhatsApp
  </label>
</div>

<table>
<thead><tr>
  <th></th><th>Temp</th><th>Empresa</th><th>Nota</th><th>Achados</th><th>Contato</th>
</tr></thead>
<tbody id="corpo">
$($sb.ToString())
</tbody>
</table>

<footer>
  <p><strong>Como usar:</strong> comece de cima, fale com no m&aacute;ximo 5 por dia. Marque o
  checkbox ao contatar. O gancho j&aacute; est&aacute; em linguagem de dono &mdash; n&atilde;o adicione jarg&atilde;o t&eacute;cnico.</p>
  <p><strong>Antes de abordar:</strong> empresas marcadas <em>verificar exclusividade</em> s&atilde;o do
  mercado do seu empregador. Leia a cl&aacute;usula do contrato de trabalho antes do primeiro contato.</p>
  <p><strong>Telefones:</strong> coletados de fonte p&uacute;blica (site da empresa e diret&oacute;rios comerciais).
  Campos em branco n&atilde;o foram encontrados &mdash; nenhum n&uacute;mero foi inferido ou completado.</p>
</footer>

<script>
var busca=document.getElementById('busca'),fFaixa=document.getElementById('fFaixa'),
    fSeg=document.getElementById('fSeg'),soZap=document.getElementById('soZap'),
    linhas=[].slice.call(document.querySelectorAll('tr.linha'));

function filtrar(){
  var q=busca.value.toLowerCase().trim(),f=fFaixa.value,s=fSeg.value,z=soZap.checked;
  linhas.forEach(function(tr){
    var ok=(!q||tr.dataset.busca.indexOf(q)>-1)&&(!f||tr.dataset.faixa===f)&&
           (!s||tr.dataset.seg===s)&&(!z||tr.querySelector('a.zap'));
    tr.classList.toggle('oculto',!ok);
  });
}
[busca,fFaixa,fSeg,soZap].forEach(function(el){
  el.addEventListener('input',filtrar);el.addEventListener('change',filtrar);
});

document.addEventListener('click',function(ev){
  var b=ev.target.closest('button.copiar');
  if(!b)return;
  var t=b.dataset.texto;
  function feito(){var o=b.textContent;b.textContent='copiado';setTimeout(function(){b.textContent=o},1400)}
  if(navigator.clipboard&&navigator.clipboard.writeText){navigator.clipboard.writeText(t).then(feito)}
  else{var ta=document.createElement('textarea');ta.value=t;document.body.appendChild(ta);
       ta.select();document.execCommand('copy');document.body.removeChild(ta);feito()}
});

document.addEventListener('change',function(ev){
  if(!ev.target.classList.contains('feito'))return;
  ev.target.closest('tr').classList.toggle('concluido',ev.target.checked);
});
</script>
</body>
</html>
"@

$pasta = Split-Path -Parent $Saida
if ($pasta -and -not (Test-Path $pasta)) { New-Item -ItemType Directory -Path $pasta -Force | Out-Null }

# UTF8 com BOM para o navegador nao errar a acentuacao ao abrir via file://
[System.IO.File]::WriteAllText($Saida, $html, (New-Object System.Text.UTF8Encoding $true))

Write-Host ''
Write-Host "  Painel gerado: $Saida" -ForegroundColor Cyan
Write-Host ("  {0} empresas | QUENTE {1} | MORNO {2} | FRIO {3} | MARCA {4}" -f `
    $ordenado.Count, $totQuente, $totMorno, $totFrio, $totMarca)
Write-Host ("  Com telefone: {0} | com link de WhatsApp: {1}" -f $totTel, $totZap)
Write-Host ''

if ($Abrir) { Start-Process $Saida }

[pscustomobject]@{
    Arquivo  = $Saida
    Empresas = $ordenado.Count
    Quente   = $totQuente
    Morno    = $totMorno
    Frio     = $totFrio
    Marca    = $totMarca
    ComZap   = $totZap
}
