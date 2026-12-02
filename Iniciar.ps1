<#
.SYNOPSIS
    Raio-X de TI :: Atalho de abertura.

.DESCRIPTION
    Abre o manual e o painel de prospects, e avisa se algo estiver faltando.
    E o unico arquivo que voce precisa lembrar: clique com o botao direito e
    escolha "Executar com o PowerShell".

.PARAMETER SoPainel
    Abre apenas o painel de prospects, sem o manual.
#>
[CmdletBinding()]
param([switch]$SoPainel)

$ErrorActionPreference = 'Stop'
$raiz = $PSScriptRoot

$manual = Join-Path $raiz 'MANUAL.html'
$painel = Join-Path $raiz 'Relatorios\painel-prospects.html'
$csv    = Join-Path $raiz 'Relatorios\triagem-completa.csv'

Write-Host ''
Write-Host '  Raio-X de TI' -ForegroundColor Cyan
Write-Host '  ------------------------------------------------------------'

$faltando = @()
if (-not (Test-Path $manual)) { $faltando += 'MANUAL.html' }
if (-not (Test-Path $painel)) { $faltando += 'Relatorios\painel-prospects.html' }

if ($faltando.Count -gt 0) {
    Write-Host '  Faltando:' -ForegroundColor Red
    $faltando | ForEach-Object { Write-Host "    - $_" -ForegroundColor Red }
    if (-not (Test-Path $painel)) {
        Write-Host ''
        Write-Host '  Para gerar o painel:' -ForegroundColor Yellow
        Write-Host '    .\Produtos\New-PainelProspects.ps1 -Base .\Comercial\base-empresas.csv `'
        Write-Host '        -Triagem .\Relatorios\triagem-completa.csv -Abrir'
    }
    Write-Host ''
    return
}

if (Test-Path $csv) {
    $t = Import-Csv $csv
    $q = @($t | Where-Object { $_.Faixa -eq 'QUENTE' }).Count
    $m = @($t | Where-Object { $_.Faixa -eq 'MORNO'  }).Count
    Write-Host ("  {0} empresas na base  |  QUENTE {1}  |  MORNO {2}" -f $t.Count, $q, $m)
}

$relatorios = @(Get-ChildItem (Join-Path $raiz 'Relatorios\*.html') -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -ne 'painel-prospects.html' })
Write-Host ("  {0} relatorios prontos para virar PDF" -f $relatorios.Count)
Write-Host '  ------------------------------------------------------------'
Write-Host '  Meta de hoje: 5 abordagens. Comece de cima.' -ForegroundColor Yellow
Write-Host ''

Start-Process $painel
if (-not $SoPainel) { Start-Process $manual }
