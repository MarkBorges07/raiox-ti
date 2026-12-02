#Requires -Version 5.1
<#
    RaioX.Coleta.psm1 - levanta o retrato da maquina.

    ------------------------------------------------------------------
    SOMENTE LEITURA. Nenhuma funcao deste modulo escreve, instala,
    apaga ou muda configuracao na maquina do cliente. Sao apenas
    Get-*, consultas WMI/CIM, leitura de registro e leitura de log.
    ------------------------------------------------------------------

    Herdado de C:\Projetos\agente-chamados\rmm-scripts\Diagnostico-Maquina.ps1
    e ampliado com o que faltava para decidir uma formatacao:
    SMART de verdade (setores realocados), erros de disco no log de
    eventos, tempo real de boot, erros de hardware do WHEA e ativacao
    do Windows.
#>

function Convert-RxGB {
    param([double] $Bytes)
    if (-not $Bytes) { return 0 }
    return [math]::Round($Bytes / 1GB, 1)
}

function Test-RxAdmin {
    $identidade = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal  = New-Object Security.Principal.WindowsPrincipal $identidade
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# --------------------------------------------------------------------------
# SMART de verdade: decodifica os atributos crus do disco.
#
# O MSStorageDriver_FailurePredictData devolve 512 bytes com a tabela SMART.
# Depois de 2 bytes de revisao vem 30 atributos de 12 bytes cada:
#   [0] id   [1-2] flags   [3] valor   [4] pior   [5..10] valor cru
# Os atributos que interessam para "este disco esta morrendo" sao o 5
# (setores realocados), 197 (setores pendentes) e 198 (incorrigiveis).
# Nao existe forma de ler isso por Get-PhysicalDisk - dai a decodificacao.
# --------------------------------------------------------------------------
function Get-RxSmart {
    $resultado = @{}

    $nomes = @{
        5   = 'Setores realocados'
        9   = 'Horas ligado'
        10  = 'Falhas ao girar'
        184 = 'Erro de ponta a ponta'
        187 = 'Erros nao corrigidos'
        188 = 'Comandos expirados'
        194 = 'Temperatura'
        196 = 'Eventos de realocacao'
        197 = 'Setores pendentes'
        198 = 'Setores incorrigiveis'
        199 = 'Erros de cabo (CRC)'
        231 = 'Vida restante do SSD'
        233 = 'Vida restante do SSD'
    }

    try {
        $brutos = Get-CimInstance -Namespace 'root\wmi' -ClassName MSStorageDriver_FailurePredictData -ErrorAction Stop
    } catch {
        return $resultado
    }

    foreach ($disco in $brutos) {
        $bytes = $disco.VendorSpecific
        if (-not $bytes -or $bytes.Count -lt 362) { continue }

        $atributos = @()
        for ($i = 2; $i -lt 362; $i += 12) {
            $id = [int] $bytes[$i]
            if ($id -eq 0) { continue }

            $cru = [int64] $bytes[$i + 5] +
                   ([int64] $bytes[$i + 6] -shl 8) +
                   ([int64] $bytes[$i + 7] -shl 16) +
                   ([int64] $bytes[$i + 8] -shl 24)

            $nome = $nomes[$id]
            if (-not $nome) { $nome = "Atributo $id" }

            $atributos += [pscustomobject]@{
                Id    = $id
                Nome  = $nome
                Valor = [int] $bytes[$i + 3]
                Pior  = [int] $bytes[$i + 4]
                Cru   = $cru
            }
        }

        $resultado[$disco.InstanceName] = $atributos
    }

    return $resultado
}

# Pega o valor cru de um atributo SMART na lista ja decodificada.
function Get-RxAtributoCru {
    param($Atributos, [int] $Id)
    $a = $Atributos | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
    if ($a) { return $a.Cru }
    return $null
}

function Get-RxFalhaPrevista {
    $resultado = @{}
    try {
        $status = Get-CimInstance -Namespace 'root\wmi' -ClassName MSStorageDriver_FailurePredictStatus -ErrorAction Stop
        foreach ($s in $status) {
            $resultado[$s.InstanceName] = [pscustomobject]@{
                FalhaPrevista = [bool] $s.PredictFailure
                Motivo        = $s.Reason
            }
        }
    } catch { }
    return $resultado
}

# --------------------------------------------------------------------------
function Get-RxColeta {
    [CmdletBinding()]
    param()

    $ProgressPreference = 'SilentlyContinue'
    $dados = [ordered]@{}

    $dados.Admin   = Test-RxAdmin
    $dados.Coletor = "$env:USERDOMAIN\$env:USERNAME"
    $dados.Quando  = (Get-Date).ToString('dd/MM/yyyy HH:mm:ss')

    # ---------------- SISTEMA ----------------
    Write-Verbose 'Coletando sistema...'
    $so      = Get-CimInstance Win32_OperatingSystem
    $maquina = Get-CimInstance Win32_ComputerSystem
    $bios    = Get-CimInstance Win32_BIOS

    $dados.Sistema = [pscustomobject]@{
        Nome          = $env:COMPUTERNAME
        Windows       = "$($so.Caption) ($($so.OSArchitecture))"
        Build         = "$($so.Version) build $($so.BuildNumber)"
        BuildNumero   = [int] $so.BuildNumber
        Instalado     = $so.InstallDate
        UltimoBoot    = $so.LastBootUpTime
        DiasLigada    = [math]::Round(((Get-Date) - $so.LastBootUpTime).TotalDays, 1)
        Fabricante    = $maquina.Manufacturer
        Modelo        = $maquina.Model
        NumeroSerie   = $bios.SerialNumber
        BiosVersao    = ($bios.SMBIOSBIOSVersion)
        BiosData      = $bios.ReleaseDate
        UsuarioLogado = $maquina.UserName
        Dominio       = $maquina.Domain
    }

    # ---------------- PROCESSADOR E VIDEO ----------------
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $dados.Processador = [pscustomobject]@{
        Nome            = $cpu.Name.Trim()
        NucleosFisicos  = $cpu.NumberOfCores
        NucleosLogicos  = $cpu.NumberOfLogicalProcessors
        ClockMHz        = $cpu.MaxClockSpeed
        Virtualizacao   = $cpu.VirtualizationFirmwareEnabled
    }

    $dados.Video = @(
        Get-CimInstance Win32_VideoController | ForEach-Object {
            [pscustomobject]@{
                Nome          = $_.Name
                MemoriaMB     = if ($_.AdapterRAM) { [math]::Round($_.AdapterRAM / 1MB) } else { 0 }
                DriverVersao  = $_.DriverVersion
                DriverData    = $_.DriverDate
                Status        = $_.Status
            }
        }
    )

    # ---------------- MEMORIA ----------------
    Write-Verbose 'Coletando memoria...'
    $totalGB = Convert-RxGB $maquina.TotalPhysicalMemory
    $livreGB = [math]::Round($so.FreePhysicalMemory / 1MB, 1)
    $slots   = @(Get-CimInstance Win32_PhysicalMemory)

    $dados.Memoria = [pscustomobject]@{
        InstaladaGB = $totalGB
        LivreGB     = $livreGB
        UsoPct      = if ($totalGB) { [math]::Round(100 * ($totalGB - $livreGB) / $totalGB) } else { 0 }
        SlotsUsados = $slots.Count
        SlotsTotais = $maquina.NumberOfMemoryDevices
        Pentes      = @(
            $slots | ForEach-Object {
                [pscustomobject]@{
                    Slot         = $_.DeviceLocator
                    GB           = Convert-RxGB $_.Capacity
                    MHz          = $_.Speed
                    Fabricante   = $_.Manufacturer
                    NumeroSerie  = $_.SerialNumber
                }
            }
        )
    }

    $dados.ProcessosPesados = @(
        Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 10 |
            ForEach-Object {
                [pscustomobject]@{
                    Nome      = $_.Name
                    Id        = $_.Id
                    MemoriaMB = [math]::Round($_.WorkingSet64 / 1MB)
                }
            }
    )

    # ---------------- PARTICOES ----------------
    $dados.Volumes = @(
        Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | ForEach-Object {
            [pscustomobject]@{
                Letra    = $_.DeviceID
                Rotulo   = $_.VolumeName
                Sistema  = $_.FileSystem
                TotalGB  = Convert-RxGB $_.Size
                LivreGB  = Convert-RxGB $_.FreeSpace
                LivrePct = if ($_.Size) { [math]::Round(100 * $_.FreeSpace / $_.Size) } else { 0 }
            }
        }
    )

    # ---------------- DISCOS FISICOS + SAUDE ----------------
    Write-Verbose 'Coletando saude dos discos...'
    $smart   = Get-RxSmart
    $previsao = Get-RxFalhaPrevista
    $discos  = @()

    try {
        $fisicos = @(Get-PhysicalDisk -ErrorAction Stop)
        foreach ($fisico in $fisicos) {

            $contadores = $null
            try { $contadores = $fisico | Get-StorageReliabilityCounter -ErrorAction Stop } catch { }

            # Casa o disco fisico com a tabela SMART pelo numero no fim do
            # InstanceName (ex.: "SCSI\Disk&Ven...\4&abc&0&000000_0").
            $chaveSmart = $null
            foreach ($chave in $smart.Keys) {
                if ($chave -match "_(\d+)$" -and [int] $Matches[1] -eq [int] $fisico.DeviceId) { $chaveSmart = $chave }
            }
            if (-not $chaveSmart -and $smart.Keys.Count -eq 1 -and $fisicos.Count -eq 1) {
                $chaveSmart = @($smart.Keys)[0]
            }

            $atributos = @()
            if ($chaveSmart) { $atributos = $smart[$chaveSmart] }

            $falha = $false
            foreach ($chave in $previsao.Keys) {
                if ($chave -match "_(\d+)$" -and [int] $Matches[1] -eq [int] $fisico.DeviceId) {
                    $falha = $previsao[$chave].FalhaPrevista
                }
            }

            $midia = [string] $fisico.MediaType
            if ($midia -in @('', 'Unspecified', '0')) {
                # Fallback: disco que gira tem rotacao declarada.
                if ($fisico.SpindleSpeed -and $fisico.SpindleSpeed -gt 0 -and $fisico.SpindleSpeed -lt 100000) { $midia = 'HDD' }
                elseif ($fisico.SpindleSpeed -eq 0) { $midia = 'SSD' }
                else { $midia = 'desconhecido' }
            }

            $discos += [pscustomobject]@{
                Numero              = $fisico.DeviceId
                Nome                = $fisico.FriendlyName
                Midia               = $midia
                Barramento          = [string] $fisico.BusType
                TamanhoGB           = Convert-RxGB $fisico.Size
                Saude               = [string] $fisico.HealthStatus
                Operacional         = (@($fisico.OperationalStatus) -join ', ')
                FalhaPrevista       = $falha
                SetoresRealocados   = Get-RxAtributoCru $atributos 5
                SetoresPendentes    = Get-RxAtributoCru $atributos 197
                SetoresIncorrigiveis = Get-RxAtributoCru $atributos 198
                ErrosCabo           = Get-RxAtributoCru $atributos 199
                HorasLigado         = if ($contadores -and $contadores.PowerOnHours) { $contadores.PowerOnHours } else { Get-RxAtributoCru $atributos 9 }
                TemperaturaC        = if ($contadores -and $contadores.Temperature) { $contadores.Temperature } else { $null }
                DesgastePct         = if ($contadores) { $contadores.Wear } else { $null }
                LeiturasRuins       = if ($contadores) { $contadores.ReadErrorsUncorrected } else { $null }
                EscritasRuins       = if ($contadores) { $contadores.WriteErrorsUncorrected } else { $null }
                SmartLido           = [bool] $chaveSmart
                Atributos           = $atributos
            }
        }
    } catch {
        Write-Verbose "Get-PhysicalDisk indisponivel: $($_.Exception.Message)"
    }
    $dados.Discos = $discos

    # ---------------- DISCO DO SISTEMA ----------------
    $dados.DiscoDoSistema = $null
    try {
        $particaoC = Get-Partition -DriveLetter C -ErrorAction Stop
        $dados.DiscoDoSistema = ($discos | Where-Object { $_.Numero -eq $particaoC.DiskNumber } | Select-Object -First 1)
    } catch { }

    # ---------------- BATERIA E ENERGIA ----------------
    $bateria = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue
    if ($bateria) {
        $dados.Bateria = [pscustomobject]@{
            Presente  = $true
            CargaPct  = $bateria.EstimatedChargeRemaining
            Estado    = $bateria.BatteryStatus
            Nome      = $bateria.Name
        }
    } else {
        $dados.Bateria = [pscustomobject]@{ Presente = $false }
    }

    $plano = $null
    try { $plano = (powercfg /getactivescheme) 2>$null } catch { }
    $dados.PlanoEnergia = ($plano -join ' ')

    # ---------------- TEMPERATURA DA PLACA ----------------
    $dados.TemperaturaPlacaC = $null
    try {
        $zona = Get-CimInstance -Namespace 'root\wmi' -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction Stop |
                    Select-Object -First 1
        if ($zona) { $dados.TemperaturaPlacaC = [math]::Round(($zona.CurrentTemperature / 10) - 273.15, 1) }
    } catch { }

    # ---------------- REDE ----------------
    $dados.Rede = @(
        Get-CimInstance Win32_NetworkAdapterConfiguration -Filter 'IPEnabled=True' | ForEach-Object {
            [pscustomobject]@{
                Adaptador = $_.Description
                MAC       = $_.MACAddress
                IP        = (@($_.IPAddress) -join ', ')
                Gateway   = (@($_.DefaultIPGateway) -join ', ')
                DNS       = (@($_.DNSServerSearchOrder) -join ', ')
                DHCP      = $_.DHCPEnabled
            }
        }
    )

    # ---------------- DISPOSITIVOS COM ERRO ----------------
    Write-Verbose 'Coletando dispositivos com erro...'
    $dados.DispositivosComErro = @(
        Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue |
            Where-Object { $_.ConfigManagerErrorCode -ne 0 } |
            ForEach-Object {
                [pscustomobject]@{
                    Nome   = $_.Name
                    Codigo = $_.ConfigManagerErrorCode
                    Classe = $_.PNPClass
                    Status = $_.Status
                }
            }
    )

    # ---------------- EVENTOS: A PROVA DO QUE ACONTECEU ----------------
    Write-Verbose 'Lendo o log de eventos...'

    # 41   = desligou sem shutdown limpo (queda de energia, travamento)
    # 6008 = o Windows confirmando que o desligamento anterior foi anormal
    # 1001 = relatorio de BugCheck, ou seja, tela azul
    $dados.EventosQueda = @(
        Get-WinEvent -FilterHashtable @{
            LogName = 'System'; Id = 41, 6008, 1001; StartTime = (Get-Date).AddDays(-30)
        } -ErrorAction SilentlyContinue | Select-Object -First 40 | ForEach-Object {
            [pscustomobject]@{
                Quando   = $_.TimeCreated
                Id       = $_.Id
                Fonte    = $_.ProviderName
                Mensagem = (($_.Message -split "`n")[0]).Trim()
            }
        }
    )

    # Erro de disco no log e a evidencia mais honesta de disco ruim: o
    # proprio Windows registrando que nao conseguiu ler ou escrever.
    #
    # Mas nem todo evento de disco e defeito, e confundir os dois faz mandar
    # trocar disco bom. Os que importam de verdade:
    #   disk 7   -> bloco defeituoso
    #   disk 11  -> erro do controlador
    #   disk 51  -> erro durante gravacao de pagina
    #   disk 52  -> o disco avisou que vai falhar
    #   Ntfs 55  -> estrutura de arquivos corrompida
    #   volmgr 46/157 -> perda de acesso ao volume
    # Ja o storahci/stornvme 129 ("reset to device") e o disk 153 ("tentativa
    # repetida") sao AVISO: aparecem por economia de energia, cabo, firmware ou
    # disco externo. Em maquina saudavel sai as dezenas. O nivel e o Id ficam
    # gravados aqui para a regra poder separar um do outro.
    $dados.EventosDisco = @(
        Get-WinEvent -FilterHashtable @{
            LogName = 'System'
            ProviderName = 'disk', 'Disk', 'Ntfs', 'volmgr', 'storahci', 'stornvme'
            Level = 1, 2, 3
            StartTime = (Get-Date).AddDays(-30)
        } -ErrorAction SilentlyContinue | Select-Object -First 60 | ForEach-Object {
            [pscustomobject]@{
                Quando   = $_.TimeCreated
                Id       = $_.Id
                Fonte    = $_.ProviderName
                Nivel    = $_.LevelDisplayName
                NivelNum = $_.Level
                Grave    = (($_.Id -in @(7, 11, 51, 52, 55, 46, 157)) -or ($_.Level -le 2))
                Mensagem = (($_.Message -split "`n")[0]).Trim()
            }
        }
    )

    # WHEA = o hardware avisando que um componente errou.
    # CUIDADO ao ler isto: a maioria dos eventos WHEA e de erro CORRIGIDO
    # (nivel Informacao/Aviso) - o hardware errou e se consertou sozinho, o
    # que e normal e acontece em maquina boa. So o nivel Erro/Critico
    # significa erro NAO corrigido, que e o que indica peca ruim. Por isso o
    # nivel e guardado aqui: sem ele, a regra acusa defeito onde nao tem.
    $dados.EventosHardware = @(
        Get-WinEvent -FilterHashtable @{
            LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'
            StartTime = (Get-Date).AddDays(-30)
        } -ErrorAction SilentlyContinue | Select-Object -First 30 | ForEach-Object {
            [pscustomobject]@{
                Quando    = $_.TimeCreated
                Id        = $_.Id
                Nivel     = $_.LevelDisplayName
                NivelNum  = $_.Level
                Corrigido = ($_.Level -ge 3)   # 3=Aviso, 4=Informacao
                Mensagem  = (($_.Message -split "`n")[0]).Trim()
            }
        }
    )

    # ---------------- TEMPO REAL DE BOOT ----------------
    # Numero objetivo para "demora demais pra ligar", em vez de achismo.
    $dados.BootSegundos = $null
    try {
        $bootEv = Get-WinEvent -FilterHashtable @{
            LogName = 'Microsoft-Windows-Diagnostics-Performance/Operational'; Id = 100
        } -MaxEvents 5 -ErrorAction Stop

        $medidas = foreach ($e in $bootEv) {
            $xml = [xml] $e.ToXml()
            $ms  = ($xml.Event.EventData.Data | Where-Object { $_.Name -eq 'BootTime' }).'#text'
            if ($ms) { [int] $ms }
        }
        if ($medidas) { $dados.BootSegundos = [math]::Round((($medidas | Measure-Object -Average).Average) / 1000) }
    } catch { }

    # ---------------- O QUE SOBE COM O WINDOWS ----------------
    $dados.Inicializacao = @(
        Get-CimInstance Win32_StartupCommand -ErrorAction SilentlyContinue | ForEach-Object {
            [pscustomobject]@{
                Nome    = $_.Name
                Comando = $_.Command
                Onde    = $_.Location
                Usuario = $_.User
            }
        }
    )

    # ---------------- PROGRAMAS INSTALADOS ----------------
    Write-Verbose 'Lendo programas instalados...'
    $chaves = @(
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    $programas = foreach ($k in $chaves) {
        Get-ItemProperty $k -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName } |
            Select-Object @{n='Nome'; e={$_.DisplayName}},
                          @{n='Versao'; e={$_.DisplayVersion}},
                          @{n='Fabricante'; e={$_.Publisher}},
                          @{n='Instalado'; e={$_.InstallDate}}
    }
    $dados.Programas = @($programas | Sort-Object Nome -Unique)

    # ---------------- SEGURANCA ----------------
    Write-Verbose 'Conferindo antivirus e ativacao...'
    $dados.Antivirus = @()
    try {
        $dados.Antivirus = @(
            Get-CimInstance -Namespace 'root\SecurityCenter2' -ClassName AntiVirusProduct -ErrorAction Stop |
                ForEach-Object {
                    # O estado vem num campo de bits; o byte do meio diz se
                    # a protecao em tempo real esta de fato ligada.
                    $hex = '{0:x6}' -f $_.productState
                    [pscustomobject]@{
                        Nome      = $_.displayName
                        Ligado    = ($hex.Substring(2, 2) -in @('10', '11'))
                        Atualizado = ($hex.Substring(4, 2) -eq '00')
                    }
                }
        )
    } catch { }

    $dados.AmeacasDefender = @()
    try {
        # O historico de deteccao traz o id da ameaca, nao o nome. O nome vem
        # do Get-MpThreat - e o nome e justamente o que vale mostrar ao
        # cliente, porque "HackTool" e "PUA" contam historias diferentes.
        $nomes = @{}
        try {
            foreach ($t in (Get-MpThreat -ErrorAction Stop)) { $nomes[[string] $t.ThreatID] = $t.ThreatName }
        } catch { }

        $dados.AmeacasDefender = @(
            Get-MpThreatDetection -ErrorAction Stop |
                Where-Object { $_.InitialDetectionTime -gt (Get-Date).AddDays(-90) } |
                Sort-Object InitialDetectionTime -Descending |
                Select-Object -First 25 |
                ForEach-Object {
                    $nome = $nomes[[string] $_.ThreatID]
                    if (-not $nome) { $nome = "ameaca id $($_.ThreatID)" }
                    [pscustomobject]@{
                        Quando  = $_.InitialDetectionTime.ToString('dd/MM/yyyy HH:mm')
                        Ameaca  = $nome
                        Arquivo = (@($_.Resources) -join '; ')
                    }
                }
        )
    } catch { }

    $dados.Ativacao = 'nao foi possivel ler'
    try {
        $lic = Get-CimInstance SoftwareLicensingProduct -ErrorAction Stop |
                Where-Object { $_.ApplicationID -eq '55c92734-d682-4d71-983e-d6ec3f16059f' -and $_.PartialProductKey } |
                Select-Object -First 1
        if ($lic) {
            $mapa = @{ 0='sem licenca'; 1='ATIVADO'; 2='periodo de carencia'; 3='carencia fora de tolerancia'; 4='nao genuino'; 5='notificacao (nao ativado)'; 6='carencia estendida' }
            $texto = $mapa[[int] $lic.LicenseStatus]
            if (-not $texto) { $texto = "status $($lic.LicenseStatus)" }
            $dados.Ativacao = "$texto - $($lic.Name)"
            $dados.AtivacaoOk = ([int] $lic.LicenseStatus -eq 1)
        }
    } catch { }

    # ---------------- SINAIS DE SISTEMA MACHUCADO ----------------
    $dados.DiscoSujo = $null   # chkdsk pendente = o volume foi marcado com erro
    if ($dados.Admin) {
        try {
            $saida = & fsutil dirty query C: 2>$null
            if ($saida -match 'is\s+Dirty|esta\s+Suja|. Suja') { $dados.DiscoSujo = $true }
            elseif ($saida) { $dados.DiscoSujo = $false }
        } catch { }
    }

    $dados.ReinicioPendente = $false
    foreach ($k in @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
    )) {
        if (Test-Path $k) { $dados.ReinicioPendente = $true }
    }

    $dados.AtualizacoesPendentes = $null
    try {
        $sessao = New-Object -ComObject Microsoft.Update.Session
        $busca  = $sessao.CreateUpdateSearcher()
        $res    = $busca.Search('IsInstalled=0 and IsHidden=0')
        $dados.AtualizacoesPendentes = $res.Updates.Count
    } catch { }

    return $dados
}

Export-ModuleMember -Function Get-RxColeta, Get-RxSmart, Get-RxFalhaPrevista, Get-RxAtributoCru, Test-RxAdmin, Convert-RxGB
