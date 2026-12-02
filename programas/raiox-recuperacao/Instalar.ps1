#Requires -Version 5.1
<#
.SYNOPSIS
    Compila e instala o Raio-X Recuperação de Dados nesta máquina.

.DESCRIPTION
    Não baixa nada e não instala dependência: o compilador C# já vem dentro do
    Windows (.NET Framework). O resultado é um .exe nativo de verdade.

    O que este instalador faz:
      1. compila os fontes de Fonte\ num único .exe;
      2. roda o autoteste do motor - e ABORTA a instalação se algum teste
         falhar, porque programa de recuperação com defeito destrói dados;
      3. copia o .exe para a pasta de instalação;
      4. cria atalho no Menu Iniciar e na Área de Trabalho, já marcados para
         pedir administrador (sem isso o programa não lê disco direto).

    Pasta de instalação padrão: %LOCALAPPDATA%\Programas\RaioX-Recuperacao
    Não precisa de administrador para INSTALAR - só para USAR.

.PARAMETER Pasta
    Onde instalar. Padrão: %LOCALAPPDATA%\Programas\RaioX-Recuperacao

.PARAMETER SemAtalhos
    Não cria atalhos.

.PARAMETER SemTeste
    Pula o autoteste. Não recomendado.
#>
[CmdletBinding()]
param(
    [string] $Pasta = (Join-Path $env:LOCALAPPDATA 'Programas\RaioX-Recuperacao'),
    [switch] $SemAtalhos,
    [switch] $SemTeste
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

function Passo { param([string]$T) Write-Host "`n  $T" -ForegroundColor Cyan }
function Ok    { param([string]$T) Write-Host "  OK    $T" -ForegroundColor Green }
function Erro  { param([string]$T) Write-Host "  ERRO  $T" -ForegroundColor Red }
function Nota  { param([string]$T) Write-Host "        $T" -ForegroundColor DarkGray }

Write-Host ''
Write-Host '  ===========================================================' -ForegroundColor White
Write-Host '   RAIO-X RECUPERACAO DE DADOS - instalacao' -ForegroundColor White
Write-Host '  ===========================================================' -ForegroundColor White

# ---------------------------------------------------------------------------
Passo '1/5  procurando o compilador C# do Windows'

$csc = $null
foreach ($v in @('v4.0.30319')) {
    foreach ($arq in @('Framework64', 'Framework')) {
        $tentativa = "C:\Windows\Microsoft.NET\$arq\$v\csc.exe"
        if (Test-Path $tentativa) { $csc = $tentativa; break }
    }
    if ($csc) { break }
}

if (-not $csc) {
    Erro 'nao achei o compilador C# (csc.exe) nesta maquina.'
    Nota 'Ele faz parte do .NET Framework 4, que vem no Windows 8 em diante.'
    Nota 'Em Windows 7, instale o .NET Framework 4.8 e rode de novo.'
    exit 1
}
Ok "compilador: $csc"

$plataforma = if ($csc -match 'Framework64') { 'x64' } else { 'x86' }
Nota "compilando para $plataforma"

# ---------------------------------------------------------------------------
Passo '2/5  compilando'

$fonte = Join-Path $PSScriptRoot 'Fonte'
$arquivos = @(
    'Assinaturas.cs', 'Metadados.cs', 'Dispositivos.cs', 'Motor.cs',
    'Ntfs.cs', 'Teste.cs', 'JanelaPrincipal.cs', 'Programa.cs'
) | ForEach-Object {
    $p = Join-Path $fonte $_
    if (Test-Path $p) { $p }
}

if ($arquivos.Count -lt 6) {
    Erro "faltam fontes em $fonte"
    exit 1
}
Nota "$($arquivos.Count) arquivo(s) de codigo"

# O BOM e obrigatorio: sem ele o csc le o arquivo como ANSI e todo acento
# do programa sai embaralhado na tela do cliente.
foreach ($a in $arquivos) {
    $b = [IO.File]::ReadAllBytes($a)
    if (-not ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF)) {
        [IO.File]::WriteAllText($a, [Text.Encoding]::UTF8.GetString($b), (New-Object Text.UTF8Encoding $true))
        Nota "corrigida a codificacao de $(Split-Path $a -Leaf)"
    }
}

$temp = Join-Path $env:TEMP ('raiox-build-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $temp -Force | Out-Null
$exeTemp = Join-Path $temp 'RaioXRecuperacao.exe'

# Manifesto: faz o Windows pedir administrador sozinho ao abrir o programa.
$manifesto = Join-Path $temp 'app.manifest'
@'
<?xml version="1.0" encoding="utf-8"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <assemblyIdentity version="1.0.0.0" name="RaioX.Recuperacao" />
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v2">
    <security>
      <requestedPrivileges xmlns="urn:schemas-microsoft-com:asm.v3">
        <requestedExecutionLevel level="requireAdministrator" uiAccess="false" />
      </requestedPrivileges>
    </security>
  </trustInfo>
  <application xmlns="urn:schemas-microsoft-com:asm.v3">
    <windowsSettings>
      <dpiAware xmlns="http://schemas.microsoft.com/SMI/2005/WindowsSettings">true</dpiAware>
    </windowsSettings>
  </application>
</assembly>
'@ | Out-File -FilePath $manifesto -Encoding utf8 -Force

$refs = @(
    '/r:System.dll', '/r:System.Core.dll', '/r:System.Drawing.dll',
    '/r:System.Windows.Forms.dll', '/r:System.Management.dll',
    '/r:System.IO.Compression.dll', '/r:System.IO.Compression.FileSystem.dll'
)

$saida = & $csc /nologo /target:winexe "/platform:$plataforma" /optimize+ /warn:3 `
    "/win32manifest:$manifesto" "/out:$exeTemp" $refs $arquivos 2>&1

if ($LASTEXITCODE -ne 0) {
    Erro 'a compilacao falhou:'
    $saida | Select-Object -First 25 | ForEach-Object { Write-Host "        $_" -ForegroundColor DarkYellow }
    Remove-Item $temp -Recurse -Force -ErrorAction SilentlyContinue
    exit 1
}

$avisos = @($saida | Where-Object { $_ -match 'warning' })
if ($avisos.Count -gt 0) {
    Nota "$($avisos.Count) aviso(s) do compilador (nao impedem o funcionamento)"
}
Ok "compilado: $([math]::Round((Get-Item $exeTemp).Length / 1KB)) KB"

# ---------------------------------------------------------------------------
Passo '3/5  autoteste do motor'

if ($SemTeste) {
    Nota 'pulado por -SemTeste (nao recomendado)'
} else {
    # Roda o autoteste pelo .exe de console, porque o .exe final e de janela
    # e nao escreve no terminal.
    $exeTeste = Join-Path $temp 'teste.exe'
    $fontesTeste = @($arquivos | Where-Object { $_ -notmatch 'JanelaPrincipal|Programa\.cs' })
    $fontesTeste += (Join-Path $fonte 'EntradaTeste.cs')

    & $csc /nologo /target:exe "/platform:$plataforma" /optimize+ "/out:$exeTeste" `
        '/r:System.dll' '/r:System.Core.dll' '/r:System.Management.dll' `
        '/r:System.IO.Compression.dll' '/r:System.IO.Compression.FileSystem.dll' `
        $fontesTeste 2>&1 | Out-Null

    if ($LASTEXITCODE -ne 0) {
        Erro 'nao consegui compilar o autoteste'
        Remove-Item $temp -Recurse -Force -ErrorAction SilentlyContinue
        exit 1
    }

    $resultado = & $exeTeste 2>&1
    $resultado | ForEach-Object { Write-Host "        $_" }

    if ($LASTEXITCODE -ne 0) {
        Erro 'ALGUM TESTE FALHOU - instalacao abortada.'
        Nota 'Programa de recuperacao com defeito destroi dados. Melhor nao instalar.'
        Remove-Item $temp -Recurse -Force -ErrorAction SilentlyContinue
        exit 1
    }
    Ok 'todos os testes passaram'
}

# ---------------------------------------------------------------------------
Passo "4/5  instalando em $Pasta"

if (-not (Test-Path $Pasta)) { New-Item -ItemType Directory -Path $Pasta -Force | Out-Null }

$exeFinal = Join-Path $Pasta 'RaioXRecuperacao.exe'

# Se o programa estiver aberto, o arquivo fica travado.
try {
    Copy-Item $exeTemp $exeFinal -Force
} catch {
    Erro 'nao consegui gravar o programa - ele esta aberto?'
    Nota 'Feche o Raio-X Recuperacao e rode a instalacao de novo.'
    Remove-Item $temp -Recurse -Force -ErrorAction SilentlyContinue
    exit 1
}

Copy-Item (Join-Path $PSScriptRoot 'LEIA-ME.md') $Pasta -Force -ErrorAction SilentlyContinue
Ok "programa instalado: $exeFinal"

Remove-Item $temp -Recurse -Force -ErrorAction SilentlyContinue

# ---------------------------------------------------------------------------
Passo '5/5  atalhos'

if ($SemAtalhos) {
    Nota 'pulado por -SemAtalhos'
} else {
    $shell = New-Object -ComObject WScript.Shell

    $menu = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'
    $destinos = @(
        (Join-Path $menu 'Raio-X Recuperacao de Dados.lnk'),
        (Join-Path ([Environment]::GetFolderPath('Desktop')) 'Raio-X Recuperacao de Dados.lnk')
    )

    foreach ($d in $destinos) {
        try {
            $lnk = $shell.CreateShortcut($d)
            $lnk.TargetPath = $exeFinal
            $lnk.WorkingDirectory = $Pasta
            $lnk.Description = 'Recuperacao de arquivos apagados - le o disco somente para leitura'
            $lnk.IconLocation = "$exeFinal,0"
            $lnk.Save()
            Ok "atalho: $d"
        } catch {
            Nota "nao consegui criar o atalho em $d"
        }
    }
    [Runtime.InteropServices.Marshal]::ReleaseComObject($shell) | Out-Null
}

# ---------------------------------------------------------------------------
Write-Host ''
Write-Host '  ===========================================================' -ForegroundColor Green
Write-Host '   INSTALADO' -ForegroundColor Green
Write-Host '  ===========================================================' -ForegroundColor Green
Write-Host ''
Write-Host '   Abra pelo atalho "Raio-X Recuperacao de Dados".' -ForegroundColor White
Write-Host '   O Windows vai pedir permissao de administrador - precisa,' -ForegroundColor Gray
Write-Host '   porque sem ela nao da para ler o disco direto.' -ForegroundColor Gray
Write-Host ''
Write-Host '   COMO TRABALHAR:' -ForegroundColor White
Write-Host '     1. ligue o disco do cliente por case USB ou cabo SATA' -ForegroundColor Gray
Write-Host '     2. aba 1: escolha o disco e LEIA a avaliacao de chance' -ForegroundColor Gray
Write-Host '     3. aba 2: marque o que o cliente quer (fotos, documentos...)' -ForegroundColor Gray
Write-Host '     4. aba 3: escolha o destino EM OUTRO DISCO e inicie' -ForegroundColor Gray
Write-Host ''
exit 0
