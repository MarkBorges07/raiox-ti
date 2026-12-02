#Requires -Version 5.1
<#
    RaioX.PlacaMae.psm1 - o que a placa-mae aceita, e o que da para melhorar.

    Serve para responder, na frente do cliente, a pergunta que mais vira
    venda: "da para melhorar esse computador, ou vale mais comprar outro?"

    Levanta o que a placa oferece - socket, tipo e limite de memoria, slots
    de expansao livres, armazenamento, rede, firmware - e cruza com o que
    ja esta instalado para apontar o caminho de upgrade com peca e ganho
    esperado.

    ------------------------------------------------------------------
    SOMENTE LEITURA. Nada e alterado. Nao mexe na BIOS, nao atualiza
    firmware, nao muda configuracao nenhuma.
    ------------------------------------------------------------------

    LIMITE HONESTO DESTE MODULO: o Windows nao sabe tudo sobre a placa.
    Ele nao informa quantas portas SATA existem, nem a velocidade maxima
    de memoria que a placa aceita, nem a potencia da fonte. O que da para
    saber com certeza vem marcado como tal; o que e referencia geral vem
    marcado como "conferir no site do fabricante". Nunca feche orcamento
    de peca sem conferir o modelo exato da placa no site - um numero
    errado aqui e peca comprada errada.
#>

# --------------------------------------------------------------------------
# Tipo de memoria pelo codigo SMBIOS. E o jeito confiavel de saber se a
# placa e DDR3, DDR4 ou DDR5 - e isso decide qual pente comprar.
# --------------------------------------------------------------------------
$script:TiposMemoria = @{
    20 = 'DDR'
    21 = 'DDR2'
    22 = 'DDR2 FB-DIMM'
    24 = 'DDR3'
    26 = 'DDR4'
    27 = 'LPDDR'
    28 = 'LPDDR2'
    29 = 'LPDDR3'
    30 = 'LPDDR4'
    34 = 'DDR5'
    35 = 'LPDDR5'
}

# --------------------------------------------------------------------------
# Socket -> quais processadores costumam entrar.
#
# ATENCAO: isto e REFERENCIA GERAL, nao promessa. Suporte real depende do
# chipset e da versao da BIOS. Placa de chipset de entrada muitas vezes
# aceita o processador no papel mas precisa de BIOS atualizada - e por isso
# que todo texto daqui manda conferir no site do fabricante.
# --------------------------------------------------------------------------
$script:Sockets = @{
    'LGA1700' = 'Intel 12a, 13a e 14a geracao (Core i3/i5/i7/i9 das series 12000, 13000 e 14000)'
    'LGA1200' = 'Intel 10a e 11a geracao (series 10000 e 11000)'
    'LGA1151' = 'Intel 6a a 9a geracao (series 6000 a 9000) - a compatibilidade varia MUITO com o chipset'
    'LGA1150' = 'Intel 4a e 5a geracao (series 4000 e 5000)'
    'LGA1155' = 'Intel 2a e 3a geracao (series 2000 e 3000)'
    'LGA1156' = 'Intel 1a geracao'
    'LGA2066' = 'Intel Core X (series 7800X a 10900X)'
    'LGA1851' = 'Intel Core Ultra (serie 200)'
    'AM4'     = 'AMD Ryzen 1000 a 5000 (e Athlon 3000G)'
    'AM5'     = 'AMD Ryzen 7000, 8000 e 9000'
    'AM3+'    = 'AMD FX e Phenom II'
    'FM2+'    = 'AMD A-Series (APU) de 2a e 3a geracao'
    'SP3'     = 'AMD EPYC (servidor)'
}

# Chassi: so para dizer se e desktop, notebook ou all-in-one. Muda muito o
# que da para trocar - em notebook quase nada e upgrade.
$script:Chassis = @{
    1 = 'Outro'; 2 = 'Desconhecido'; 3 = 'Desktop'; 4 = 'Desktop baixo perfil'
    5 = 'Pizza box'; 6 = 'Mini torre'; 7 = 'Torre'; 8 = 'Portatil'
    9 = 'Notebook'; 10 = 'Sub-notebook'; 11 = 'Portatil de mao'; 12 = 'Docking station'
    13 = 'All-in-one'; 14 = 'Sub-notebook'; 15 = 'Space saving'; 16 = 'Lunch box'
    17 = 'Chassi de servidor'; 18 = 'Modulo de expansao'; 21 = 'Periferico'
    23 = 'Rack de servidor'; 30 = 'Tablet'; 31 = 'Conversivel'; 32 = 'Destacavel'
    35 = 'Mini PC'
}

# Placas de video de geracao antiga. Nao e lista de "ruim": e lista de
# familia que ja saiu de linha e nao recebe mais driver novo. Serve para
# flagrar o caso classico de maquina nova com video velho reaproveitado.
$script:VideoAntigo = @(
    'GeForce 2', 'GeForce 3', 'GeForce 4', 'GeForce FX', 'GeForce 6', 'GeForce 7',
    'GeForce 8', 'GeForce 9', 'GeForce 100', 'GeForce 200', 'GeForce 210',
    'GeForce 300', 'GeForce 400', 'GeForce 500', 'GeForce 600', 'GeForce 700',
    'GeForce GT 2', 'GeForce GT 4', 'GeForce GT 5', 'GeForce GT 6', 'GeForce GT 7',
    'Quadro NVS', 'Quadro FX', 'Radeon HD', 'Radeon X', 'Radeon R5 2',
    'FirePro', 'Intel HD Graphics 2', 'Intel HD Graphics 3', 'Intel HD Graphics 4',
    'Intel G33', 'Intel G41', 'Intel 82', 'GMA'
)

# ==========================================================================
function Get-RxPlacaMae {
    [CmdletBinding()]
    param()

    Write-Verbose 'Lendo a placa-mae...'

    $placa   = Get-CimInstance Win32_BaseBoard -ErrorAction SilentlyContinue
    $bios    = Get-CimInstance Win32_BIOS -ErrorAction SilentlyContinue
    $caixa   = Get-CimInstance Win32_SystemEnclosure -ErrorAction SilentlyContinue | Select-Object -First 1
    $maquina = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    $cpu     = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
    $array   = Get-CimInstance Win32_PhysicalMemoryArray -ErrorAction SilentlyContinue | Select-Object -First 1
    $pentes  = @(Get-CimInstance Win32_PhysicalMemory -ErrorAction SilentlyContinue)

    # ---------------- identificacao ----------------
    $tipoCaixa = 'desconhecido'
    if ($caixa -and $caixa.ChassisTypes) {
        $cod = [int] (@($caixa.ChassisTypes)[0])
        if ($script:Chassis[$cod]) { $tipoCaixa = $script:Chassis[$cod] }
        else { $tipoCaixa = "codigo $cod" }
    }
    $ehNotebook = ($tipoCaixa -match 'Notebook|Portatil|Tablet|Conversivel|Destacavel|Sub-notebook')

    $identificacao = [pscustomobject]@{
        Fabricante   = ([string] $placa.Manufacturer).Trim()
        Modelo       = ([string] $placa.Product).Trim()
        Revisao      = ([string] $placa.Version).Trim()
        NumeroSerie  = ([string] $placa.SerialNumber).Trim()
        TipoDeCaixa  = $tipoCaixa
        EhNotebook   = $ehNotebook
        MaquinaMarca = ([string] $maquina.Manufacturer).Trim()
        MaquinaModelo= ([string] $maquina.Model).Trim()
    }

    # ---------------- firmware ----------------
    $modoBoot = if ($env:firmware_type) { $env:firmware_type } else { 'desconhecido' }

    $secureBoot = 'nao foi possivel ler'
    try {
        $sb = Confirm-SecureBootUEFI -ErrorAction Stop
        $secureBoot = if ($sb) { 'ligado' } else { 'desligado' }
    } catch {
        if ($_.Exception.Message -match 'Acesso negado|Access is denied|privil') { $secureBoot = 'precisa de administrador' }
        elseif ($_.Exception.Message -match 'not supported|nao suportad') { $secureBoot = 'nao suportado (BIOS legado)' }
    }

    $dataBios = $null
    $idadeBiosAnos = $null
    if ($bios -and $bios.ReleaseDate) {
        $dataBios = $bios.ReleaseDate
        $idadeBiosAnos = [math]::Round(((Get-Date) - $dataBios).TotalDays / 365.25, 1)
    }

    $firmware = [pscustomobject]@{
        Fabricante  = ([string] $bios.Manufacturer).Trim()
        Versao      = ([string] $bios.SMBIOSBIOSVersion).Trim()
        Data        = $dataBios
        IdadeAnos   = $idadeBiosAnos
        ModoBoot    = $modoBoot
        SecureBoot  = $secureBoot
    }

    # ---------------- TPM (decide Windows 11) ----------------
    $tpm = [pscustomobject]@{ Presente = $false; Versao = $null; Ligado = $null; Observacao = 'nao foi possivel ler' }
    try {
        $t = Get-CimInstance -Namespace 'root\cimv2\security\microsofttpm' -ClassName Win32_Tpm -ErrorAction Stop |
                Select-Object -First 1
        if ($t) {
            # SpecVersion vem como "2.0, 0, 1.38" - o que interessa e o inicio.
            $versao = (([string] $t.SpecVersion) -split ',')[0].Trim()
            $tpm = [pscustomobject]@{
                Presente   = $true
                Versao     = $versao
                Ligado     = [bool] $t.IsEnabled_InitialValue
                Observacao = 'lido do chip'
            }
        }
    } catch {
        if ($_.Exception.Message -match 'Acesso negado|Access is denied') {
            $tpm.Observacao = 'precisa de administrador'
        } else {
            $tpm.Observacao = 'nao encontrado (pode nao existir ou estar desligado na BIOS)'
        }
    }

    # ---------------- processador e socket ----------------
    $socket = ([string] $cpu.SocketDesignation).Trim()
    $socketLimpo = $socket -replace '^Socket\s+', '' -replace '\s+', ''
    $aceitaCpu = $null
    foreach ($k in $script:Sockets.Keys) {
        if ($socketLimpo -match [regex]::Escape($k)) { $aceitaCpu = $script:Sockets[$k]; break }
    }

    $nomeCpu = ([string] $cpu.Name).Trim()
    # Intel com sufixo F ou KF nao tem video integrado. Isso e decisivo: a
    # maquina DEPENDE de placa de video, e sem ela nao da imagem nenhuma.
    $cpuSemVideo = ($nomeCpu -match '\b\w*\d{4,5}(F|KF)\b')

    $processador = [pscustomobject]@{
        Nome           = $nomeCpu
        Socket         = $socket
        NucleosFisicos = $cpu.NumberOfCores
        NucleosLogicos = $cpu.NumberOfLogicalProcessors
        ClockMHz       = $cpu.MaxClockSpeed
        CacheL3KB      = $cpu.L3CacheSize
        Virtualizacao  = $cpu.VirtualizationFirmwareEnabled
        AceitaTambem   = $aceitaCpu
        SemVideoIntegrado = $cpuSemVideo
    }

    # ---------------- memoria: o que a placa aceita ----------------
    $tipoMem = 'desconhecido'
    $pente1 = $pentes | Select-Object -First 1
    if ($pente1 -and $script:TiposMemoria[[int] $pente1.SMBIOSMemoryType]) {
        $tipoMem = $script:TiposMemoria[[int] $pente1.SMBIOSMemoryType]
    }

    $slotsTotais = if ($array.MemoryDevices) { [int] $array.MemoryDevices } else { $pentes.Count }
    $instaladoGB = [math]::Round((($pentes | Measure-Object -Property Capacity -Sum).Sum) / 1GB, 1)
    $maxGB = if ($array.MaxCapacityEx) { [math]::Round($array.MaxCapacityEx / 1MB, 0) } else { $null }

    # Dois pentes iguais em canais diferentes = dual channel, que da ganho
    # real de desempenho. Um pente so, mesmo sendo grande, roda em single.
    $canais = @($pentes | ForEach-Object {
        if ($_.DeviceLocator -match 'Controller(\d+)') { $Matches[1] }
        elseif ($_.DeviceLocator -match 'Channel([A-Z])') { $Matches[1] }
        elseif ($_.BankLabel) { $_.BankLabel }
        else { $_.DeviceLocator }
    } | Sort-Object -Unique)

    $memoria = [pscustomobject]@{
        Tipo         = $tipoMem
        InstaladoGB  = $instaladoGB
        SlotsTotais  = $slotsTotais
        SlotsUsados  = $pentes.Count
        SlotsLivres  = [Math]::Max(0, $slotsTotais - $pentes.Count)
        MaximoGB     = $maxGB
        VelocidadeMHz = $pente1.Speed
        CanaisUsados = $canais.Count
        DualChannel  = ($canais.Count -ge 2 -and $pentes.Count -ge 2)
        PodeCrescer  = ($maxGB -and $instaladoGB -lt $maxGB)
    }

    # ---------------- slots de expansao ----------------
    # CurrentUsage: 3 = disponivel, 4 = em uso. E a informacao mais pratica
    # deste modulo: diz se cabe placa nova sem tirar nada.
    $slots = @(
        Get-CimInstance Win32_SystemSlot -ErrorAction SilentlyContinue | ForEach-Object {
            $uso = switch ([int] $_.CurrentUsage) {
                3 { 'LIVRE' }
                4 { 'ocupado' }
                default { 'desconhecido' }
            }
            [pscustomobject]@{
                Nome  = ([string] $_.SlotDesignation).Trim()
                Uso   = $uso
                Largura = $_.MaxDataWidth
            }
        }
    )
    $slotsLivres = @($slots | Where-Object { $_.Uso -eq 'LIVRE' })
    $temX16Livre = @($slotsLivres | Where-Object { $_.Nome -match 'x16|X16' }).Count -gt 0

    # ---------------- armazenamento: o que a placa oferece ----------------
    $controladoras = @()
    foreach ($c in @(Get-CimInstance Win32_SCSIController -ErrorAction SilentlyContinue)) {
        $controladoras += [pscustomobject]@{ Nome = $c.Name; Driver = $c.DriverName }
    }
    foreach ($c in @(Get-CimInstance Win32_IDEController -ErrorAction SilentlyContinue)) {
        $controladoras += [pscustomobject]@{ Nome = $c.Name; Driver = '' }
    }

    $discos = @()
    try {
        $discos = @(Get-PhysicalDisk -ErrorAction Stop | ForEach-Object {
            [pscustomobject]@{
                Nome       = $_.FriendlyName
                Barramento = [string] $_.BusType
                Midia      = [string] $_.MediaType
                GB         = [math]::Round($_.Size / 1GB)
            }
        })
    } catch { }

    $temNvme   = (@($controladoras | Where-Object { $_.Nome -match 'NVM' }).Count -gt 0) -or
                 (@($discos | Where-Object { $_.Barramento -eq 'NVMe' }).Count -gt 0)
    $nvmeUsado = @($discos | Where-Object { $_.Barramento -eq 'NVMe' }).Count
    $temSata   = @($controladoras | Where-Object { $_.Nome -match 'SATA|AHCI|IDE' }).Count -gt 0
    $sataUsado = @($discos | Where-Object { $_.Barramento -match 'SATA|ATA' }).Count

    $armazenamento = [pscustomobject]@{
        Controladoras = $controladoras
        Discos        = $discos
        TemNvme       = $temNvme
        NvmeEmUso     = $nvmeUsado
        TemSata       = $temSata
        SataEmUso     = $sataUsado
    }

    # ---------------- video ----------------
    $videos = @(
        Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | ForEach-Object {
            $nome = ([string] $_.Name).Trim()
            $antigo = $false
            foreach ($fam in $script:VideoAntigo) {
                if ($nome -like "*$fam*") { $antigo = $true; break }
            }
            [pscustomobject]@{
                Nome      = $nome
                Marca     = $_.AdapterCompatibility
                VramMB    = if ($_.AdapterRAM) { [math]::Round($_.AdapterRAM / 1MB) } else { 0 }
                Resolucao = if ($_.CurrentHorizontalResolution) { "$($_.CurrentHorizontalResolution)x$($_.CurrentVerticalResolution)" } else { '' }
                Integrado = ($nome -match 'Intel.*(UHD|HD Graphics|Iris)|AMD.*Radeon.*Graphics$|Vega.*Graphics')
                FamiliaAntiga = $antigo
            }
        }
    )

    # ---------------- rede ----------------
    $rede = @()
    try {
        $rede = @(Get-NetAdapter -ErrorAction Stop | Where-Object { -not $_.Virtual } | ForEach-Object {
            [pscustomobject]@{
                Nome       = $_.Name
                Descricao  = $_.InterfaceDescription
                Velocidade = [string] $_.LinkSpeed
                Estado     = [string] $_.Status
                SemFio     = ($_.InterfaceDescription -match 'Wi-?Fi|Wireless|802\.11|WLAN')
            }
        })
    } catch { }

    # ---------------- USB ----------------
    $usb = @(
        Get-CimInstance Win32_USBController -ErrorAction SilentlyContinue | ForEach-Object {
            [pscustomobject]@{ Nome = ([string] $_.Name).Trim() }
        }
    )
    $usbGeracao = 'USB 2.0'
    foreach ($u in $usb) {
        if ($u.Nome -match '3\.2|3\.20')      { $usbGeracao = 'USB 3.2' }
        elseif ($u.Nome -match '3\.1|3\.10')  { if ($usbGeracao -notmatch '3\.2') { $usbGeracao = 'USB 3.1' } }
        elseif ($u.Nome -match '3\.0|eXtensible|XHCI') { if ($usbGeracao -eq 'USB 2.0') { $usbGeracao = 'USB 3.0' } }
    }

    return [pscustomobject]@{
        Identificacao = $identificacao
        Firmware      = $firmware
        Tpm           = $tpm
        Processador   = $processador
        Memoria       = $memoria
        Slots         = $slots
        SlotsLivres   = $slotsLivres
        TemX16Livre   = $temX16Livre
        Armazenamento = $armazenamento
        Video         = $videos
        Rede          = $rede
        Usb           = $usb
        UsbGeracao    = $usbGeracao
    }
}

# ==========================================================================
# Windows 11: requisito real, nao achismo. Isso decide se vale formatar
# para o 11 ou ficar no 10 - e o 10 saiu do suporte em outubro de 2025.
# ==========================================================================
function Get-RxCompatibilidadeWindows11 {
    [CmdletBinding()]
    param([Parameter(Mandatory)] $Placa, $Coleta)

    $itens = @()

    # TPM 2.0
    $tpmOk = ($Placa.Tpm.Presente -and $Placa.Tpm.Versao -and $Placa.Tpm.Versao -match '^2')
    $itens += [pscustomobject]@{
        Requisito = 'TPM 2.0'
        Atende    = $(if ($Placa.Tpm.Observacao -match 'administrador') { $null } else { $tpmOk })
        Detalhe   = $(if ($Placa.Tpm.Presente) { "TPM $($Placa.Tpm.Versao) presente, ligado: $($Placa.Tpm.Ligado)" } else { $Placa.Tpm.Observacao })
        Comentario = 'Muita placa tem TPM e vem desligado de fabrica. Antes de dizer que nao da, confira na BIOS (Intel chama de PTT, AMD chama de fTPM).'
    }

    # UEFI
    $uefiOk = ($Placa.Firmware.ModoBoot -eq 'UEFI')
    $itens += [pscustomobject]@{
        Requisito = 'Inicializacao UEFI'
        Atende    = $uefiOk
        Detalhe   = "modo atual: $($Placa.Firmware.ModoBoot)"
        Comentario = 'Se estiver em BIOS legado, a placa pode aceitar UEFI - mas converter o disco de MBR para GPT e passo delicado e tem que ser feito com backup pronto.'
    }

    # Secure Boot
    $sbOk = $null
    if ($Placa.Firmware.SecureBoot -eq 'ligado') { $sbOk = $true }
    elseif ($Placa.Firmware.SecureBoot -eq 'desligado') { $sbOk = $false }
    elseif ($Placa.Firmware.SecureBoot -match 'nao suportado') { $sbOk = $false }
    $itens += [pscustomobject]@{
        Requisito = 'Secure Boot'
        Atende    = $sbOk
        Detalhe   = "estado: $($Placa.Firmware.SecureBoot)"
        Comentario = 'Secure Boot desligado nao impede: basta ligar na BIOS, desde que a placa seja UEFI.'
    }

    # Memoria
    $ramOk = ($Placa.Memoria.InstaladoGB -ge 4)
    $itens += [pscustomobject]@{
        Requisito = 'Memoria: 4 GB ou mais'
        Atende    = $ramOk
        Detalhe   = "$($Placa.Memoria.InstaladoGB) GB instalados"
        Comentario = 'O minimo da Microsoft e 4 GB, mas 4 GB no Windows 11 e sofrimento. Para uso real, 8 GB.'
    }

    # Disco
    $discoGB = 0
    if ($Coleta -and $Coleta.Volumes) {
        $c = @($Coleta.Volumes | Where-Object { $_.Letra -eq 'C:' }) | Select-Object -First 1
        if ($c) { $discoGB = $c.TotalGB }
    }
    $itens += [pscustomobject]@{
        Requisito = 'Disco: 64 GB ou mais'
        Atende    = $(if ($discoGB -gt 0) { $discoGB -ge 64 } else { $null })
        Detalhe   = $(if ($discoGB -gt 0) { "$discoGB GB no disco do sistema" } else { 'nao foi possivel ler' })
        Comentario = ''
    }

    # Processador: a lista oficial da Microsoft nao da para conferir offline.
    $itens += [pscustomobject]@{
        Requisito = 'Processador na lista oficial'
        Atende    = $null
        Detalhe   = $Placa.Processador.Nome
        Comentario = 'Esta e a unica linha que esta ferramenta NAO consegue conferir: a lista de processadores aprovados e publicada pela Microsoft e muda. Regra pratica: Intel de 8a geracao para cima e AMD Ryzen 2000 para cima costumam entrar. Na duvida, o PC Health Check da Microsoft responde.'
    }

    $reprovados  = @($itens | Where-Object { $_.Atende -eq $false })
    $indefinidos = @($itens | Where-Object { $null -eq $_.Atende })

    $veredito = if ($reprovados.Count -eq 0 -and $indefinidos.Count -eq 0) {
        'ATENDE aos requisitos verificaveis do Windows 11'
    } elseif ($reprovados.Count -eq 0) {
        'PROVAVELMENTE ATENDE - faltou confirmar alguns itens'
    } else {
        'NAO ATENDE a pelo menos um requisito (veja se e coisa de ligar na BIOS)'
    }

    return [pscustomobject]@{
        Itens       = $itens
        Veredito    = $veredito
        Reprovados  = $reprovados.Count
        Indefinidos = $indefinidos.Count
    }
}

# ==========================================================================
# O motor de upgrade: o que da para melhorar, em que ordem, e por que.
#
# A ordem importa mais que a lista. Gastar em placa de video numa maquina
# com 4 GB de RAM e disco mecanico e jogar dinheiro fora - e o cliente vai
# dizer que o upgrade "nao mudou nada". Por isso cada item tem Prioridade:
#   1 = mexe mais no dia a dia, faz primeiro
#   3 = so depois, ou so se o uso pedir
# ==========================================================================
function Get-RxUpgrades {
    [CmdletBinding()]
    param([Parameter(Mandatory)] $Placa, $Coleta, $Memoria)

    $ups = @()
    $p = $Placa

    function Novo {
        param($Area, $Titulo, $Prioridade, $Hoje, $Para, $Ganho, $Peca, $Cuidado, $Viavel = $true)
        return [pscustomobject]@{
            Area       = $Area
            Titulo     = $Titulo
            Prioridade = $Prioridade
            Hoje       = $Hoje
            Para       = $Para
            Ganho      = $Ganho
            Peca       = $Peca
            Cuidado    = $Cuidado
            Viavel     = $Viavel
        }
    }

    # ---------------- 1. DISCO: o upgrade que mais se sente ----------------
    $discoSistema = $null
    if ($Coleta -and $Coleta.DiscoDoSistema) { $discoSistema = $Coleta.DiscoDoSistema }

    if ($discoSistema -and $discoSistema.Midia -eq 'HDD') {
        $destino = if ($p.Armazenamento.TemNvme -and $p.Armazenamento.NvmeEmUso -eq 0) {
            'SSD NVMe no slot M.2 (mais rapido) ou SSD SATA'
        } else {
            'SSD SATA'
        }
        $ups += Novo -Area 'Disco' -Titulo 'Trocar o HD do sistema por SSD' -Prioridade 1 `
            -Hoje  ("HD mecanico de $($discoSistema.TamanhoGB) GB") `
            -Para  $destino `
            -Ganho 'E de longe a troca que o cliente mais sente. Ligar deixa de levar minutos e passa a levar segundos; abrir programa fica quase instantaneo. Nenhum outro upgrade muda tanto numa maquina antiga.' `
            -Peca  'SSD de 240 GB a 1 TB, conforme os dados do cliente' `
            -Cuidado 'Confira o espaco que o cliente usa hoje antes de escolher o tamanho - SSD menor que os dados dele gera outro problema.'
    }
    elseif ($p.Armazenamento.TemNvme -and $p.Armazenamento.NvmeEmUso -eq 0 -and $discoSistema -and $discoSistema.Midia -eq 'SSD') {
        $ups += Novo -Area 'Disco' -Titulo 'Ha slot M.2 NVMe livre' -Prioridade 3 `
            -Hoje  'SSD SATA como disco do sistema' `
            -Para  'SSD NVMe no slot M.2' `
            -Ganho 'NVMe e varias vezes mais rapido que SATA em numero, mas no uso comum (ligar, abrir Office, navegar) a diferenca e pequena - o salto grande foi do HD para o SSD, que ja foi dado. Vale para quem move arquivo grande.' `
            -Peca  'SSD NVMe M.2' `
            -Cuidado 'Confira no site da placa qual comprimento de M.2 ela aceita (2280 e o comum) e se o slot divide faixa com alguma porta SATA.'
    }

    # Espaco livre no disco
    if ($Coleta -and $Coleta.Volumes) {
        $c = @($Coleta.Volumes | Where-Object { $_.Letra -eq 'C:' }) | Select-Object -First 1
        if ($c -and $c.TotalGB -gt 0 -and $c.LivrePct -lt 15) {
            $ups += Novo -Area 'Disco' -Titulo 'Disco do sistema sem espaco' -Prioridade 1 `
                -Hoje  ("$($c.LivreGB) GB livres de $($c.TotalGB) GB ($($c.LivrePct)%)") `
                -Para  'disco maior, ou um segundo disco para os dados' `
                -Ganho 'O Windows precisa de espaco vazio para trabalhar e atualizar. Com o disco nesse nivel, ele fica lento e falha ao atualizar.' `
                -Peca  $(if ($p.Armazenamento.TemSata) { 'SSD ou HD SATA adicional, ou um SSD maior para substituir' } else { 'disco maior para substituir' }) `
                -Cuidado 'Antes de vender disco, veja se nao e so lixo acumulado - nesse caso a formatacao resolve de graca.'
        }
    }

    # ---------------- 2. MEMORIA ----------------
    $mem = $p.Memoria
    $faltaMemoria = $false
    if ($Memoria -and $Memoria.Pressao) {
        $faltaMemoria = ($Memoria.Pressao.DisponivelMB -lt 1000 -or $Memoria.Pressao.CompromissoPct -ge 85)
    }

    if ($mem.InstaladoGB -le 4) {
        $ups += Novo -Area 'Memória' -Titulo 'Aumentar a memoria (hoje e pouca para o uso atual)' -Prioridade 1 `
            -Hoje  ("$($mem.InstaladoGB) GB $($mem.Tipo), $($mem.SlotsUsados) de $($mem.SlotsTotais) slot(s) ocupado(s)") `
            -Para  ("8 GB ou mais (a placa aceita ate $($mem.MaximoGB) GB)") `
            -Ganho 'Com pouca memoria o Windows passa a usar o disco no lugar dela, e e isso que faz a maquina arrastar com o navegador aberto. Sair de 4 para 8 GB costuma ser a diferenca entre travar e nao travar.' `
            -Peca  $(if ($mem.SlotsLivres -gt 0) { "pente $($mem.Tipo) adicional ($($mem.SlotsLivres) slot livre)" } else { "pentes $($mem.Tipo) maiores - os slots estao cheios, tem que substituir" }) `
            -Cuidado "Compre $($mem.Tipo) - outro tipo nem encaixa. Se possivel, dois pentes iguais, para rodar em dual channel."
    }
    elseif ($faltaMemoria -and $mem.PodeCrescer) {
        $ups += Novo -Area 'Memória' -Titulo 'Aumentar a memoria (esta no limite em uso real)' -Prioridade 2 `
            -Hoje  ("$($mem.InstaladoGB) GB $($mem.Tipo); no momento da analise sobravam $($Memoria.Pressao.DisponivelMB) MB") `
            -Para  ("mais memoria (a placa aceita ate $($mem.MaximoGB) GB)") `
            -Ganho 'A maquina esta usando quase toda a memoria. Mais memoria tira a travada que aparece quando o cliente abre muita aba ou planilha grande.' `
            -Peca  $(if ($mem.SlotsLivres -gt 0) { "pente $($mem.Tipo) adicional ($($mem.SlotsLivres) slot livre)" } else { "pentes $($mem.Tipo) maiores - slots cheios" }) `
            -Cuidado 'Confirme primeiro que nao e um programa com defeito consumindo memoria - isso a formatacao resolve de graca.'
    }
    elseif ($mem.SlotsLivres -gt 0 -and $mem.PodeCrescer) {
        $ups += Novo -Area 'Memória' -Titulo ("Ha $($mem.SlotsLivres) slot(s) de memoria livre(s)") -Prioridade 3 `
            -Hoje  ("$($mem.InstaladoGB) GB $($mem.Tipo) em $($mem.SlotsUsados) de $($mem.SlotsTotais) slot(s)") `
            -Para  ("ate $($mem.MaximoGB) GB") `
            -Ganho 'Nao e necessario hoje, mas e bom saber: da para crescer sem jogar fora o que tem. Guarde para quando o uso aumentar.' `
            -Peca  "pente $($mem.Tipo) adicional" `
            -Cuidado 'Para dual channel, o pente novo deve ser igual ao atual em tamanho e velocidade.'
    }

    if (-not $mem.DualChannel -and $mem.SlotsLivres -gt 0 -and $mem.InstaladoGB -ge 8) {
        $ups += Novo -Area 'Memória' -Titulo 'Memoria rodando em canal unico (single channel)' -Prioridade 3 `
            -Hoje  ("1 pente de $($mem.InstaladoGB) GB; a placa tem $($mem.SlotsTotais) slots") `
            -Para  'dois pentes iguais, um em cada canal' `
            -Ganho 'Dois pentes iguais dobram a via de comunicacao com o processador. Ganho pequeno em uso comum, maior em video integrado e em jogo.' `
            -Peca  "um segundo pente $($mem.Tipo), igual ao atual" `
            -Cuidado 'Tem que ser do mesmo tamanho e velocidade. Pente diferente funciona, mas pode nao entrar em dual channel.'
    }

    # ---------------- 3. VIDEO ----------------
    $dedicadas = @($p.Video | Where-Object { -not $_.Integrado })
    $antigas   = @($p.Video | Where-Object { $_.FamiliaAntiga })

    if ($antigas.Count -gt 0 -and $p.Processador.SemVideoIntegrado) {
        $nomes = (@($antigas | ForEach-Object { "$($_.Nome) ($($_.VramMB) MB)" }) -join ', ')
        $ups += Novo -Area 'Vídeo' -Titulo 'Placa de video de geracao muito antiga, e ela e obrigatoria aqui' -Prioridade 1 `
            -Hoje  $nomes `
            -Para  'placa de video atual de entrada' `
            -Ganho ("Este processador ($($p.Processador.Nome)) NAO tem video integrado - o sufixo F significa exatamente isso. Ou seja, toda a imagem depende dessa placa antiga, e ela virou o gargalo de uma maquina que no resto e moderna. Troca-la melhora video na internet, multiplas telas, Office com muito conteudo e qualquer coisa grafica. Sem placa nenhuma, a maquina nem da imagem.") `
            -Peca  'placa de video atual de entrada (confira o slot PCI Express x16 e a potencia da fonte)' `
            -Cuidado 'Confira a fonte antes de escolher: placa de entrada costuma dispensar conector extra, mas placa maior exige fonte com folga. O Windows nao informa a potencia da fonte - isso e olhar a etiqueta dela.'
    }
    elseif ($antigas.Count -gt 0 -and $dedicadas.Count -gt 0) {
        $nomes = (@($antigas | ForEach-Object { "$($_.Nome) ($($_.VramMB) MB)" }) -join ', ')
        $ups += Novo -Area 'Vídeo' -Titulo 'Placa de video de geracao muito antiga' -Prioridade 2 `
            -Hoje  $nomes `
            -Para  'placa de video atual, ou usar o video integrado do processador' `
            -Ganho 'Placa dessa geracao nao recebe mais driver novo e ja fica para tras em video na internet e em tela grande. Em muitos casos o video integrado do proprio processador ja e melhor que ela - vale testar antes de comprar: tire a placa e ligue no video da placa-mae.' `
            -Peca  'placa de video atual de entrada (ou nenhuma, se o integrado atender)' `
            -Cuidado 'Teste o integrado primeiro. Se resolver, o upgrade sai de graca e ainda gasta menos luz.'
    }

    if ($p.TemX16Livre -and $dedicadas.Count -eq 0) {
        $ups += Novo -Area 'Vídeo' -Titulo 'Ha slot PCI Express x16 livre para placa de video' -Prioridade 3 `
            -Hoje  'so video integrado' `
            -Para  'placa de video dedicada, se o uso pedir' `
            -Ganho 'Para uso de escritorio o integrado basta. Vale placa dedicada so se o cliente for mexer com jogo, edicao de video ou tres telas.' `
            -Peca  'placa de video, conforme o uso' `
            -Cuidado 'Nao venda placa de video para quem usa Office e navegador - nao vai mudar nada e o cliente percebe.'
    }

    # ---------------- 4. PROCESSADOR ----------------
    if (-not $p.Identificacao.EhNotebook -and $p.Processador.AceitaTambem) {
        $ups += Novo -Area 'Processador' -Titulo 'O socket aceita processador mais forte' -Prioridade 3 `
            -Hoje  ("$($p.Processador.Nome) - $($p.Processador.NucleosFisicos) nucleo(s), socket $($p.Processador.Socket)") `
            -Para  $p.Processador.AceitaTambem `
            -Ganho 'Trocar processador e o upgrade de menor retorno por real gasto na maioria dos casos - disco e memoria vem muito antes. Vale quando o cliente roda coisa que realmente usa processador: edicao de video, compilacao, planilha gigante, muita aba.' `
            -Peca  ("processador compativel com o socket $($p.Processador.Socket)") `
            -Cuidado 'DOIS cuidados: (1) o suporte real depende da versao da BIOS - confira a lista de CPU no site do fabricante PELO MODELO EXATO da placa; (2) processador mais forte esquenta mais e pode exigir cooler melhor e fonte com folga.' `
            -Viavel $true
    }
    elseif ($p.Identificacao.EhNotebook) {
        $ups += Novo -Area 'Processador' -Titulo 'Processador de notebook: normalmente nao se troca' -Prioridade 3 `
            -Hoje  $p.Processador.Nome `
            -Para  '(nao se aplica)' `
            -Ganho 'Em notebook o processador quase sempre e soldado na placa. Nao conte com esse upgrade: em notebook o que da para mexer e memoria e disco.' `
            -Peca  '-' `
            -Cuidado '-' `
            -Viavel $false
    }

    # ---------------- 5. REDE ----------------
    $cabo = @($p.Rede | Where-Object { -not $_.SemFio })
    $lenta = @($cabo | Where-Object { $_.Velocidade -match '^100 Mbps|^10 Mbps' })
    if ($lenta.Count -gt 0) {
        $ups += Novo -Area 'Rede' -Titulo 'Rede com cabo negociando em 100 Mbps' -Prioridade 2 `
            -Hoje  (@($lenta | ForEach-Object { "$($_.Descricao): $($_.Velocidade)" }) -join '; ') `
            -Para  '1 Gbps' `
            -Ganho 'Se a internet do cliente passa de 100 Mbps, ele esta pagando por velocidade que nao chega na maquina. Muitas vezes nao e peca: e cabo ruim, conector mal crimpado ou porta de switch antiga - conserto barato.' `
            -Peca  'cabo de rede categoria 5e ou 6; se a placa for de 100 Mbps mesmo, placa de rede Gigabit' `
            -Cuidado 'Teste trocando o cabo antes de vender peca. Na maioria dos casos e o cabo.'
    }

    # ---------------- 6. FIRMWARE / BIOS ----------------
    if ($p.Firmware.IdadeAnos -and $p.Firmware.IdadeAnos -ge 3) {
        $ups += Novo -Area 'BIOS' -Titulo 'BIOS antiga' -Prioridade 3 `
            -Hoje  ("versao $($p.Firmware.Versao), de $(if ($p.Firmware.Data) { $p.Firmware.Data.ToString('dd/MM/yyyy') } else { '?' }) - $($p.Firmware.IdadeAnos) anos") `
            -Para  'versao atual do site do fabricante' `
            -Ganho 'BIOS nova as vezes corrige instabilidade, melhora compatibilidade de memoria e habilita processador mais novo no mesmo socket. Nao melhora desempenho por si so.' `
            -Peca  'nenhuma (atualizacao gratuita)' `
            -Cuidado 'ATUALIZACAO DE BIOS E ARRISCADA: se faltar energia no meio, a placa pode parar de ligar. Nao faca sem necessidade clara, nem em maquina de cliente sem avisar e sem nobreak. Nao atualize "para melhorar" - atualize para resolver algo especifico.'
    }

    return @($ups | Sort-Object Prioridade, Area)
}

Export-ModuleMember -Function Get-RxPlacaMae, Get-RxUpgrades, Get-RxCompatibilidadeWindows11
