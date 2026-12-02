<#
    RaioX.Backup
    Descoberta de rotinas de backup e prova de restauracao.
    Nenhuma funcao aqui altera o backup do cliente: apenas leitura.

    A unica escrita acontece em Test-RestauracaoAmostra, dentro de uma pasta
    temporaria criada e apagada pela propria funcao. O backup nunca e tocado.

    Premissa do produto: "o job rodou" nao e backup. Backup e o que volta.
#>

# Sem Set-StrictMode: wbadmin, CIM e o registro devolvem objetos de formato
# variavel conforme a versao do Windows, e propriedade ausente precisa
# retornar nulo em vez de lancar excecao no meio da coleta.

function Test-Administrador {
    <#
    .SYNOPSIS
        Informa se a sessao atual tem privilegio administrativo.
    .DESCRIPTION
        wbadmin e vssadmin exigem elevacao. Sem isso eles falham com uma
        mensagem de permissao que, lida sem cuidado, parece "nao existe backup".
        O produto precisa saber a diferenca entre "nao achei" e "nao pude olhar".
    #>
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($id)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-BackupWindowsServer {
    <#
    .SYNOPSIS
        Le as versoes do Windows Server Backup via wbadmin.
    .DESCRIPTION
        Devolve Disponivel, Elevado, Versoes e Bruto. Quando o comando existe
        mas nao pode ser lido por falta de privilegio, isso vem marcado em
        Limitacao, em vez de virar um falso "sem backup".
    #>
    $resultado = [pscustomobject]@{
        Disponivel = $false
        Elevado    = (Test-Administrador)
        Versoes    = @()
        UltimaData = $null
        Destino    = $null
        Bruto      = @()
        Limitacao  = $null
    }

    if (-not (Get-Command wbadmin.exe -ErrorAction SilentlyContinue)) {
        $resultado.Limitacao = 'O componente Windows Server Backup nao esta presente nesta maquina.'
        return $resultado
    }
    $resultado.Disponivel = $true

    if (-not $resultado.Elevado) {
        $resultado.Limitacao = 'wbadmin exige privilegio administrativo; o historico nao pode ser lido.'
        return $resultado
    }

    try {
        $saida = & wbadmin.exe get versions 2>&1 | Out-String
        $resultado.Bruto = @($saida -split "`r?`n" | Where-Object { $_.Trim() })

        # A saida do wbadmin e localizada. Em vez de casar o rotulo em portugues
        # ou ingles, procuramos data seguida de hora em qualquer linha: esse e o
        # formato do carimbo de versao em qualquer idioma.
        $datas = @()
        foreach ($linha in $resultado.Bruto) {
            if ($linha -match '(\d{1,2}[/-]\d{1,2}[/-]\d{2,4})[^\d]{1,4}(\d{1,2}:\d{2})') {
                $texto = $Matches[1] + ' ' + $Matches[2]
                $d = New-Object DateTime
                if ([datetime]::TryParse($texto, [ref]$d)) { $datas += $d }
            }
        }
        $resultado.Versoes = @($datas | Sort-Object -Unique)
        if ($resultado.Versoes.Count -gt 0) {
            $resultado.UltimaData = ($resultado.Versoes | Sort-Object)[-1]
        }

        $linhaDestino = $resultado.Bruto | Where-Object { $_ -match '^\s*(Local|Location|Destino)\s*:' } | Select-Object -First 1
        if ($linhaDestino) { $resultado.Destino = ($linhaDestino -split ':', 2)[1].Trim() }
    } catch {
        $resultado.Limitacao = 'Falha ao consultar o wbadmin: ' + $_.Exception.Message
    }

    return $resultado
}

function Get-BackupTarefaAgendada {
    <#
    .SYNOPSIS
        Encontra tarefas agendadas que de fato executam backup.
    .DESCRIPTION
        Filtrar por nome nao funciona: o Windows tem dezenas de tarefas com
        "Sync" e "Backup" no nome (SynchronizeTime, RegIdleBackup) que nao
        copiam dado nenhum. A decisao aqui vem da ACAO executada - programa e
        argumentos - e as tarefas do proprio Windows ficam fora.
    #>
    $padraoAcao = 'robocopy|xcopy|wbadmin|rsync|7z|winrar|rar\.exe|duplicati|restic|borg|veeam|acronis|iperius|cobian|backup'
    $encontradas = @()

    try {
        $tarefas = Get-ScheduledTask -ErrorAction Stop | Where-Object { $_.TaskPath -notlike '\Microsoft\*' }
    } catch {
        return @()
    }

    foreach ($t in $tarefas) {
        $comandos = @()
        foreach ($a in $t.Actions) {
            $exec = [string]$a.Execute
            $argumentos = [string]$a.Arguments
            $junto = ($exec + ' ' + $argumentos).Trim()
            if ($junto) { $comandos += $junto }
        }
        $textoAcao = ($comandos -join ' ')
        if (-not $textoAcao) { continue }
        if ($textoAcao -notmatch $padraoAcao) { continue }

        $info = $null
        try { $info = Get-ScheduledTaskInfo -TaskName $t.TaskName -TaskPath $t.TaskPath -ErrorAction Stop } catch {}

        $encontradas += [pscustomobject]@{
            Nome            = $t.TaskName
            Caminho         = $t.TaskPath
            Estado          = [string]$t.State
            Comando         = $textoAcao
            UltimaExecucao  = if ($info) { $info.LastRunTime } else { $null }
            UltimoResultado = if ($info) { $info.LastTaskResult } else { $null }
            ProximaExecucao = if ($info) { $info.NextRunTime } else { $null }
        }
    }

    return @($encontradas)
}

function Get-BackupSoftwareInstalado {
    <#
    .SYNOPSIS
        Lista softwares de backup conhecidos instalados, e se estao rodando.
    .DESCRIPTION
        Servico parado e evidencia mais importante que software instalado:
        backup instalado e nao rodando e o caso classico do cliente que acha
        que esta protegido.
    #>
    $conhecidos = 'veeam|acronis|cobian|bacula|urbackup|macrium|aomei|iperius|duplicati|restic|syncback|goodsync|nakivo|altaro|ahsay|carbonite|backblaze|arcserve'
    $chaves = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )

    $achados = @()
    foreach ($c in $chaves) {
        try {
            $achados += Get-ItemProperty $c -ErrorAction SilentlyContinue |
                Where-Object { $_.DisplayName -and $_.DisplayName -match $conhecidos } |
                Select-Object @{n='Nome';e={$_.DisplayName}}, @{n='Versao';e={$_.DisplayVersion}}
        } catch {}
    }

    $servicos = @()
    try {
        $servicos = @(Get-Service -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match $conhecidos -or $_.DisplayName -match $conhecidos } |
            Select-Object Name, DisplayName, Status)
    } catch {}

    return [pscustomobject]@{
        Instalados = @($achados | Sort-Object Nome -Unique)
        Servicos   = $servicos
    }
}

function Get-CopiaSombra {
    <#
    .SYNOPSIS
        Le as copias de sombra (VSS) existentes.
    .DESCRIPTION
        Copia de sombra nao e backup - mora no mesmo disco e morre junto com
        ele - mas resolve o caso mais comum de perda: o arquivo salvo por cima.
        O produto reporta como camada complementar, nunca como backup.
    #>
    $resultado = [pscustomobject]@{
        Elevado   = (Test-Administrador)
        Copias    = @()
        Limitacao = $null
    }

    if (-not $resultado.Elevado) {
        $resultado.Limitacao = 'A leitura de copias de sombra exige privilegio administrativo.'
        return $resultado
    }

    try {
        $copias = Get-CimInstance Win32_ShadowCopy -ErrorAction Stop
        $resultado.Copias = @($copias | ForEach-Object {
            [pscustomobject]@{
                Volume = $_.VolumeName
                Criada = $_.InstallDate
                Id     = $_.ID
            }
        })
    } catch {
        $resultado.Limitacao = 'Nao foi possivel ler as copias de sombra: ' + $_.Exception.Message
    }

    return $resultado
}

function Get-PastaSincronizadaNuvem {
    <#
    .SYNOPSIS
        Localiza as pastas de sincronizacao de nuvem instaladas na maquina.
    .DESCRIPTION
        Existe para corrigir um erro grave de diagnostico: sem isto, uma copia
        gravada dentro do OneDrive era classificada como "dentro da mesma
        maquina", e o relatorio dizia ao cliente que ele nao tinha copia fora do
        predio quando tinha. Na PME brasileira o backup fora do local quase
        sempre e exatamente isso - uma pasta que o OneDrive, o Google Drive ou
        o Dropbox sobe sozinho.

        A deteccao vem das variaveis de ambiente e do registro, e nao de um
        caminho fixo: o usuario pode ter movido a pasta, e contas comerciais
        usam nome de pasta com o nome da empresa.
    #>
    $pastas = @()

    foreach ($var in @('OneDrive', 'OneDriveConsumer', 'OneDriveCommercial')) {
        $v = [Environment]::GetEnvironmentVariable($var)
        if ($v -and (Test-Path -LiteralPath $v)) {
            $pastas += [pscustomobject]@{ Servico = 'OneDrive'; Caminho = $v }
        }
    }

    try {
        $contas = Get-ChildItem 'HKCU:\SOFTWARE\Microsoft\OneDrive\Accounts' -ErrorAction SilentlyContinue
        foreach ($c in $contas) {
            $p = (Get-ItemProperty $c.PSPath -Name UserFolder -ErrorAction SilentlyContinue).UserFolder
            if ($p -and (Test-Path -LiteralPath $p)) {
                $pastas += [pscustomobject]@{ Servico = 'OneDrive'; Caminho = $p }
            }
        }
    } catch {}

    # Google Drive para Desktop monta unidade virtual; a letra fica no registro.
    try {
        $gd = Get-ItemProperty 'HKCU:\SOFTWARE\Google\DriveFS' -ErrorAction SilentlyContinue
        if ($gd -and $gd.DefaultMountPoint -and (Test-Path -LiteralPath $gd.DefaultMountPoint)) {
            $pastas += [pscustomobject]@{ Servico = 'Google Drive'; Caminho = $gd.DefaultMountPoint }
        }
    } catch {}
    foreach ($p in @("$env:USERPROFILE\Google Drive", "$env:USERPROFILE\Meu Drive")) {
        if (Test-Path -LiteralPath $p) { $pastas += [pscustomobject]@{ Servico = 'Google Drive'; Caminho = $p } }
    }

    # O Dropbox grava o caminho real em info.json, porque a pasta pode ser movida.
    foreach ($base in @($env:LOCALAPPDATA, $env:APPDATA)) {
        $info = Join-Path $base 'Dropbox\info.json'
        if (Test-Path -LiteralPath $info) {
            try {
                $j = Get-Content $info -Raw | ConvertFrom-Json
                foreach ($conta in $j.PSObject.Properties) {
                    $p = $conta.Value.path
                    if ($p -and (Test-Path -LiteralPath $p)) {
                        $pastas += [pscustomobject]@{ Servico = 'Dropbox'; Caminho = $p }
                    }
                }
            } catch {}
        }
    }

    $vistos = New-Object 'System.Collections.Generic.HashSet[string]'
    $unicas = @()
    foreach ($p in $pastas) {
        if ($vistos.Add($p.Caminho.TrimEnd('\').ToLowerInvariant())) { $unicas += $p }
    }
    return $unicas
}

function Test-CaminhoEmNuvem {
    <#
    .SYNOPSIS
        Diz se um caminho esta dentro de uma pasta sincronizada com a nuvem.
    #>
    param([Parameter(Mandatory = $true)][string]$Caminho)

    $r = [pscustomobject]@{ EmNuvem = $false; Servico = $null; Pasta = $null }
    $alvo = $Caminho.TrimEnd('\').ToLowerInvariant()

    foreach ($p in (Get-PastaSincronizadaNuvem)) {
        $base = $p.Caminho.TrimEnd('\').ToLowerInvariant()
        if ($alvo -eq $base -or $alvo.StartsWith($base + '\')) {
            $r.EmNuvem = $true
            $r.Servico = $p.Servico
            $r.Pasta = $p.Caminho
            return $r
        }
    }
    return $r
}

function Get-DiscoFisicoDoCaminho {
    <#
    .SYNOPSIS
        Descobre em qual disco fisico, ou host de rede, um caminho vive.
    .DESCRIPTION
        E a pergunta que decide a regra 3-2-1: backup gravado em outra particao
        do MESMO disco nao protege contra o disco falhar, que e justamente o
        cenario que o cliente teme. Duas letras de unidade enganam; o numero do
        disco fisico, nao.
    #>
    param([Parameter(Mandatory = $true)][string]$Caminho)

    $r = [pscustomobject]@{
        Caminho     = $Caminho
        Tipo        = 'desconhecido'
        Letra       = $null
        DiscoFisico = $null
        Servidor    = $null
        Servico     = $null
    }

    if ($Caminho -match '^\\\\([^\\]+)\\') {
        $r.Tipo = 'rede'
        $r.Servidor = $Matches[1]
        return $r
    }

    # Nuvem e checada antes do disco: a pasta do OneDrive mora num disco local,
    # e olhar so o hardware classificaria como copia interna uma copia que na
    # verdade esta fora do predio.
    $nuvem = Test-CaminhoEmNuvem -Caminho $Caminho
    if ($nuvem.EmNuvem) {
        $r.Tipo = 'nuvem'
        $r.Servico = $nuvem.Servico
    }

    if ($Caminho -notmatch '^([A-Za-z]):') { return $r }
    $letra = $Matches[1].ToUpper()
    $r.Letra = $letra

    try {
        $vol = Get-CimInstance Win32_LogicalDisk -Filter ("DeviceID='" + $letra + ":'") -ErrorAction Stop
        # O tipo 'nuvem' ja foi decidido acima e nao pode ser sobrescrito: a
        # pasta sincronizada mora num disco local, e o DriveType classificaria
        # como 'local' uma copia que na verdade esta fora do predio.
        if ($r.Tipo -ne 'nuvem') {
            switch ([int]$vol.DriveType) {
                2 { $r.Tipo = 'removivel' }
                3 { $r.Tipo = 'local' }
                4 { $r.Tipo = 'rede' }
                5 { $r.Tipo = 'removivel' }
                default { $r.Tipo = 'desconhecido' }
            }
        }
    } catch {}

    try {
        $part = Get-Partition -DriveLetter $letra -ErrorAction Stop
        $r.DiscoFisico = $part.DiskNumber
    } catch {}

    return $r
}

function Get-DestinoProvavel {
    <#
    .SYNOPSIS
        Procura pastas que aparentam ser destino de backup.
    .DESCRIPTION
        Cobre o caso mais comum da PME: nao ha software de backup, ha uma pasta
        chamada "Backup" em outro disco onde um script joga arquivos. A busca e
        rasa de proposito - varrer servidor de arquivo inteiro demora demais e
        o retorno nao compensa numa visita de diagnostico.
    #>
    param([int]$ProfundidadeMaxima = 2)

    $nomesDestino = '^(backup|backups|bkp|copia|copias)$'
    $extensoes = @('.bkf', '.vbk', '.vib', '.vhd', '.vhdx', '.tib', '.zip', '.7z', '.rar', '.bak', '.gbk', '.dmp')
    $achados = @()

    $unidades = @()
    try {
        $unidades = @(Get-CimInstance Win32_LogicalDisk -ErrorAction Stop |
            Where-Object { $_.DriveType -eq 2 -or $_.DriveType -eq 3 -or $_.DriveType -eq 4 })
    } catch { return @() }

    # As pastas de nuvem entram por caminho proprio: ficam fundas dentro do
    # perfil do usuario e a busca rasa por unidade nunca as alcancaria - foi
    # assim que uma copia real em OneDrive passou despercebida.
    $raizes = @($unidades | ForEach-Object { $_.DeviceID + '' })
    foreach ($pn in (Get-PastaSincronizadaNuvem)) { $raizes += $pn.Caminho }

    foreach ($raiz in $raizes) {
        $pastas = @()
        try {
            $pastas = @(Get-ChildItem $raiz -Directory -Force -Depth ($ProfundidadeMaxima - 1) -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -match $nomesDestino })
        } catch { continue }

        foreach ($p in $pastas) {
            $todos = @()
            try { $todos = @(Get-ChildItem $p.FullName -File -Force -Recurse -ErrorAction SilentlyContinue) } catch {}
            if ($todos.Count -eq 0) { continue }

            $containers = @($todos | Where-Object { $extensoes -contains $_.Extension.ToLower() })
            $maisNovo = ($todos | Sort-Object LastWriteTime -Descending)[0]
            $tamanho = ($todos | Measure-Object Length -Sum).Sum

            $achados += [pscustomobject]@{
                Caminho        = $p.FullName
                Arquivos       = $todos.Count
                Containers     = $containers.Count
                TamanhoBytes   = $tamanho
                MaisRecente    = $maisNovo.LastWriteTime
                ArquivoRecente = $maisNovo.FullName
                Midia          = (Get-DiscoFisicoDoCaminho -Caminho $p.FullName)
            }
        }
    }

    # A mesma pasta pode ser alcancada duas vezes - pela unidade e pela raiz de
    # nuvem - e apareceria repetida no relatorio do cliente.
    $vistos = New-Object 'System.Collections.Generic.HashSet[string]'
    $unicos = @()
    foreach ($a in ($achados | Sort-Object MaisRecente -Descending)) {
        if ($vistos.Add($a.Caminho.TrimEnd('').ToLowerInvariant())) { $unicos += $a }
    }
    return @($unicos)
}


function Get-TipoContainer {
    <#
    .SYNOPSIS
        Classifica um destino de backup pelo que da para provar sobre ele.
    .DESCRIPTION
        A honestidade do produto depende desta funcao. Um .zip ou uma pasta
        podem ser abertos e conferidos sem ferramenta de terceiro. Um .vbk da
        Veeam ou um .tib da Acronis, nao: sem o software do fabricante nao ha
        como extrair, e afirmar que "esta ok" seria inventar diagnostico. Nesses
        casos o produto declara a limitacao no relatorio.
    #>
    param([Parameter(Mandatory = $true)][string]$Caminho)

    if (Test-Path -LiteralPath $Caminho -PathType Container) {
        return [pscustomobject]@{ Tipo = 'pasta'; Verificavel = $true; Motivo = $null }
    }

    $ext = [IO.Path]::GetExtension($Caminho).ToLower()
    switch ($ext) {
        '.zip' { return [pscustomobject]@{ Tipo = 'zip'; Verificavel = $true; Motivo = $null } }
        '.vhd'  { return [pscustomobject]@{ Tipo = 'vhd'; Verificavel = $false; Motivo = 'Disco virtual: montar o VHD altera o estado do sistema e exige elevacao, entao o produto nao faz isso sozinho.' } }
        '.vhdx' { return [pscustomobject]@{ Tipo = 'vhd'; Verificavel = $false; Motivo = 'Disco virtual: montar o VHDX altera o estado do sistema e exige elevacao, entao o produto nao faz isso sozinho.' } }
        default {
            $proprietarios = @{
                '.vbk' = 'Veeam'; '.vib' = 'Veeam'; '.tib' = 'Acronis'
                '.bkf' = 'NTBackup'; '.7z' = '7-Zip'; '.rar' = 'WinRAR'
                '.bak' = 'banco de dados'; '.gbk' = 'Firebird'; '.dmp' = 'Oracle'
            }
            if ($proprietarios.ContainsKey($ext)) {
                return [pscustomobject]@{
                    Tipo = $ext.TrimStart('.')
                    Verificavel = $false
                    Motivo = 'Formato de ' + $proprietarios[$ext] + ': so o proprio software consegue extrair e conferir o conteudo.'
                }
            }
            return [pscustomobject]@{ Tipo = 'desconhecido'; Verificavel = $false; Motivo = 'Formato nao reconhecido pelo produto.' }
        }
    }
}

function Test-RestauracaoAmostra {
    <#
    .SYNOPSIS
        Prova que da para restaurar: extrai uma amostra e confere o conteudo.
    .DESCRIPTION
        O diferencial do produto. Um job que termina em "sucesso" prova apenas
        que o programa nao travou; nao prova que o dado sai de volta. Aqui a
        amostra e realmente extraida para uma pasta temporaria, o tamanho e o
        hash sao conferidos, e quando o arquivo de origem ainda existe o hash e
        comparado com ele - a unica prova de que o backup guarda o que diz.

        Somente leitura sobre o backup. A pasta temporaria e criada e apagada
        pela propria funcao.
    .PARAMETER Caminho
        Arquivo .zip ou pasta de destino do backup.
    .PARAMETER Amostras
        Quantos arquivos sortear. Padrao 5.
    .PARAMETER OrigemComparacao
        Pasta original correspondente, quando conhecida. Habilita a comparacao
        de hash entre o que foi guardado e o que existe hoje.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Caminho,
        [int]$Amostras = 5,
        [string]$OrigemComparacao,
        [int]$TamanhoMaximoMb = 200
    )

    $r = [pscustomobject]@{
        Caminho        = $Caminho
        Tipo           = $null
        Executado      = $false
        Sucesso        = $false
        Testados       = 0
        Integros       = 0
        Divergentes    = 0
        Falhas         = 0
        Comparados     = 0
        Iguais         = 0
        Detalhes       = @()
        Limitacao      = $null
        PastaTemporaria= $null
    }

    if (-not (Test-Path -LiteralPath $Caminho)) {
        $r.Limitacao = 'O caminho informado nao existe ou nao esta acessivel.'
        return $r
    }

    $classe = Get-TipoContainer -Caminho $Caminho
    $r.Tipo = $classe.Tipo
    if (-not $classe.Verificavel) {
        $r.Limitacao = $classe.Motivo
        return $r
    }

    $temp = Join-Path ([IO.Path]::GetTempPath()) ('raiox-restauracao-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
    $r.PastaTemporaria = $temp

    try {
        New-Item -ItemType Directory -Path $temp -Force -ErrorAction Stop | Out-Null
        $r.Executado = $true

        if ($classe.Tipo -eq 'zip') {
            Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
            $zip = [IO.Compression.ZipFile]::OpenRead($Caminho)
            try {
                $entradas = @($zip.Entries | Where-Object {
                    $_.Length -gt 0 -and $_.Length -lt ($TamanhoMaximoMb * 1MB)
                })
                if ($entradas.Count -eq 0) {
                    $r.Limitacao = 'O pacote nao contem arquivo algum que pudesse ser restaurado como amostra.'
                    return $r
                }

                # Amostra determinada pelo tamanho, nao aleatoria: o maior, o
                # menor e os do meio. Sorteio faria o mesmo backup passar hoje e
                # falhar amanha, e relatorio de cliente precisa ser reproduzivel.
                $ordenadas = @($entradas | Sort-Object Length)
                $indices = @(0)
                if ($ordenadas.Count -gt 1) { $indices += ($ordenadas.Count - 1) }
                $passo = [Math]::Max(1, [int]($ordenadas.Count / [Math]::Max(1, $Amostras - 1)))
                for ($i = $passo; $i -lt ($ordenadas.Count - 1) -and $indices.Count -lt $Amostras; $i += $passo) {
                    $indices += $i
                }
                $escolhidas = @($indices | Sort-Object -Unique | ForEach-Object { $ordenadas[$_] })

                foreach ($e in $escolhidas) {
                    $r.Testados++
                    $destino = Join-Path $temp ([IO.Path]::GetFileName($e.Name))
                    try {
                        [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $destino, $true)
                        $extraido = Get-Item -LiteralPath $destino -ErrorAction Stop

                        if ($extraido.Length -ne $e.Length) {
                            $r.Divergentes++
                            $r.Detalhes += 'TAMANHO DIFERENTE: ' + $e.FullName + ' - no pacote ' + $e.Length + ' bytes, restaurado ' + $extraido.Length + ' bytes.'
                            continue
                        }

                        $hash = (Get-FileHash -LiteralPath $destino -Algorithm SHA256 -ErrorAction Stop).Hash
                        $r.Integros++
                        $linha = 'OK: ' + $e.FullName + ' (' + $e.Length + ' bytes, SHA256 ' + $hash.Substring(0, 12) + '...)'

                        if ($OrigemComparacao) {
                            $original = Join-Path $OrigemComparacao $e.FullName
                            if (Test-Path -LiteralPath $original -PathType Leaf) {
                                $r.Comparados++
                                $hashOrig = (Get-FileHash -LiteralPath $original -Algorithm SHA256 -ErrorAction SilentlyContinue).Hash
                                if ($hashOrig -eq $hash) {
                                    $r.Iguais++
                                    $linha += ' - identico ao arquivo de origem.'
                                } else {
                                    $linha += ' - DIFERENTE do arquivo de origem (o original mudou depois do backup, ou o backup esta desatualizado).'
                                }
                            }
                        }
                        $r.Detalhes += $linha
                    } catch {
                        $r.Falhas++
                        $r.Detalhes += 'FALHOU AO RESTAURAR: ' + $e.FullName + ' - ' + $_.Exception.Message
                    }
                }
            } finally {
                $zip.Dispose()
            }
        }
        elseif ($classe.Tipo -eq 'pasta') {
            $arquivos = @(Get-ChildItem $Caminho -File -Recurse -Force -ErrorAction SilentlyContinue |
                Where-Object { $_.Length -gt 0 -and $_.Length -lt ($TamanhoMaximoMb * 1MB) })
            if ($arquivos.Count -eq 0) {
                $r.Limitacao = 'A pasta de destino nao contem arquivo algum que pudesse ser conferido.'
                return $r
            }

            $ordenados = @($arquivos | Sort-Object Length)
            $indices = @(0)
            if ($ordenados.Count -gt 1) { $indices += ($ordenados.Count - 1) }
            $passo = [Math]::Max(1, [int]($ordenados.Count / [Math]::Max(1, $Amostras - 1)))
            for ($i = $passo; $i -lt ($ordenados.Count - 1) -and $indices.Count -lt $Amostras; $i += $passo) {
                $indices += $i
            }
            $escolhidos = @($indices | Sort-Object -Unique | ForEach-Object { $ordenados[$_] })

            foreach ($a in $escolhidos) {
                $r.Testados++
                $destino = Join-Path $temp $a.Name
                try {
                    # Copiar para a pasta temporaria e ler de la simula a
                    # restauracao de verdade: prova que o arquivo pode ser lido
                    # inteiro, e nao apenas que aparece na listagem do diretorio.
                    Copy-Item -LiteralPath $a.FullName -Destination $destino -Force -ErrorAction Stop
                    $copia = Get-Item -LiteralPath $destino -ErrorAction Stop

                    if ($copia.Length -ne $a.Length) {
                        $r.Divergentes++
                        $r.Detalhes += 'TAMANHO DIFERENTE apos copia: ' + $a.FullName
                        continue
                    }

                    $hash = (Get-FileHash -LiteralPath $destino -Algorithm SHA256 -ErrorAction Stop).Hash
                    $r.Integros++
                    $linha = 'OK: ' + $a.Name + ' (' + $a.Length + ' bytes, SHA256 ' + $hash.Substring(0, 12) + '...)'

                    if ($OrigemComparacao) {
                        $original = Join-Path $OrigemComparacao $a.Name
                        if (Test-Path -LiteralPath $original -PathType Leaf) {
                            $r.Comparados++
                            $hashOrig = (Get-FileHash -LiteralPath $original -Algorithm SHA256 -ErrorAction SilentlyContinue).Hash
                            if ($hashOrig -eq $hash) {
                                $r.Iguais++
                                $linha += ' - identico ao arquivo de origem.'
                            } else {
                                $linha += ' - DIFERENTE do arquivo de origem.'
                            }
                        }
                    }
                    $r.Detalhes += $linha
                } catch {
                    $r.Falhas++
                    $r.Detalhes += 'FALHOU AO LER: ' + $a.FullName + ' - ' + $_.Exception.Message
                }
            }
        }

        $r.Sucesso = ($r.Testados -gt 0 -and $r.Falhas -eq 0 -and $r.Divergentes -eq 0)
    } catch {
        $r.Limitacao = 'Erro durante o teste de restauracao: ' + $_.Exception.Message
    } finally {
        if ($temp -and (Test-Path -LiteralPath $temp)) {
            Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    return $r
}

function Test-BackupExpostoARansomware {
    <#
    .SYNOPSIS
        Verifica se o destino do backup pode ser apagado por quem invadir a rede.
    .DESCRIPTION
        Backup gravavel por qualquer um na rede e a primeira coisa que
        ransomware moderno criptografa - antes de tocar nos arquivos de
        producao, justamente para impedir a recuperacao. Um backup perfeito,
        testado e recente nao vale nada se o invasor apaga junto.
    #>
    param([Parameter(Mandatory = $true)][string]$Caminho)

    $r = [pscustomobject]@{
        Caminho          = $Caminho
        EmCompartilhamento = $false
        NomeCompartilhamento = $null
        AcessoTodos      = $false
        Detalhes         = @()
    }

    try {
        $shares = @(Get-SmbShare -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Name -notlike '*$' })
        foreach ($s in $shares) {
            if ($Caminho -like ($s.Path.TrimEnd('\') + '*')) {
                $r.EmCompartilhamento = $true
                $r.NomeCompartilhamento = $s.Name
                $r.Detalhes += 'A pasta esta dentro do compartilhamento de rede "' + $s.Name + '" (' + $s.Path + ').'

                try {
                    $acessos = @(Get-SmbShareAccess -Name $s.Name -ErrorAction SilentlyContinue)
                    foreach ($a in $acessos) {
                        $conta = [string]$a.AccountName
                        $direito = [string]$a.AccessRight
                        $r.Detalhes += '   ' + $conta + ' -> ' + $direito
                        if ($conta -match 'Todos|Everyone|Usuarios Autenticados|Authenticated Users' -and $direito -match 'Full|Change|Modify') {
                            $r.AcessoTodos = $true
                        }
                    }
                } catch {}
            }
        }
    } catch {}

    return $r
}




# Implementacao propria de CRC32.
#
# Necessaria porque o ZipArchive do .NET Framework NAO confere o CRC ao ler uma
# entrada: ele so falha quando o fluxo deflate fica sintaticamente invalido. Um
# teste com 4 KB sobrescritos no meio de um pacote de 31 MB passou como integro
# justamente por isso. O CRC gravado em cada entrada do zip existe para esse
# fim, e comparar contra ele e a unica leitura confiavel.
#
# Em C# via Add-Type porque em PowerShell puro o laco byte a byte leva minutos
# num pacote de poucos gigabytes.
if (-not ([Management.Automation.PSTypeName]'RaioX.Crc32').Type) {
    Add-Type -TypeDefinition @'
namespace RaioX {
    public static class Crc32 {
        static readonly uint[] Tabela = Criar();
        static uint[] Criar() {
            uint[] t = new uint[256];
            for (uint i = 0; i < 256; i++) {
                uint c = i;
                for (int k = 0; k < 8; k++)
                    c = ((c & 1) != 0) ? (0xEDB88320u ^ (c >> 1)) : (c >> 1);
                t[i] = c;
            }
            return t;
        }
        public static uint DoFluxo(System.IO.Stream fluxo) {
            uint crc = 0xFFFFFFFFu;
            byte[] buffer = new byte[81920];
            int lidos;
            while ((lidos = fluxo.Read(buffer, 0, buffer.Length)) > 0) {
                for (int i = 0; i < lidos; i++)
                    crc = Tabela[(crc ^ buffer[i]) & 0xFF] ^ (crc >> 8);
            }
            return crc ^ 0xFFFFFFFFu;
        }
    }
}
'@ -ErrorAction SilentlyContinue
}

function Get-CampoCrcDaEntrada {
    <#
    .SYNOPSIS
        Devolve o FieldInfo do CRC gravado na entrada do zip, ou nulo.
    .DESCRIPTION
        ZipArchiveEntry.Crc32 e interno no .NET Framework: lido direto, retorna
        nulo, e comparar contra nulo reprovaria todo pacote como corrompido -
        exatamente o falso positivo que este produto nao pode cometer. O valor
        vem do campo privado _crc32.

        O tipo e obtido da propria instancia, e nao de [ZipArchiveEntry]: essa
        classe mora no assembly System.IO.Compression, enquanto ZipFile mora em
        System.IO.Compression.FileSystem. Resolver pelo nome do tipo exigia
        adivinhar qual assembly carregar e falhava calado quando errava.

        Campo privado nao e contrato publico, entao a busca pode falhar: nesse
        caso quem chama declara a limitacao no relatorio em vez de dar veredito.
    #>
    param([Parameter(Mandatory = $true)]$Entrada)

    if ($script:CampoCrcResolvido) { return $script:CampoCrc }
    $script:CampoCrcResolvido = $true
    $script:CampoCrc = $null
    try {
        $tipo = $Entrada.GetType()
        foreach ($nome in @('_crc32', 'crc32', '_crc')) {
            $f = $tipo.GetField($nome, [Reflection.BindingFlags]'NonPublic,Instance')
            if ($f) { $script:CampoCrc = $f; break }
        }
    } catch {}
    return $script:CampoCrc
}

function Test-IntegridadeContainer {
    <#
    .SYNOPSIS
        Le todas as entradas do pacote e confere o CRC gravado em cada uma.
    .DESCRIPTION
        Complemento obrigatorio de Test-RestauracaoAmostra, e a licao de um
        teste que quase passou batido: uma amostra de cinco arquivos nao viu
        4 KB corrompidos no meio de um pacote de 31 MB, porque os arquivos
        escolhidos nao estavam na regiao danificada. Amostra prova que o dado
        volta integro e igual a origem; so a leitura completa, com conferencia
        de CRC, prova que nenhuma parte do pacote esta podre.

        Le em fluxo, sem gravar nada em disco.
    .PARAMETER LimiteGb
        Acima deste tamanho a verificacao completa e declarada como limitacao
        em vez de travar a visita de diagnostico. Padrao 5 GB.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Caminho,
        [double]$LimiteGb = 5
    )

    $r = [pscustomobject]@{
        Caminho     = $Caminho
        Executado   = $false
        Sucesso     = $false
        Entradas    = 0
        Lidas       = 0
        Corrompidas = 0
        BytesLidos  = 0
        Segundos    = 0
        CrcConferido= $false
        Detalhes    = @()
        Limitacao   = $null
    }

    $classe = Get-TipoContainer -Caminho $Caminho
    if ($classe.Tipo -ne 'zip') {
        $r.Limitacao = 'A verificacao completa so cobre pacotes .zip. ' + [string]$classe.Motivo
        return $r
    }

    try {
        $tamanho = (Get-Item -LiteralPath $Caminho -ErrorAction Stop).Length
        if ($tamanho -gt ($LimiteGb * 1GB)) {
            $r.Limitacao = 'Pacote de ' + [math]::Round($tamanho / 1GB, 1) + ' GB excede o limite de ' + $LimiteGb + ' GB para leitura completa. Verificada apenas a amostra.'
            return $r
        }
    } catch {
        $r.Limitacao = 'Nao foi possivel medir o pacote: ' + $_.Exception.Message
        return $r
    }

    $script:CampoCrcResolvido = $false
    $campoCrc = $null

    $relogio = [Diagnostics.Stopwatch]::StartNew()
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
        $zip = [IO.Compression.ZipFile]::OpenRead($Caminho)
        try {
            $r.Executado = $true
            $r.Entradas = $zip.Entries.Count

            foreach ($e in $zip.Entries) {
                if (-not $script:CampoCrcResolvido) {
                    $campoCrc = Get-CampoCrcDaEntrada -Entrada $e
                    $r.CrcConferido = ($null -ne $campoCrc)
                }
                if ($e.Length -eq 0) { $r.Lidas++; continue }
                try {
                    $fluxo = $e.Open()
                    try {
                        $calculado = [RaioX.Crc32]::DoFluxo($fluxo)
                    } finally {
                        $fluxo.Dispose()
                    }
                    $r.BytesLidos += $e.Length

                    if ($campoCrc) {
                        $declarado = [uint32]$campoCrc.GetValue($e)
                        if ($calculado -ne $declarado) {
                            $r.Corrompidas++
                            if ($r.Detalhes.Count -lt 20) {
                                $r.Detalhes += 'CORROMPIDO: ' + $e.FullName + ' - CRC gravado ' + $declarado + ', conteudo lido ' + $calculado + '.'
                            }
                            continue
                        }
                    }
                    $r.Lidas++
                } catch {
                    $r.Corrompidas++
                    if ($r.Detalhes.Count -lt 20) {
                        $r.Detalhes += 'ILEGIVEL: ' + $e.FullName + ' - ' + $_.Exception.Message
                    }
                }
            }
        } finally {
            $zip.Dispose()
        }
        $r.Sucesso = ($r.Executado -and $r.Corrompidas -eq 0 -and $r.Entradas -gt 0)
    } catch {
        $r.Limitacao = 'O pacote nao pode ser aberto: ' + $_.Exception.Message
        $r.Sucesso = $false
    } finally {
        $relogio.Stop()
        $r.Segundos = [math]::Round($relogio.Elapsed.TotalSeconds, 1)
    }

    if ($r.Corrompidas -gt 0) {
        $r.Detalhes += 'Total de entradas com defeito: ' + $r.Corrompidas + ' de ' + $r.Entradas + '.'
    }
    if (-not $r.CrcConferido -and $r.Executado) {
        $r.Limitacao = 'Esta versao do .NET nao expos o CRC gravado no pacote. Foi verificado que todas as entradas descompactam, mas nao que o conteudo confere byte a byte.'
    }

    return $r
}

function Test-CoberturaBackup {
    <#
    .SYNOPSIS
        Confere se o backup contem o que a origem tem hoje.
    .DESCRIPTION
        A falha mais perigosa nao e o backup corrompido: e o backup que roda,
        termina em "sucesso" e simplesmente nao guarda parte dos dados. Foi o
        que aconteceu num caso real: a rotina usava Compress-Archive com
        curinga, que ignora pastas ocultas em silencio, e o repositorio inteiro
        de versoes ficava de fora. O pacote existia, abria, os arquivos dentro
        estavam integros - e faltava metade do conteudo.

        Nenhuma verificacao de integridade pega isso. So a comparacao com a
        origem pega.
    .PARAMETER Origem
        Pasta original que deveria estar protegida.
    .PARAMETER Backup
        Pacote .zip ou pasta de destino.
    .PARAMETER ToleranciaPercentual
        Diferenca aceitavel entre origem e backup, ja que arquivo novo pode ter
        surgido depois da ultima execucao. Padrao 5%.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Origem,
        [Parameter(Mandatory = $true)][string]$Backup,
        [double]$ToleranciaPercentual = 5
    )

    $r = [pscustomobject]@{
        Origem            = $Origem
        Backup            = $Backup
        Executado         = $false
        Sucesso           = $false
        ArquivosOrigem    = 0
        ArquivosBackup    = 0
        FaltandoNoBackup  = 0
        PercentualCoberto = 0
        Exemplos          = @()
        Limitacao         = $null
    }

    if (-not (Test-Path -LiteralPath $Origem)) {
        $r.Limitacao = 'A pasta de origem informada nao existe.'
        return $r
    }

    $listaOrigem = @()
    try {
        $raiz = (Get-Item -LiteralPath $Origem).FullName.TrimEnd('\')
        $listaOrigem = @(Get-ChildItem -LiteralPath $Origem -File -Recurse -Force -ErrorAction SilentlyContinue |
            ForEach-Object { $_.FullName.Substring($raiz.Length + 1) })
    } catch {
        $r.Limitacao = 'Nao foi possivel listar a origem: ' + $_.Exception.Message
        return $r
    }
    $r.ArquivosOrigem = $listaOrigem.Count
    if ($r.ArquivosOrigem -eq 0) {
        $r.Limitacao = 'A origem nao contem arquivo algum para comparar.'
        return $r
    }

    $listaBackup = @()
    $classe = Get-TipoContainer -Caminho $Backup
    if ($classe.Tipo -eq 'zip') {
        try {
            Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
            $zip = [IO.Compression.ZipFile]::OpenRead($Backup)
            try {
                $listaBackup = @($zip.Entries | Where-Object { $_.Name } | ForEach-Object { $_.FullName })
            } finally { $zip.Dispose() }
        } catch {
            $r.Limitacao = 'O pacote nao pode ser lido: ' + $_.Exception.Message
            return $r
        }
    }
    elseif ($classe.Tipo -eq 'pasta') {
        try {
            $raizB = (Get-Item -LiteralPath $Backup).FullName.TrimEnd('\')
            $listaBackup = @(Get-ChildItem -LiteralPath $Backup -File -Recurse -Force -ErrorAction SilentlyContinue |
                ForEach-Object { $_.FullName.Substring($raizB.Length + 1) })
        } catch {
            $r.Limitacao = 'Nao foi possivel listar o destino: ' + $_.Exception.Message
            return $r
        }
    }
    else {
        $r.Limitacao = 'Cobertura so pode ser conferida em pacote .zip ou pasta. ' + [string]$classe.Motivo
        return $r
    }

    $r.Executado = $true
    $r.ArquivosBackup = $listaBackup.Count

    # Compara por caminho relativo normalizado. O zip usa barra normal; o
    # Windows usa contrabarra. Sem normalizar, tudo pareceria faltando.
    $conjunto = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($b in $listaBackup) {
        [void]$conjunto.Add(($b -replace '/', '\').ToLowerInvariant())
    }

    $faltando = @()
    foreach ($o in $listaOrigem) {
        $chave = $o.ToLowerInvariant()
        if (-not $conjunto.Contains($chave)) { $faltando += $o }
    }

    $r.FaltandoNoBackup = $faltando.Count
    $r.PercentualCoberto = [math]::Round(100.0 * ($r.ArquivosOrigem - $faltando.Count) / $r.ArquivosOrigem, 1)
    $r.Exemplos = @($faltando | Select-Object -First 15)
    $r.Sucesso = ($r.PercentualCoberto -ge (100 - $ToleranciaPercentual))

    return $r
}

Export-ModuleMember -Function Test-Administrador, Get-BackupWindowsServer,
    Get-BackupTarefaAgendada, Get-BackupSoftwareInstalado, Get-CopiaSombra,
    Get-DiscoFisicoDoCaminho, Get-DestinoProvavel, Get-TipoContainer,
    Get-PastaSincronizadaNuvem, Test-CaminhoEmNuvem,
    Test-RestauracaoAmostra, Test-BackupExpostoARansomware,
    Test-IntegridadeContainer, Test-CoberturaBackup
