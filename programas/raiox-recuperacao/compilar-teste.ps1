# Compila so o nucleo (sem janela) para pegar erro de C# rapido.
$ErrorActionPreference = 'Stop'
$csc = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$fonte = Join-Path $PSScriptRoot 'Fonte'
$saida = Join-Path $PSScriptRoot 'teste-nucleo.exe'

$arquivos = @(
    (Join-Path $fonte 'Assinaturas.cs'),
    (Join-Path $fonte 'Metadados.cs'),
    (Join-Path $fonte 'Dispositivos.cs'),
    (Join-Path $fonte 'Motor.cs'),
    (Join-Path $fonte 'Teste.cs'),
    (Join-Path $fonte 'EntradaTeste.cs')
)

$refs = @(
    '/r:System.dll', '/r:System.Core.dll', '/r:System.Management.dll',
    '/r:System.IO.Compression.dll', '/r:System.IO.Compression.FileSystem.dll'
)

& $csc /nologo /target:exe /platform:x64 /optimize+ /warn:3 `
    "/out:$saida" $refs $arquivos 2>&1 | ForEach-Object { $_ }

if ($LASTEXITCODE -eq 0) { Write-Host "COMPILOU: $saida" -ForegroundColor Green }
else { Write-Host "FALHOU (codigo $LASTEXITCODE)" -ForegroundColor Red }
exit $LASTEXITCODE
