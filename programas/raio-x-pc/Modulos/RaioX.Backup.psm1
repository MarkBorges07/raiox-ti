#Requires -Version 5.1
<#
    RaioX.Backup.psm1 - o que tem que sair da maquina antes de formatar.

    Responde as tres perguntas que decidem o servico:
      1. Onde estao os arquivos do cliente, de verdade?
      2. Quantos GB sao - ou seja, cabe em que, e demora quanto?
      3. Tem algo que vai ser perdido se eu formatar sem olhar?
         (o caso classico: OneDrive com arquivo "so na nuvem", que some
          se o login do cliente nao voltar)

    ------------------------------------------------------------------
    SOMENTE LEITURA. Este modulo nao copia, nao move e nao apaga nada.
    Ele apenas lista e soma tamanhos. Copiar o backup e decisao sua,
    com a midia na mao - de proposito nao esta automatizado aqui.
    ------------------------------------------------------------------
#>

# Diz se a pasta pode ser lida de verdade.
# Separar "nao existe" de "sem permissao" nao e preciosismo: se o programa
# tratar perfil bloqueado como perfil vazio, o total de GB sai menor do que
# e, o orcamento de backup sai errado e a midia que voce levou nao cabe.
function Test-RxLegivel {
    param([string] $Caminho)

    try {
        [void] [IO.Directory]::GetDirectories($Caminho)
        return 'ok'
    } catch [System.UnauthorizedAccessException] {
        return 'negado'
    } catch [System.IO.DirectoryNotFoundException] {
        return 'inexistente'
    } catch {
        return 'erro'
    }
}

function Measure-RxPasta {
    param([string] $Caminho)

    if (-not $Caminho) { return $null }
    if (-not (Test-Path -LiteralPath $Caminho -ErrorAction SilentlyContinue)) { return $null }

    $soma = 0L
    $qtd  = 0
    $nuvem = 0

    Get-ChildItem -LiteralPath $Caminho -Recurse -Force -File -ErrorAction SilentlyContinue |
        ForEach-Object {
            # 0x400000 = RecallOnDataAccess: o arquivo aparece na pasta mas o
            # conteudo esta so na nuvem. Copiar a pasta nao traz o conteudo.
            if (([int] $_.Attributes -band 0x400000) -ne 0) {
                $nuvem++
            } else {
                $soma += $_.Length
            }
            $qtd++
        }

    return [pscustomobject]@{
        Caminho   = $Caminho
        GB        = [math]::Round($soma / 1GB, 2)
        Bytes     = $soma
        Arquivos  = $qtd
        SoNaNuvem = $nuvem
    }
}

function Get-RxBackup {
    [CmdletBinding()]
    param(
        # Pastas que nao sao do cliente e so poluiriam a conta.
        [string[]] $PerfisIgnorados = @('Public', 'Default', 'Default User', 'All Users', 'defaultuser0')
    )

    $perfis = @()
    $naoLidos = @()
    $totalBytes = 0L
    $totalArquivos = 0
    $totalNuvem = 0

    $pastasDoUsuario = @(
        'Desktop', 'Documents', 'Downloads', 'Pictures', 'Videos', 'Music',
        'Favorites', 'Contacts', 'OneDrive'
    )

    $raizPerfis = Join-Path $env:SystemDrive 'Users'
    if (-not (Test-Path $raizPerfis)) { $raizPerfis = 'C:\Users' }

    foreach ($dir in (Get-ChildItem $raizPerfis -Directory -Force -ErrorAction SilentlyContinue)) {

        if ($dir.Name -in $PerfisIgnorados) { continue }

        # "Default User" / "Usuario Padrao" / "Todos os Usuarios" sao atalhos
        # de sistema, nao usuarios. O nome muda com o idioma do Windows, entao
        # filtrar por nome nao resolve - o que os identifica e serem atalho.
        if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }

        # Perfil de outro usuario so e legivel como administrador. Se nao der,
        # registra e segue - mas o laudo tem que DIZER que esse perfil ficou
        # de fora, senao o tecnico confia num total que nao e o total.
        $acesso = Test-RxLegivel $dir.FullName
        if ($acesso -ne 'ok') {
            $naoLidos += [pscustomobject]@{
                Usuario = $dir.Name
                Caminho = $dir.FullName
                Motivo  = if ($acesso -eq 'negado') { 'sem permissao de leitura (rode como administrador)' } else { "nao foi possivel abrir ($acesso)" }
            }
            Write-Verbose "Perfil $($dir.Name): $acesso"
            continue
        }

        Write-Verbose "Medindo perfil $($dir.Name)..."

        $pastas = @()
        foreach ($nome in $pastasDoUsuario) {
            $alvo = Join-Path $dir.FullName $nome

            # Quando o cliente usa OneDrive, "Documentos" costuma ser um
            # atalho de sistema apontando para dentro do OneDrive. Medir os
            # dois contaria o mesmo arquivo duas vezes e inflaria o orcamento.
            $info = Get-Item -LiteralPath $alvo -Force -ErrorAction SilentlyContinue
            if ($info -and ($info.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }

            $m = Measure-RxPasta $alvo
            # Pasta com dois arquivos de sistema (desktop.ini e afins) e pasta
            # vazia. Listar "Music 0 GB 1 arquivo" no checklist so faz o
            # tecnico perder tempo conferindo nada.
            if ($m -and $m.Arquivos -gt 0 -and -not ($m.GB -eq 0 -and $m.Arquivos -le 3 -and $m.SoNaNuvem -eq 0)) {
                $pastas += [pscustomobject]@{
                    Pasta     = $nome
                    Caminho   = $m.Caminho
                    GB        = $m.GB
                    Arquivos  = $m.Arquivos
                    SoNaNuvem = $m.SoNaNuvem
                }
                $totalBytes    += $m.Bytes
                $totalArquivos += $m.Arquivos
                $totalNuvem    += $m.SoNaNuvem
            }
        }

        # E-mail: .pst/.ost sao a caixa do Outlook inteira. Perder isso e o
        # pior tipo de prejuizo, porque o cliente so descobre semanas depois.
        $ondeFicaEmail = @(
            "$($dir.FullName)\AppData\Local\Microsoft\Outlook",
            "$($dir.FullName)\Documents\Arquivos do Outlook",
            "$($dir.FullName)\Documents\Outlook Files",
            "$($dir.FullName)\Documents",
            "$($dir.FullName)\Desktop"
        )
        $emails = @(@(
            foreach ($onde in $ondeFicaEmail) {
                if (-not (Test-Path -LiteralPath $onde -ErrorAction SilentlyContinue)) { continue }
                Get-ChildItem -LiteralPath $onde -Force -File -ErrorAction SilentlyContinue |
                    Where-Object { $_.Extension -in @('.pst', '.ost') } |
                    ForEach-Object {
                        [pscustomobject]@{
                            Arquivo  = $_.FullName
                            GB       = [math]::Round($_.Length / 1GB, 2)
                            Alterado = $_.LastWriteTime
                        }
                    }
            }
        ) | Sort-Object Arquivo -Unique)

        # Perfil de navegador: favoritos e senhas salvas moram aqui.
        $navegadores = @()
        $candidatos = @(
            @{ Nome = 'Chrome';   Caminho = "$($dir.FullName)\AppData\Local\Google\Chrome\User Data\Default" },
            @{ Nome = 'Edge';     Caminho = "$($dir.FullName)\AppData\Local\Microsoft\Edge\User Data\Default" },
            @{ Nome = 'Firefox';  Caminho = "$($dir.FullName)\AppData\Roaming\Mozilla\Firefox\Profiles" },
            @{ Nome = 'WhatsApp'; Caminho = "$($dir.FullName)\AppData\Roaming\WhatsApp" },
            @{ Nome = 'Outlook';  Caminho = "$($dir.FullName)\AppData\Local\Microsoft\Outlook" }
        )
        foreach ($cand in $candidatos) {
            if (Test-Path -LiteralPath $cand.Caminho -ErrorAction SilentlyContinue) {
                $m = Measure-RxPasta $cand.Caminho
                if ($m) {
                    $navegadores += [pscustomobject]@{
                        Programa = $cand.Nome
                        Caminho  = $cand.Caminho
                        GB       = $m.GB
                        Arquivos = $m.Arquivos
                    }
                }
            }
        }

        if ($pastas.Count -gt 0 -or $emails.Count -gt 0) {
            $perfis += [pscustomobject]@{
                Usuario      = $dir.Name
                Caminho      = $dir.FullName
                UltimoAcesso = $dir.LastWriteTime
                TotalGB      = [math]::Round((($pastas | Measure-Object -Property GB -Sum).Sum), 2)
                Pastas       = $pastas
                Emails       = $emails
                Programas    = $navegadores
            }
        }
    }

    # Arquivo solto fora do perfil: muita gente joga tudo na raiz do C:
    # ou numa pasta propria no D:. Se nao olhar, formata e perde.
    $fora = @()
    $pastasDoWindows = @(
        'Windows', 'Program Files', 'Program Files (x86)', 'ProgramData',
        'Users', 'Recovery', '$Recycle.Bin', 'System Volume Information',
        'PerfLogs', 'Intel', 'AMD', 'NVIDIA', 'MSOCache', 'Config.Msi',
        '$WinREAgent', 'OneDriveTemp', 'inetpub'
    )

    foreach ($vol in (Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction SilentlyContinue)) {
        foreach ($dir in (Get-ChildItem "$($vol.DeviceID)\" -Directory -Force -ErrorAction SilentlyContinue)) {
            if ($dir.Name -in $pastasDoWindows) { continue }
            if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }

            $m = Measure-RxPasta $dir.FullName
            if ($m -and $m.Arquivos -gt 0 -and $m.GB -ge 0.05) {
                $fora += [pscustomobject]@{
                    Caminho  = $dir.FullName
                    GB       = $m.GB
                    Arquivos = $m.Arquivos
                }
                $totalBytes    += $m.Bytes
                $totalArquivos += $m.Arquivos
                $totalNuvem    += $m.SoNaNuvem
            }
        }
    }

    return [pscustomobject]@{
        TotalGB           = [math]::Round($totalBytes / 1GB, 2)
        TotalArquivos     = $totalArquivos
        ArquivosSoNaNuvem = $totalNuvem
        Perfis            = $perfis
        PerfisNaoLidos    = @($naoLidos)
        ForaDoPerfil      = @($fora | Sort-Object GB -Descending)
        # Quando algum perfil nao pode ser lido, o total e piso, nao total.
        TotalEhParcial    = ($naoLidos.Count -gt 0)
    }
}

Export-ModuleMember -Function Get-RxBackup, Measure-RxPasta, Test-RxLegivel
