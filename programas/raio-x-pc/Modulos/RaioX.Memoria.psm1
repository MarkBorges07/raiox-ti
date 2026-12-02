#Requires -Version 5.1
<#
    RaioX.Memoria.psm1 - diagnostico de memoria RAM.

    O limite honesto, primeiro: NAO EXISTE teste de memoria confiavel com o
    Windows ligado. Testar memoria de verdade exige reiniciar a maquina e
    rodar fora do Windows (mdsched ou MemTest86), porque a memoria em uso
    pelo proprio sistema nao pode ser testada. Qualquer programa que diga
    "testei sua RAM em 10 segundos dentro do Windows" esta mentindo.

    Entao este modulo faz a coisa util e possivel: junta a PROVA que a
    maquina ja produziu sozinha, e que quase ninguem vai ler.

      1. O resultado do teste de memoria do Windows, se ele ja rodou algum
         dia. Se rodou e achou erro, o diagnostico esta fechado.
      2. O CODIGO de cada tela azul. Isso e o ouro: 0x1A e 0x4E apontam
         para memoria, 0xD1 e 0x3B apontam para driver. Mesmo sintoma para
         o cliente ("deu tela azul"), orcamento completamente diferente -
         um e peca, o outro formatar resolve.
      3. Pente misturado: marca, modelo ou velocidade diferentes no mesmo
         computador. Funciona na maioria das vezes, e quando nao funciona
         da instabilidade que ninguem acha.
      4. Pressao de memoria agora: se a maquina esta usando disco como
         memoria, ela esta lenta por falta de RAM, nao por sujeira.
      5. Se existe arquivo de despejo (dump) guardado para analisar.

    E, no fim, ele diz SE vale a pena pedir o teste completo - e o laudo
    imprime como fazer. O teste em si nao e disparado aqui: ele reinicia a
    maquina do cliente e deixa ela fora do ar por 20 a 60 minutos. Isso e
    decisao do cliente, nao de um script.

    ------------------------------------------------------------------
    SOMENTE LEITURA. Nao altera nada, nao agenda nada, nao reinicia nada.
    ------------------------------------------------------------------
#>

# --------------------------------------------------------------------------
# Tabela de codigos de tela azul (bugcheck).
#
# "Aponta" e o que este codigo costuma significar na pratica de bancada:
#   MEMORIA  -> suspeita de RAM (ou, as vezes, overclock / XMP instavel)
#   DISCO    -> o Windows nao conseguiu ler o que precisava do disco
#   DRIVER   -> software/driver. Formatar resolve.
#   INDEFINIDO -> pode ser qualquer um; nao serve para decidir sozinho.
#
# "Forca" diz quanto peso dar: um codigo 'forte' ja justifica mandar testar
# a memoria; um 'possivel' sozinho nao justifica - precisa repetir.
# --------------------------------------------------------------------------
$script:Bugchecks = @{
    0x0A  = @{ Nome = 'IRQL_NOT_LESS_OR_EQUAL';               Aponta = 'DRIVER';     Forca = 'possivel' }
    0x19  = @{ Nome = 'BAD_POOL_HEADER';                      Aponta = 'MEMORIA';    Forca = 'possivel' }
    0x1A  = @{ Nome = 'MEMORY_MANAGEMENT';                    Aponta = 'MEMORIA';    Forca = 'forte' }
    0x1E  = @{ Nome = 'KMODE_EXCEPTION_NOT_HANDLED';          Aponta = 'INDEFINIDO'; Forca = 'possivel' }
    0x3B  = @{ Nome = 'SYSTEM_SERVICE_EXCEPTION';             Aponta = 'DRIVER';     Forca = 'possivel' }
    0x4E  = @{ Nome = 'PFN_LIST_CORRUPT';                     Aponta = 'MEMORIA';    Forca = 'forte' }
    0x50  = @{ Nome = 'PAGE_FAULT_IN_NONPAGED_AREA';          Aponta = 'MEMORIA';    Forca = 'possivel' }
    0x7A  = @{ Nome = 'KERNEL_DATA_INPAGE_ERROR';             Aponta = 'DISCO';      Forca = 'forte' }
    0x7B  = @{ Nome = 'INACCESSIBLE_BOOT_DEVICE';             Aponta = 'DISCO';      Forca = 'forte' }
    0x7E  = @{ Nome = 'SYSTEM_THREAD_EXCEPTION_NOT_HANDLED';  Aponta = 'DRIVER';     Forca = 'possivel' }
    0x7F  = @{ Nome = 'UNEXPECTED_KERNEL_MODE_TRAP';          Aponta = 'MEMORIA';    Forca = 'possivel' }
    0x9F  = @{ Nome = 'DRIVER_POWER_STATE_FAILURE';           Aponta = 'DRIVER';     Forca = 'forte' }
    0xC1  = @{ Nome = 'SPECIAL_POOL_DETECTED_MEMORY_CORRUPTION'; Aponta = 'MEMORIA'; Forca = 'possivel' }
    0xC2  = @{ Nome = 'BAD_POOL_CALLER';                      Aponta = 'DRIVER';     Forca = 'possivel' }
    0xC5  = @{ Nome = 'DRIVER_CORRUPTED_EXPOOL';              Aponta = 'MEMORIA';    Forca = 'possivel' }
    0xD1  = @{ Nome = 'DRIVER_IRQL_NOT_LESS_OR_EQUAL';        Aponta = 'DRIVER';     Forca = 'forte' }
    0xEF  = @{ Nome = 'CRITICAL_PROCESS_DIED';                Aponta = 'INDEFINIDO'; Forca = 'possivel' }
    0xF4  = @{ Nome = 'CRITICAL_OBJECT_TERMINATION';          Aponta = 'DISCO';      Forca = 'possivel' }
    0x101 = @{ Nome = 'CLOCK_WATCHDOG_TIMEOUT';               Aponta = 'MEMORIA';    Forca = 'forte' }
    0x116 = @{ Nome = 'VIDEO_TDR_FAILURE';                    Aponta = 'DRIVER';     Forca = 'forte' }
    0x119 = @{ Nome = 'VIDEO_SCHEDULER_INTERNAL_ERROR';       Aponta = 'DRIVER';     Forca = 'possivel' }
    0x124 = @{ Nome = 'WHEA_UNCORRECTABLE_ERROR';             Aponta = 'MEMORIA';    Forca = 'forte' }
    0x12B = @{ Nome = 'FAULTY_HARDWARE_CORRUPTED_PAGE';       Aponta = 'MEMORIA';    Forca = 'forte' }
    0x133 = @{ Nome = 'DPC_WATCHDOG_VIOLATION';               Aponta = 'DRIVER';     Forca = 'forte' }
    0x139 = @{ Nome = 'KERNEL_SECURITY_CHECK_FAILURE';        Aponta = 'INDEFINIDO'; Forca = 'possivel' }
    0x1E7 = @{ Nome = 'MEMORY_CORRUPTION';                    Aponta = 'MEMORIA';    Forca = 'forte' }
}

# --------------------------------------------------------------------------
# Le o codigo de cada tela azul.
#
# O evento 1001 do WER-SystemErrorReporting traz, no param1, o codigo e os
# quatro parametros - exatamente o que apareceria na tela azul. Ler isso do
# log e muito mais confiavel do que abrir o arquivo de despejo, e nao
# depende de ferramenta de depuracao instalada.
# --------------------------------------------------------------------------
function Get-RxBugchecks {
    param([int] $Dias = 90)

    $saida = @()

    $eventos = Get-WinEvent -FilterHashtable @{
        LogName = 'System'; Id = 1001; StartTime = (Get-Date).AddDays(-$Dias)
    } -ErrorAction SilentlyContinue |
        Where-Object { $_.ProviderName -like '*SystemErrorReporting*' -or $_.ProviderName -eq 'BugCheck' }

    foreach ($e in @($eventos)) {
        $texto = $null
        try {
            $dados = ([xml] $e.ToXml()).Event.EventData.Data
            $texto = ($dados | Where-Object { $_.Name -eq 'param1' }).'#text'
            if (-not $texto) { $texto = ($dados | Select-Object -First 1).'#text' }
        } catch { }
        if (-not $texto) { $texto = $e.Message }
        if (-not $texto) { continue }

        if ($texto -notmatch '0x([0-9a-fA-F]+)') { continue }
        $codigo = [Convert]::ToInt64($Matches[1], 16)

        $info = $script:Bugchecks[[int] $codigo]
        if ($info) {
            $nome   = $info.Nome
            $aponta = $info.Aponta
            $forca  = $info.Forca
        } else {
            $nome   = 'codigo nao catalogado'
            $aponta = 'INDEFINIDO'
            $forca  = 'possivel'
        }

        $saida += [pscustomobject]@{
            Quando    = $e.TimeCreated
            Codigo    = ('0x{0:X}' -f $codigo)
            Nome      = $nome
            Aponta    = $aponta
            Forca     = $forca
            Parametros = $texto.Trim()
        }
    }

    return @($saida | Sort-Object Quando -Descending)
}

# --------------------------------------------------------------------------
# O teste de memoria do Windows ja rodou nesta maquina?
#   1101 = rodou e ENCONTROU problema de hardware
#   1201 = rodou e nao encontrou nada
# Se existe um 1101, o diagnostico de memoria esta fechado: e peca.
# --------------------------------------------------------------------------
function Get-RxTesteMemoriaWindows {
    $resultados = @()
    try {
        $eventos = Get-WinEvent -FilterHashtable @{
            LogName = 'System'; ProviderName = 'Microsoft-Windows-MemoryDiagnostics-Results'
        } -MaxEvents 10 -ErrorAction Stop

        foreach ($e in $eventos) {
            $resultados += [pscustomobject]@{
                Quando     = $e.TimeCreated
                Id         = $e.Id
                AchouErro  = ($e.Id -eq 1101)
                Mensagem   = (($e.Message -split "`n")[0]).Trim()
            }
        }
    } catch { }

    return [pscustomobject]@{
        JaRodou    = (@($resultados).Count -gt 0)
        Resultados = @($resultados)
        AchouErro  = (@($resultados | Where-Object { $_.AchouErro }).Count -gt 0)
        UltimoTeste = if (@($resultados).Count -gt 0) { @($resultados)[0].Quando } else { $null }
    }
}

# --------------------------------------------------------------------------
# Pentes: mistura de marca/modelo/velocidade, e espaco para upgrade.
# --------------------------------------------------------------------------
function Get-RxPentesDetalhe {
    $pentes = @(Get-CimInstance Win32_PhysicalMemory -ErrorAction SilentlyContinue)
    $array  = Get-CimInstance Win32_PhysicalMemoryArray -ErrorAction SilentlyContinue | Select-Object -First 1

    # 3 = nenhuma correcao de erro (desktop comum). 5/6 = ECC (servidor).
    $correcao = switch ([int] $array.MemoryErrorCorrection) {
        3 { 'nenhuma (normal em desktop)' }
        4 { 'paridade' }
        5 { 'ECC de 1 bit' }
        6 { 'ECC de varios bits' }
        7 { 'CRC' }
        default { 'desconhecida' }
    }

    $detalhe = @(
        foreach ($p in $pentes) {
            $fabricante = ([string] $p.Manufacturer).Trim()
            # Fabricante as vezes vem como codigo JEDEC ("0x0080") em vez de
            # nome. Nao da para traduzir todos, mas da para avisar que esse
            # pente nao se identifica - util quando se mistura com um que se
            # identifica.
            $anonimo = ($fabricante -match '^0x[0-9A-Fa-f]+$' -or -not $fabricante)

            [pscustomobject]@{
                Slot        = $p.DeviceLocator
                GB          = [math]::Round($p.Capacity / 1GB, 1)
                MHzNominal  = $p.Speed
                MHzReal     = $p.ConfiguredClockSpeed
                Fabricante  = if ($anonimo) { "nao identificado ($fabricante)" } else { $fabricante }
                Modelo      = ([string] $p.PartNumber).Trim()
                NumeroSerie = ([string] $p.SerialNumber).Trim()
                Anonimo     = $anonimo
            }
        }
    )

    $tamanhos    = @($detalhe | ForEach-Object { $_.GB } | Sort-Object -Unique)
    $velocidades = @($detalhe | Where-Object { $_.MHzNominal } | ForEach-Object { $_.MHzNominal } | Sort-Object -Unique)
    $fabricantes = @($detalhe | Where-Object { -not $_.Anonimo } | ForEach-Object { $_.Fabricante } | Sort-Object -Unique)
    $modelos     = @($detalhe | Where-Object { $_.Modelo } | ForEach-Object { $_.Modelo } | Sort-Object -Unique)

    $slotsTotais = if ($array.MemoryDevices) { [int] $array.MemoryDevices } else { $detalhe.Count }

    return [pscustomobject]@{
        Pentes          = $detalhe
        Quantidade      = $detalhe.Count
        SlotsTotais     = $slotsTotais
        SlotsLivres     = [Math]::Max(0, $slotsTotais - $detalhe.Count)
        MaximoGB        = if ($array.MaxCapacityEx) { [math]::Round($array.MaxCapacityEx / 1MB, 0) } else { $null }
        Correcao        = $correcao
        TemEcc          = ([int] $array.MemoryErrorCorrection -in @(5, 6))
        MisturaTamanho  = ($tamanhos.Count -gt 1)
        MisturaVelocidade = ($velocidades.Count -gt 1)
        MisturaMarca    = ($fabricantes.Count -gt 1 -or @($detalhe | Where-Object { $_.Anonimo }).Count -gt 0 -and $fabricantes.Count -ge 1)
        MisturaModelo   = ($modelos.Count -gt 1)
        AbaixoDoNominal = @($detalhe | Where-Object { $_.MHzNominal -and $_.MHzReal -and $_.MHzReal -lt $_.MHzNominal })
    }
}

# --------------------------------------------------------------------------
# Pressao de memoria agora. Usa a classe de desempenho crua do WMI porque o
# Get-Counter depende do nome do contador no idioma do Windows - em maquina
# em portugues, '\Memory\Available MBytes' simplesmente nao existe.
# --------------------------------------------------------------------------
function Get-RxPressaoMemoria {
    $p = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory -ErrorAction SilentlyContinue |
            Select-Object -First 1
    if (-not $p) { return $null }

    $paginacao = @(
        Get-CimInstance Win32_PageFileUsage -ErrorAction SilentlyContinue | ForEach-Object {
            [pscustomobject]@{
                Arquivo  = $_.Name
                AtualMB  = $_.CurrentUsage
                PicoMB   = $_.PeakUsage
                MaximoMB = $_.AllocatedBaseSize
            }
        }
    )

    return [pscustomobject]@{
        DisponivelMB     = $p.AvailableMBytes
        CompromissoPct   = $p.PercentCommittedBytesInUse
        CompromissoGB    = [math]::Round($p.CommittedBytes / 1GB, 1)
        LimiteGB         = [math]::Round($p.CommitLimit / 1GB, 1)
        # Pagina lida do disco por segundo = a maquina buscando no disco o que
        # deveria estar na memoria. E esse numero que o usuario sente como
        # "travando do nada".
        LeiturasDoDisco  = $p.PagesInputPersec
        FalhasPorSegundo = $p.PageFaultsPersec
        Paginacao        = $paginacao
    }
}

# --------------------------------------------------------------------------
function Get-RxDumps {
    $arquivos = @()

    foreach ($caminho in @("$env:SystemRoot\MEMORY.DMP")) {
        $f = Get-Item -LiteralPath $caminho -Force -ErrorAction SilentlyContinue
        if ($f) {
            $arquivos += [pscustomobject]@{
                Arquivo = $f.FullName
                MB      = [math]::Round($f.Length / 1MB, 1)
                Quando  = $f.LastWriteTime
                Tipo    = 'despejo completo'
            }
        }
    }

    $mini = Get-ChildItem "$env:SystemRoot\Minidump" -Filter '*.dmp' -File -ErrorAction SilentlyContinue
    foreach ($f in @($mini)) {
        $arquivos += [pscustomobject]@{
            Arquivo = $f.FullName
            MB      = [math]::Round($f.Length / 1MB, 1)
            Quando  = $f.LastWriteTime
            Tipo    = 'minidespejo'
        }
    }

    return @($arquivos | Sort-Object Quando -Descending)
}

# --------------------------------------------------------------------------
function Get-RxMemoria {
    [CmdletBinding()]
    param([int] $Dias = 90)

    Write-Verbose 'Lendo diagnostico de memoria...'

    return [pscustomobject]@{
        TesteWindows = Get-RxTesteMemoriaWindows
        Bugchecks    = Get-RxBugchecks -Dias $Dias
        Pentes       = Get-RxPentesDetalhe
        Pressao      = Get-RxPressaoMemoria
        Dumps        = Get-RxDumps
        Dias         = $Dias
    }
}

# --------------------------------------------------------------------------
# Instrucoes do teste de verdade, para sair impresso no laudo.
# Nao executa nada - e texto.
# --------------------------------------------------------------------------
function Get-RxComoTestarMemoria {
    return @(
        'COMO FAZER O TESTE DE MEMORIA DE VERDADE',
        '',
        'Precisa reiniciar a maquina: a memoria em uso pelo Windows nao pode',
        'ser testada com ele ligado. Combine com o cliente antes - a maquina',
        'fica fora do ar de 20 a 60 minutos, e em alguns casos mais.',
        '',
        'ESTE LAUDO NAO AGENDOU NADA. O teste e um pedido separado, e existe',
        'uma ferramenta propria para ele no mesmo pendrive:',
        '',
        '  Teste-Memoria.bat   <- clique duplo. Abre um menu, em modo leitura.',
        '',
        'No menu:',
        '  1. "Gerar o termo de autorizacao"  -> imprime o papel para o cliente',
        '     assinar, ja com os codigos de tela azul desta maquina citados.',
        '  2. "Abrir a janela do Windows"     -> o cliente decide se reinicia',
        '     agora ou no proximo boot. E o caminho mais seguro.',
        '  3. "Agendar para o proximo boot"   -> testa quando a maquina ligar',
        '     de novo. Nao reinicia na hora.',
        '  4. Depois que a maquina voltar: "Ler o resultado" grava o anexo do',
        '     laudo com o resultado e o que ele significa para o orcamento.',
        '',
        'ATENCAO COM BITLOCKER: se o disco for criptografado, agendar o teste',
        'pode fazer o Windows pedir a chave de recuperacao de 48 digitos no',
        'proximo boot. Sem a chave o cliente perde o acesso. A ferramenta',
        'BLOQUEIA o agendamento nesse caso - use a janela do Windows ou o',
        'MemTest86, que nao mexem na inicializacao.',
        '',
        'Alternativa manual, sem a ferramenta:',
        '  Tecla Windows, digite mdsched, escolha "Reiniciar agora e procurar',
        '  problemas". O resultado volta numa notificacao ao entrar no Windows.',
        '',
        'MemTest86 (mais rigoroso, acha o que o mdsched nao acha):',
        '  1. Baixe o MemTest86 e grave num pendrive (ele tem gravador proprio)',
        '  2. Ligue a maquina pelo pendrive',
        '  3. Deixe rodar NO MINIMO 2 passes completos. Defeito intermitente',
        '     costuma aparecer so no segundo ou terceiro passe - um passe',
        '     limpo nao prova que a memoria esta boa.',
        '',
        'Com mais de um pente, se der erro: teste um pente por vez, no mesmo',
        'slot. E assim que se descobre se o problema e o pente ou o slot da',
        'placa - e isso muda o orcamento (pente e barato, placa nao).'
    )
}

Export-ModuleMember -Function Get-RxMemoria, Get-RxBugchecks, Get-RxTesteMemoriaWindows,
                              Get-RxPentesDetalhe, Get-RxPressaoMemoria, Get-RxDumps,
                              Get-RxComoTestarMemoria
