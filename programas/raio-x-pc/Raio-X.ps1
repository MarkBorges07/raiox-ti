#Requires -Version 5.1
<#
.SYNOPSIS
    Raio-X da maquina: analisa tudo ANTES de formatar e antes de passar o preco.

.DESCRIPTION
    Roda na maquina do cliente, levanta o estado real dela e responde a
    pergunta que decide o servico:

        formatar vai resolver, ou tem peca com defeito?

    Separa o diagnostico em tres caixas:
      HARDWARE -> peca com defeito. Formatar NAO resolve, e o problema volta.
      SOFTWARE -> virus, lixo, sistema machucado. Formatar RESOLVE.
      LIMITE   -> a peca funciona mas e fraca. So upgrade muda.

    E entrega, no mesmo papel:
      - a conclusao em portugues simples, com a evidencia de cada afirmacao;
      - o checklist do que precisa ser salvo antes de apagar o disco, com os GB;
      - o orcamento em itens (sem valores - o preco e seu).

    ------------------------------------------------------------------
    SOMENTE LEITURA NA MAQUINA DO CLIENTE.
    Nao instala, nao desinstala, nao limpa, nao formata, nao copia dado
    nenhum. O unico arquivo que este programa cria e o proprio laudo, na
    pasta que voce escolher - por padrao, aqui dentro de Relatorios\.
    ------------------------------------------------------------------

.PARAMETER Cliente
    Nome do cliente, para sair impresso no laudo. Opcional.

.PARAMETER Tecnico
    Seu nome, para sair impresso no laudo. Opcional.

.PARAMETER Pasta
    Onde salvar o laudo. Padrao: .\Relatorios

.PARAMETER SemBackup
    Pula a varredura dos dados do cliente. A varredura e a parte lenta
    (ela soma o tamanho de cada pasta). Use quando quiser so o diagnostico
    rapido de hardware/software.

.PARAMETER SemMemoria
    Pula o diagnostico de memoria (telas azuis, pentes, teste anterior).

.PARAMETER DiasMemoria
    Quantos dias de historico de tela azul analisar. Padrao: 90.
    Aumente quando o cliente disser "da tela azul de vez em quando" -
    defeito intermitente pode ter a ultima ocorrencia fora da janela.

.PARAMETER SemAnexo
    Nao escreve o arquivo .json com a coleta crua.

.EXAMPLE
    .\Raio-X.ps1
    Analise completa, laudo salvo em .\Relatorios

.EXAMPLE
    .\Raio-X.ps1 -Cliente "Maria Souza" -Tecnico "Marcos"
    Laudo ja com os nomes preenchidos, pronto para imprimir.

.EXAMPLE
    .\Raio-X.ps1 -SemBackup
    So o diagnostico, sem medir os dados a salvar. Bem mais rapido.
#>
[CmdletBinding()]
param(
    [string] $Cliente = '',
    [string] $Tecnico = '',
    [string] $Pasta   = '',
    [switch] $SemBackup,
    [switch] $SemMemoria,
    [switch] $SemPlacaMae,
    [int]    $DiasMemoria = 90,
    [switch] $SemAnexo,
    [switch] $NaoAbrir
)

$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$inicio = Get-Date

# ------------------------------------------------------------------
Import-Module (Join-Path $PSScriptRoot 'Modulos\RaioX.Coleta.psm1')    -Force
Import-Module (Join-Path $PSScriptRoot 'Modulos\RaioX.Memoria.psm1')   -Force
Import-Module (Join-Path $PSScriptRoot 'Modulos\RaioX.PlacaMae.psm1')  -Force
Import-Module (Join-Path $PSScriptRoot 'Modulos\RaioX.Regras.psm1')    -Force
Import-Module (Join-Path $PSScriptRoot 'Modulos\RaioX.Backup.psm1')    -Force
Import-Module (Join-Path $PSScriptRoot 'Modulos\RaioX.Relatorio.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'Modulos\RaioX.Html.psm1')      -Force
Import-Module (Join-Path $PSScriptRoot 'Modulos\RaioX.Paginas.psm1')   -Force

Write-Host ''
Write-Host '  RAIO-X DA MAQUINA' -ForegroundColor White
Write-Host '  analise somente de leitura - nada e alterado nesta maquina' -ForegroundColor DarkGray
Write-Host ''

if (-not (Test-RxAdmin)) {
    Write-Host '  AVISO: rodando sem administrador.' -ForegroundColor Yellow
    Write-Host '  A saude do disco e parte dos logs podem nao ser lidas.' -ForegroundColor Yellow
    Write-Host '  Para o laudo completo: botao direito no PowerShell > Executar como administrador.' -ForegroundColor Yellow
    Write-Host ''
}

# ------------------------------------------------------------------
Write-Host '  [1/6] lendo a maquina (hardware, disco, logs, programas)...' -ForegroundColor Cyan
$coleta = Get-RxColeta -Verbose:$VerbosePreference

$memoria = $null
if ($SemMemoria) {
    Write-Host '  [2/6] diagnostico de memoria: PULADO (-SemMemoria)' -ForegroundColor DarkGray
} else {
    Write-Host '  [2/6] analisando a memoria (telas azuis, pentes, teste anterior)...' -ForegroundColor Cyan
    $memoria = Get-RxMemoria -Dias $DiasMemoria -Verbose:$VerbosePreference
}

$placa = $null
$upgrades = @()
$win11 = $null
if ($SemPlacaMae) {
    Write-Host '  [3/6] placa-mae e upgrades: PULADO (-SemPlacaMae)' -ForegroundColor DarkGray
} else {
    Write-Host '  [3/6] lendo a placa-mae e calculando os upgrades possiveis...' -ForegroundColor Cyan
    $placa = Get-RxPlacaMae -Verbose:$VerbosePreference
}

$backup = $null
if ($SemBackup) {
    Write-Host '  [4/6] varredura de dados do cliente: PULADA (-SemBackup)' -ForegroundColor DarkGray
} else {
    Write-Host '  [4/6] medindo os dados do cliente (esta e a parte demorada)...' -ForegroundColor Cyan
    $backup = Get-RxBackup -Verbose:$VerbosePreference
}

Write-Host '  [5/6] cruzando os sinais e classificando...' -ForegroundColor Cyan
$achados   = @(Get-RxAchados -Coleta $coleta -Backup $backup -Memoria $memoria)
$veredito  = Get-RxVeredito -Achados $achados
$orcamento = Get-RxOrcamento -Achados $achados -Backup $backup

if ($placa) {
    # Os upgrades dependem do diagnostico: nao faz sentido recomendar SSD sem
    # saber que o disco de hoje e mecanico, nem memoria sem saber se falta.
    $upgrades = @(Get-RxUpgrades -Placa $placa -Coleta $coleta -Memoria $memoria)
    $win11    = Get-RxCompatibilidadeWindows11 -Placa $placa -Coleta $coleta
}

Write-Host '  [6/6] escrevendo os relatorios...' -ForegroundColor Cyan
$laudo = New-RxLaudo -Coleta $coleta -Achados $achados -Veredito $veredito `
                     -Orcamento $orcamento -Backup $backup -Memoria $memoria `
                     -Cliente $Cliente -Tecnico $Tecnico

# ------------------------------------------------------------------
if (-not $Pasta) { $Pasta = Join-Path $PSScriptRoot 'Relatorios' }
$nomeDaPasta = '{0}-{1}' -f $coleta.Sistema.Nome, (Get-Date -Format 'yyyy-MM-dd-HHmm')
$destino = Join-Path $Pasta $nomeDaPasta
if (-not (Test-Path $destino)) { New-Item -ItemType Directory -Path $destino -Force | Out-Null }

$arquivoLaudo = Join-Path $destino 'laudo.txt'
# UTF8 com BOM: e o que o Notepad do Windows entende sem embaralhar acento.
$laudo | Out-File -FilePath $arquivoLaudo -Encoding utf8 -Force

# ------------------------------------------------------------------
# As paginas HTML. Uma por assunto, mais o indice. Cada arquivo e
# autocontido: todo o CSS vai dentro, nada e buscado na internet.
# ------------------------------------------------------------------
$paginas  = [ordered]@{}
$falhas   = @()

# Cada pagina e montada dentro de try/catch e CONFERIDA antes de ser gravada.
# Sem isso, um erro no meio da montagem gera meia pagina e o script segue
# alegre - e voce so descobre na frente do cliente, com o relatorio cortado.
function Montar {
    param([string] $Nome, [scriptblock] $Como)
    try {
        $html = & $Como
        if (-not $html -or $html.Length -lt 500 -or $html -notmatch '</html>') {
            throw 'a pagina saiu vazia ou incompleta'
        }
        $script:paginas[$Nome] = $html
    } catch {
        $script:falhas += "$Nome : $($_.Exception.Message)"
    }
}

Montar 'index.html' {
    New-RxHtmlIndice -Coleta $coleta -Achados $achados -Veredito $veredito `
        -Backup $backup -Memoria $memoria -Placa $placa -Upgrades $upgrades `
        -Cliente $Cliente -Tecnico $Tecnico
}

Montar '01-diagnostico.html' {
    New-RxHtmlDiagnostico -Coleta $coleta -Achados $achados `
        -Veredito $veredito -Orcamento $orcamento -Backup $backup `
        -Cliente $Cliente -Tecnico $Tecnico
}

if ($memoria) {
    Montar '02-memoria.html' {
        New-RxHtmlMemoria -Coleta $coleta -Memoria $memoria `
            -Achados $achados -Cliente $Cliente -Tecnico $Tecnico
    }
}

if ($placa) {
    Montar '03-placa-mae.html' {
        New-RxHtmlPlacaMae -Coleta $coleta -Placa $placa `
            -Upgrades $upgrades -Windows11 $win11 -Cliente $Cliente -Tecnico $Tecnico
    }
}

foreach ($nome in $paginas.Keys) {
    $caminho = Join-Path $destino $nome
    # UTF8: a pagina declara <meta charset="utf-8"> e assim o acento sai certo
    # em qualquer navegador, inclusive abrindo direto do pendrive.
    $paginas[$nome] | Out-File -FilePath $caminho -Encoding utf8 -Force
}

if (-not $SemAnexo) {
    $coletaJson = Join-Path $destino 'coleta.json'
    # Guardar a coleta crua permite comparar a mesma maquina em outra visita.
    [pscustomobject]@{
        Coleta    = $coleta
        Memoria   = $memoria
        Achados   = $achados
        Veredito  = $veredito
        Orcamento = $orcamento
        Backup    = $backup
    } | ConvertTo-Json -Depth 7 | Out-File -FilePath $coletaJson -Encoding utf8 -Force
}

# ------------------------------------------------------------------
Show-RxResumo -Achados $achados -Veredito $veredito -Backup $backup

if ($upgrades -and @($upgrades).Count -gt 0) {
    Write-Host '  UPGRADES POSSIVEIS NESTA PLACA' -ForegroundColor White
    foreach ($u in @($upgrades | Where-Object { $_.Viavel })) {
        $cor = switch ($u.Prioridade) { 1 { 'Yellow' } 2 { 'Cyan' } default { 'DarkGray' } }
        Write-Host ("    [P{0}] {1,-14} {2}" -f $u.Prioridade, $u.Area, $u.Titulo) -ForegroundColor $cor
    }
    Write-Host ''
}

$indice = Join-Path $destino 'index.html'

if ($falhas.Count -gt 0) {
    Write-Host '  ATENCAO: alguma(s) pagina(s) NAO foram geradas:' -ForegroundColor Red
    foreach ($f in $falhas) { Write-Host "    $f" -ForegroundColor Red }
    Write-Host '  O laudo.txt saiu completo e pode ser usado no lugar.' -ForegroundColor Yellow
    Write-Host ''
}

Write-Host '  RELATORIOS GERADOS' -ForegroundColor White
Write-Host ("    {0}" -f $indice) -ForegroundColor Green
foreach ($nome in $paginas.Keys) {
    if ($nome -eq 'index.html') { continue }
    Write-Host ("    {0}" -f (Join-Path $destino $nome)) -ForegroundColor DarkGray
}
Write-Host ("    {0}" -f $arquivoLaudo) -ForegroundColor DarkGray
if (-not $SemAnexo) {
    Write-Host ("    {0}" -f (Join-Path $destino 'coleta.json')) -ForegroundColor DarkGray
}
Write-Host ''
Write-Host ("  levou {0} segundos" -f [math]::Round(((Get-Date) - $inicio).TotalSeconds)) -ForegroundColor DarkGray
Write-Host ''
Write-Host '  Abra o index.html no navegador. Para imprimir ou mandar por WhatsApp:' -ForegroundColor Green
Write-Host '  Ctrl+P na pagina e escolha "Salvar como PDF".' -ForegroundColor Green
Write-Host ''

# Abrir o indice e o comportamento util no atendimento: voce ja chega na
# tela que vai mostrar ao cliente. -NaoAbrir existe para quando o Raio-X
# roda sozinho, sem ninguem na frente da maquina.
if (-not $NaoAbrir) {
    try { Start-Process $indice } catch { }
}

exit 0
