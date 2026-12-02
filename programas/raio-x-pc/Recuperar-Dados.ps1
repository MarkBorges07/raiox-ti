#Requires -Version 5.1
<#
.SYNOPSIS
    Recuperação de arquivos apagados - ferramenta separada, serviço à parte.

.DESCRIPTION
    Começa pela pergunta que decide tudo: DÁ para recuperar nesta máquina?
    Responder isso em 10 segundos evita varredura de 6 horas que não vai
    achar nada - e evita prometer ao cliente o que não existe.

    A ordem certa de trabalho, e é a ordem deste menu:

      1. AVALIAR    descobre se o disco é SSD com TRIM (caso perdido) ou
                    disco mecânico (caso bom). Só leitura, 10 segundos.
      2. LIXEIRA    o lugar mais esquecido, e o único que devolve o arquivo
                    com NOME e PASTA originais. Tente sempre primeiro.
      3. VARRER     varredura byte a byte do disco procurando assinatura de
                    arquivo. Acha o conteúdo, perde o nome. É o trabalho
                    pesado, e só vale se a avaliação deu esperança.

    ------------------------------------------------------------------
    A ORIGEM É SEMPRE ABERTA SOMENTE PARA LEITURA.
    Nada é gravado no disco do cliente, em nenhum modo. Os arquivos
    recuperados vão obrigatoriamente para OUTRO disco físico - o
    programa se recusa a gravar no mesmo disco de onde está lendo.
    ------------------------------------------------------------------

.PARAMETER Avaliar
    (PADRÃO) Diz se vale tentar, por disco. Só leitura.

.PARAMETER Lixeira
    Lista o que está na Lixeira, com nome e caminho originais.

.PARAMETER RestaurarLixeira
    Copia os itens da Lixeira para -Destino, recriando as pastas.

.PARAMETER Varrer
    Varredura por assinatura. Exige -Origem e -Destino.

.PARAMETER Origem
    O que varrer. Três formas:
      \\.\PhysicalDrive1   o disco inteiro, inclusive espaço não alocado
      \\.\D:               só uma partição
      C:\caminho\imagem.dd um arquivo de imagem feito antes

.PARAMETER Destino
    Pasta onde gravar o que for recuperado. TEM que ser em outro disco.

.PARAMETER Tipos
    Limita os tipos procurados, por extensão: -Tipos jpg,pdf,docx
    Varredura focada é muito mais rápida que varrer tudo.

.PARAMETER MaxArquivos
    Para depois de recuperar esta quantidade. Útil para testar antes de
    rodar a varredura inteira.

.PARAMETER LimiteGB
    Varre só os primeiros N GB. Útil para amostragem.

.PARAMETER Termo
    Gera o termo de expectativa para o cliente assinar. Protege os dois:
    recuperação é serviço SEM GARANTIA por natureza.

.PARAMETER Assinaturas
    Mostra os tipos de arquivo que este programa sabe reconhecer.

.EXAMPLE
    .\Recuperar-Dados.ps1
    Avalia a chance de recuperação em cada disco. Não altera nada.

.EXAMPLE
    .\Recuperar-Dados.ps1 -Lixeira
    Mostra o que ainda está na Lixeira, com os nomes originais.

.EXAMPLE
    .\Recuperar-Dados.ps1 -Varrer -Origem \\.\D: -Destino E:\Recuperado -Tipos jpg,png
    Varre a partição D: procurando só fotos, gravando no disco E:.
#>
[CmdletBinding()]
param(
    [switch] $Avaliar,
    [switch] $Lixeira,
    [switch] $RestaurarLixeira,
    [switch] $Varrer,
    [switch] $Termo,
    [switch] $Assinaturas,
    [switch] $Menu,
    [string] $Origem = '',
    [string] $Destino = '',
    [string[]] $Tipos = @(),
    [int]    $MaxArquivos = 0,
    [double] $LimiteGB = 0,
    [string] $Cliente = '',
    [string] $Tecnico = ''
)

$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

Import-Module (Join-Path $PSScriptRoot 'Modulos\RaioX.Coleta.psm1')      -Force
Import-Module (Join-Path $PSScriptRoot 'Modulos\RaioX.Recuperacao.psm1') -Force

function Escrever { param([string] $T, [string] $C = 'Gray') Write-Host $T -ForegroundColor $C }

function Cabecalho {
    Write-Host ''
    Escrever '  RECUPERACAO DE ARQUIVOS APAGADOS' 'White'
    Escrever '  a origem e sempre aberta SOMENTE PARA LEITURA' 'DarkGray'
    Write-Host ''
}

function Exigir-Admin {
    if (Test-RxAdmin) { return $true }
    Escrever '  PRECISO DE ADMINISTRADOR para ler o disco direto.' 'Red'
    Escrever '  Feche, botao direito no Recuperar-Dados.bat, "Executar como administrador".' 'Yellow'
    Write-Host ''
    return $false
}

function Confirmar {
    param([string] $Palavra, [string[]] $OQue)
    Write-Host ''
    Escrever '  O QUE VAI ACONTECER:' 'Yellow'
    foreach ($l in $OQue) { Escrever "    $l" 'Yellow' }
    Write-Host ''
    Escrever "  Para confirmar, digite exatamente:  $Palavra" 'White'
    if ((Read-Host '  Digite aqui') -ne $Palavra) {
        Write-Host ''; Escrever '  Cancelado. Nada foi feito.' 'Green'; return $false
    }
    return $true
}

# ==========================================================================
function Modo-Avaliar {
    Cabecalho
    Escrever '  Esta e a primeira coisa a fazer, antes de prometer qualquer coisa.' 'DarkGray'
    Write-Host ''

    $a = Get-RxAvaliacaoRecuperacao

    $trim = switch ($a.TrimLigado) {
        $true  { 'LIGADO' }
        $false { 'desligado' }
        default { 'nao foi possivel ler' }
    }
    $corTrim = if ($a.TrimLigado -eq $true) { 'Red' } elseif ($a.TrimLigado -eq $false) { 'Green' } else { 'Yellow' }
    Escrever "  TRIM do Windows: $trim" $corTrim
    if ($a.TrimLigado -eq $true) {
        Escrever '    O TRIM faz o SSD limpar sozinho os blocos apagados. Em SSD, isso' 'DarkGray'
        Escrever '    destroi o dado em minutos. Em disco mecanico, o TRIM nao se aplica.' 'DarkGray'
    }
    Write-Host ''

    if (@($a.Discos).Count -eq 0) {
        Escrever '  Nao consegui listar os discos. Rode como administrador.' 'Yellow'
        Write-Host ''
        return
    }

    foreach ($d in $a.Discos) {
        $cor = switch ($d.Chance) {
            'BOA'        { 'Green' }
            'MÉDIA'      { 'Yellow' }
            'QUASE NULA' { 'Red' }
            default      { 'Yellow' }
        }

        Escrever ('  ' + ('-' * 68)) 'DarkGray'
        Escrever ("  DISCO {0}: {1}" -f $d.Numero, $d.Nome) 'White'
        Escrever ("    tipo: {0} | barramento: {1} | {2} GB | saude: {3}" -f $d.Midia, $d.Barramento, $d.TamanhoGB, $d.Saude) 'DarkGray'
        foreach ($v in @($d.Volumes)) {
            Escrever ("    {0}: {1}  {2} GB total, {3} GB livres ({4}%)" -f $v.Letra, $v.Sistema, $v.TotalGB, $v.LivreGB, $v.LivrePct) 'DarkGray'
        }
        Write-Host ''
        Escrever ("    CHANCE DE RECUPERAR: {0}" -f $d.Chance) $cor
        Write-Host ''
        Escrever "    Por que: $($d.Porque)" 'Gray'
        Write-Host ''
        Escrever "    O que prometer: $($d.Prometer)" 'Cyan'
        Write-Host ''
    }

    # A Lixeira entra na avaliacao porque e o caminho mais rapido e o de
    # maior taxa de sucesso - e muita gente parte direto para a varredura.
    $lix = @(Get-RxLixeira)
    Escrever ('  ' + ('-' * 68)) 'DarkGray'
    if ($lix.Count -gt 0) {
        $mb = [math]::Round((($lix | Measure-Object -Property MB -Sum).Sum), 1)
        Escrever ("  TENTE A LIXEIRA PRIMEIRO: ha {0} item(ns) la, somando {1:N1} MB." -f $lix.Count, $mb) 'Green'
        Escrever '  E o unico caminho que devolve o arquivo com nome e pasta originais.' 'Green'
        Escrever '  Veja com:  .\Recuperar-Dados.ps1 -Lixeira' 'White'
    } else {
        Escrever '  Lixeira vazia (ou sem permissao para ler). Nao ha o caminho facil aqui.' 'DarkGray'
    }
    Write-Host ''
}

# ==========================================================================
function Modo-Lixeira {
    Cabecalho
    $itens = @(Get-RxLixeira)

    if ($itens.Count -eq 0) {
        Escrever '  A Lixeira esta vazia, ou nao tenho permissao para ler.' 'Yellow'
        Escrever '  Rode como administrador para ver a lixeira de todos os usuarios.' 'DarkGray'
        Write-Host ''
        return
    }

    $mb = [math]::Round((($itens | Measure-Object -Property MB -Sum).Sum), 1)
    Escrever ("  {0} item(ns) na Lixeira, somando {1:N1} MB." -f $itens.Count, $mb) 'Green'
    Escrever '  Estes voltam com o NOME e a PASTA originais.' 'Green'
    Write-Host ''

    $itens | Select-Object -First 60 |
        Format-Table @{n='Apagado em'; e={$_.Apagado.ToString('dd/MM/yyyy HH:mm')}},
                     @{n='MB'; e={$_.MB}},
                     @{n='Dono'; e={$_.Dono}},
                     @{n='Arquivo original'; e={$_.CaminhoOriginal}} -AutoSize |
        Out-String -Width 200 | Write-Host

    if ($itens.Count -gt 60) { Escrever "  ... e mais $($itens.Count - 60) item(ns)." 'DarkGray' }

    $semConteudo = @($itens | Where-Object { -not $_.ConteudoExiste })
    if ($semConteudo.Count -gt 0) {
        Escrever "  $($semConteudo.Count) item(ns) tem o registro mas o conteudo ja se foi." 'Yellow'
    }

    Write-Host ''
    Escrever '  Para recuperar tudo isso para um HD externo:' 'White'
    Escrever '    .\Recuperar-Dados.ps1 -RestaurarLixeira -Destino E:\Recuperado' 'White'
    Write-Host ''
}

# ==========================================================================
function Modo-RestaurarLixeira {
    Cabecalho

    if (-not $Destino) {
        Escrever '  Falta dizer para onde. Use -Destino E:\Recuperado' 'Red'
        Write-Host ''
        return
    }

    $itens = @(Get-RxLixeira)
    if ($itens.Count -eq 0) {
        Escrever '  Nada na Lixeira para restaurar.' 'Yellow'; Write-Host ''; return
    }

    $mb = [math]::Round((($itens | Measure-Object -Property MB -Sum).Sum), 1)

    if (-not (Confirmar -Palavra 'RESTAURAR' -OQue @(
        ("Vou COPIAR {0} item(ns) da Lixeira ({1:N1} MB) para:" -f $itens.Count, $mb),
        "  $Destino",
        '',
        'A Lixeira NAO e esvaziada: e copia, nao movimentacao. Se algo der',
        'errado, os arquivos continuam la.',
        '',
        'As pastas originais sao recriadas no destino, para o cliente',
        'reconhecer o que e cada coisa.'
    ))) { return }

    Write-Host ''
    Escrever '  Copiando...' 'Cyan'
    $r = Restore-RxLixeira -Itens $itens -Destino $Destino

    Write-Host ''
    Escrever "  $($r.Copiados) item(ns) copiado(s) para $Destino" 'Green'
    if ($r.Falhas.Count -gt 0) {
        Escrever "  $($r.Falhas.Count) falha(s):" 'Yellow'
        $r.Falhas | Select-Object -First 10 | ForEach-Object { Escrever "    $_" 'DarkGray' }
    }
    Write-Host ''
}

# ==========================================================================
function Modo-Varrer {
    Cabecalho
    if (-not (Exigir-Admin)) { return }

    if (-not $Origem -or -not $Destino) {
        Escrever '  Faltam a origem e o destino.' 'Red'
        Write-Host ''
        Escrever '  Exemplos:' 'White'
        Escrever '    .\Recuperar-Dados.ps1 -Varrer -Origem \\.\PhysicalDrive1 -Destino E:\Recuperado'
        Escrever '    .\Recuperar-Dados.ps1 -Varrer -Origem \\.\D: -Destino E:\Recuperado -Tipos jpg,png'
        Write-Host ''
        Escrever '  Para ver os discos disponiveis:  .\Recuperar-Dados.ps1 -Avaliar' 'DarkGray'
        Write-Host ''
        return
    }

    # ------------------------------------------------------------------
    # A trava mais importante: nunca gravar no disco de onde se le.
    # ------------------------------------------------------------------
    $seg = Test-RxDestinoSeguro -Origem $Origem -Destino $Destino
    Write-Host ''
    if ($seg.Seguro -eq $false) {
        Escrever '  BLOQUEADO - DESTINO NO MESMO DISCO DA ORIGEM' 'Red'
        Write-Host ''
        Escrever "  $($seg.Motivo)" 'Yellow'
        Write-Host ''
        Escrever '  Ligue um HD externo ou pendrive e aponte o destino para la.' 'Cyan'
        Write-Host ''
        return
    } elseif ($null -eq $seg.Seguro) {
        Escrever "  ATENCAO: $($seg.Motivo)" 'Yellow'
    } else {
        Escrever "  $($seg.Motivo)" 'DarkGray'
    }

    $assin = Get-RxAssinaturas
    if ($Tipos.Count -gt 0) {
        $assin = @($assin | Where-Object { $_.Ext -in $Tipos })
        if ($assin.Count -eq 0) {
            Escrever "  Nenhum tipo conhecido entre: $($Tipos -join ', ')" 'Red'
            Escrever '  Veja a lista com:  .\Recuperar-Dados.ps1 -Assinaturas' 'DarkGray'
            Write-Host ''
            return
        }
    }

    $limite = if ($LimiteGB -gt 0) { [long]($LimiteGB * 1GB) } else { 0 }

    $oQue = @(
        "Vou LER o disco de origem byte a byte, do inicio ao fim:",
        "  origem : $Origem",
        "  destino: $Destino",
        '',
        "Tipos procurados: $(($assin | ForEach-Object { $_.Ext } | Sort-Object -Unique) -join ', ')"
    )
    if ($limite -gt 0)      { $oQue += "Limitado aos primeiros $LimiteGB GB." }
    if ($MaxArquivos -gt 0) { $oQue += "Para depois de $MaxArquivos arquivo(s)." }
    $oQue += @(
        '',
        'A ORIGEM NAO E ALTERADA: ela e aberta somente para leitura.',
        'O destino recebe os arquivos recuperados, organizados por tipo.',
        '',
        'Isto E DEMORADO. Disco de 1 TB pode levar horas. Para interromper,',
        'Ctrl+C - o que ja foi recuperado continua no destino.'
    )

    if (-not (Confirmar -Palavra 'VARRER' -OQue $oQue)) { return }

    Write-Host ''
    Escrever '  Varrendo. Cada ponto e um bloco lido.' 'Cyan'
    Write-Host ''

    $ultimo = Get-Date
    $prog = {
        param($res, $pos, $mbs)
        if (((Get-Date) - $script:ultimoAviso).TotalSeconds -ge 3) {
            $script:ultimoAviso = Get-Date
            Write-Host ("`r    {0,8} GB lidos | {1,5} MB/s | {2,5} gravados | {3,5} duplicados | {4,6} descartados   " -f `
                [math]::Round($res.BytesLidos / 1GB, 2), $mbs, $res.Gravados, $res.Duplicados, $res.Descartados) -NoNewline -ForegroundColor Cyan
        }
    }
    $script:ultimoAviso = Get-Date

    $inicio = Get-Date
    try {
        $r = Invoke-RxCarving -Origem $Origem -Destino $Destino -Assinaturas $assin `
                -LimiteBytes $limite -MaxArquivos $MaxArquivos -Progresso $prog
    } catch {
        Write-Host ''
        Escrever "  Falhou: $($_.Exception.Message)" 'Red'
        Write-Host ''
        return
    }

    $seg = [math]::Round(((Get-Date) - $inicio).TotalMinutes, 1)

    Write-Host ''
    Write-Host ''
    Escrever '  TERMINOU' 'Green'
    Escrever ("    lidos        : {0} GB em {1} minutos" -f [math]::Round($r.BytesLidos / 1GB, 2), $seg) 'Gray'
    Escrever ("    RECUPERADOS  : {0} arquivo(s)" -f $r.Gravados) 'Green'
    Escrever ("    duplicados   : {0} (mesmo conteudo achado mais de uma vez)" -f $r.Duplicados) 'DarkGray'
    Escrever ("    descartados  : {0} (falso positivo barrado)" -f $r.Descartados) 'DarkGray'
    Escrever ("    sem fim exato: {0} (podem abrir com defeito)" -f $r.Truncados) 'DarkGray'
    if ($r.Erros.Count -gt 0) {
        Escrever ("    erros        : {0}" -f $r.Erros.Count) 'Yellow'
        $r.Erros | Select-Object -First 5 | ForEach-Object { Escrever "      $_" 'DarkGray' }
    }

    if ($r.PorTipo.Count -gt 0) {
        Write-Host ''
        Escrever '  POR TIPO' 'White'
        $r.PorTipo.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object {
            Escrever ("    {0,-6} {1,6} arquivo(s)" -f $_.Key, $_.Value) 'Gray'
        }
    }

    Write-Host ''
    Escrever "  Tudo em: $Destino" 'White'
    Escrever "  O indice com a origem de cada arquivo: $Destino\_indice-recuperados.csv" 'DarkGray'
    Write-Host ''
    Escrever '  ATENCAO AO ENTREGAR: os arquivos estao com nome sequencial, nao com o' 'Yellow'
    Escrever '  nome original - essa informacao mora no indice do sistema de arquivos,' 'Yellow'
    Escrever '  que a formatacao apaga primeiro. Combine com o cliente que ele vai ter' 'Yellow'
    Escrever '  que abrir e identificar. Em foto isso e rapido; em documento, nao.' 'Yellow'
    Write-Host ''
}

# ==========================================================================
function Modo-Assinaturas {
    Cabecalho
    Escrever '  Tipos de arquivo que este programa sabe reconhecer nos bytes do disco:' 'White'
    Write-Host ''
    Get-RxAssinaturas |
        Select-Object @{n='Ext'; e={$_.Ext}},
                      @{n='Tipo'; e={$_.Nome}},
                      @{n='Acha o fim?'; e={ switch ($_.Modo) {
                            'rodape' { 'sim, pela marca de fim' }
                            'riff'   { 'sim, tamanho declarado' }
                            'mp4'    { 'parcial' }
                            default  { 'NAO - grava ate o limite' } } }},
                      @{n='Limite'; e={ "$([math]::Round($_.Max/1MB)) MB" }} |
        Format-Table -AutoSize | Out-String -Width 160 | Write-Host

    Escrever '  "Acha o fim? NAO" significa que o arquivo sai maior que o original.' 'DarkGray'
    Escrever '  Normalmente abre do mesmo jeito, mas pode ter lixo no fim.' 'DarkGray'
    Write-Host ''
    Escrever '  Para varrer so um tipo (muito mais rapido):' 'White'
    Escrever '    .\Recuperar-Dados.ps1 -Varrer -Origem \\.\D: -Destino E:\Rec -Tipos jpg' 'White'
    Write-Host ''
}

# ==========================================================================
function Modo-Termo {
    Cabecalho

    $a = Get-RxAvaliacaoRecuperacao
    $lix = @(Get-RxLixeira)

    $t = @()
    $t += ('=' * 78)
    $t += '  TERMO DE SERVICO - RECUPERACAO DE DADOS'
    $t += ('=' * 78)
    $t += ''
    $t += ("  Cliente : {0}" -f $(if ($Cliente) { $Cliente } else { '__________________________________' }))
    $t += ("  Tecnico : {0}" -f $(if ($Tecnico) { $Tecnico } else { '__________________________________' }))
    $t += ("  Maquina : {0}" -f $env:COMPUTERNAME)
    $t += ("  Data    : {0}" -f (Get-Date -Format 'dd/MM/yyyy'))
    $t += ''
    $t += '  O QUE O CLIENTE PRECISA ENTENDER ANTES'
    $t += ('  ' + ('-' * 74))
    $t += '    Recuperacao de dados NAO TEM GARANTIA. Nao e falta de competencia'
    $t += '    nem de ferramenta: depende de o dado ainda existir fisicamente no'
    $t += '    disco. Apagar nao limpa o arquivo - so marca o espaco como livre.'
    $t += '    Se o Windows ja gravou algo em cima, aquele arquivo deixou de'
    $t += '    existir e nenhum programa no mundo o traz de volta.'
    $t += ''
    $t += '  O QUE FOI MEDIDO NESTA MAQUINA'
    $t += ('  ' + ('-' * 74))

    $trim = switch ($a.TrimLigado) { $true { 'LIGADO' } $false { 'desligado' } default { 'nao identificado' } }
    $t += "    TRIM do Windows: $trim"
    foreach ($d in @($a.Discos)) {
        $t += ""
        $t += ("    Disco {0}: {1}" -f $d.Numero, $d.Nome)
        $t += ("      tipo: {0} | {1} GB" -f $d.Midia, $d.TamanhoGB)
        $t += ("      CHANCE DE RECUPERAR: {0}" -f $d.Chance)
        foreach ($linha in ($d.Porque -split '(?<=\.) ')) {
            if ($linha.Trim()) { $t += "      $($linha.Trim())" }
        }
    }

    $t += ''
    $t += '  O QUE PODE SER ENTREGUE'
    $t += ('  ' + ('-' * 74))
    if ($lix.Count -gt 0) {
        $t += "    1. Lixeira: $($lix.Count) item(ns) ainda recuperavel(is) COM o nome e a"
        $t += '       pasta originais. E o caminho de maior chance.'
    } else {
        $t += '    1. Lixeira: vazia. O caminho facil nao esta disponivel.'
    }
    $t += '    2. Varredura por assinatura: procura o conteudo dos arquivos nos'
    $t += '       bytes do disco. O que volta e o CONTEUDO, mas:'
    $t += ''
    $t += '       - SEM o nome original e SEM a pasta de origem. Os arquivos saem'
    $t += '         numerados, e o cliente tera que abrir para identificar.'
    $t += '       - parte pode sair incompleta ou nao abrir, se o arquivo estava'
    $t += '         em pedacos espalhados pelo disco.'
    $t += '       - arquivo que ja foi sobrescrito NAO aparece de forma alguma.'
    $t += ''
    $t += '  ANTES DE QUALQUER COISA, DESLIGUE A MAQUINA'
    $t += ('  ' + ('-' * 74))
    $t += '    Cada minuto com a maquina ligada o Windows grava log, cache e'
    $t += '    atualizacao - e pode gravar exatamente em cima do que se procura.'
    $t += '    Usar a maquina depois do acidente e o que mais destroi a chance de'
    $t += '    recuperacao. Se o arquivo importa, desligue e traga assim.'
    $t += ''
    $t += '  COMO O SERVICO E COBRADO'
    $t += ('  ' + ('-' * 74))
    $t += '    [ ] Avaliacao / tentativa .......................... R$ ___________'
    $t += '        Cobrada pelo tempo de trabalho, com ou sem resultado.'
    $t += '    [ ] Recuperacao bem-sucedida (valor adicional) ..... R$ ___________'
    $t += '    [ ] Midia de destino (HD externo / pendrive) ....... R$ ___________'
    $t += ''
    $t += '    Prazo estimado: ______ hora(s). Varredura de disco grande leva'
    $t += '    horas e a maquina fica ocupada nesse tempo.'
    $t += ''
    $t += '  DECLARACAO DO CLIENTE'
    $t += ('  ' + ('-' * 74))
    $t += '    Declaro que fui informado de que a recuperacao de dados NAO TEM'
    $t += '    GARANTIA DE RESULTADO, que entendi os limites explicados acima, e'
    $t += '    que autorizo o servico ciente de que o valor da avaliacao e devido'
    $t += '    mesmo que nenhum arquivo seja recuperado.'
    $t += ''
    $t += '    Nome      : ______________________________________________'
    $t += ''
    $t += '    Assinatura: ______________________________________________'
    $t += ''
    $t += '    Data: ______/______/__________'
    $t += ''
    $t += ('=' * 78)

    $pasta = Join-Path $PSScriptRoot 'Relatorios'
    $destino = Join-Path $pasta ('{0}-{1}' -f $env:COMPUTERNAME, (Get-Date -Format 'yyyy-MM-dd-HHmm'))
    if (-not (Test-Path $destino)) { New-Item -ItemType Directory -Path $destino -Force | Out-Null }

    $arq = Join-Path $destino 'termo-recuperacao-dados.txt'
    ($t -join "`r`n") | Out-File -FilePath $arq -Encoding utf8 -Force

    Escrever '  Termo gerado, ja com a medicao desta maquina dentro.' 'Green'
    Escrever "  $arq" 'White'
    Write-Host ''
}

# ==========================================================================
function Modo-Menu {
    Cabecalho
    Escrever '  O que voce quer fazer?' 'White'
    Write-Host ''
    Escrever '    1  AVALIAR - da para recuperar nesta maquina? (comece aqui)'
    Escrever '    2  Ver o que esta na Lixeira (volta com nome original)'
    Escrever '    3  Recuperar a Lixeira para um HD externo'
    Escrever '    4  Gerar o termo de servico para o cliente assinar'
    Escrever '    5  Ver os tipos de arquivo que eu sei reconhecer'
    Escrever '    6  VARREDURA completa do disco (demorado)'
    Escrever '    0  Sair'
    Write-Host ''
    $op = Read-Host '  Numero'

    switch ($op) {
        '1' { Modo-Avaliar }
        '2' { Modo-Lixeira }
        '3' {
            if (-not $Destino) {
                Write-Host ''
                Escrever '  Para onde copiar? Ligue o HD externo e informe a pasta.' 'White'
                Escrever '  Exemplo: E:\Recuperado' 'DarkGray'
                $script:Destino = Read-Host '  Pasta de destino'
            }
            Modo-RestaurarLixeira
        }
        '4' { Modo-Termo }
        '5' { Modo-Assinaturas }
        '6' {
            Write-Host ''
            Escrever '  A varredura precisa de origem e destino, e destino em OUTRO disco.' 'Yellow'
            Escrever '  Rode a opcao 1 primeiro para ver os discos. Depois use:' 'White'
            Escrever '    .\Recuperar-Dados.ps1 -Varrer -Origem \\.\PhysicalDrive1 -Destino E:\Rec' 'White'
            Write-Host ''
            Escrever '  Faco assim de proposito: varredura e demorada e precisa dos dois' 'DarkGray'
            Escrever '  caminhos certos. Digitar no menu aumenta a chance de erro.' 'DarkGray'
            Write-Host ''
        }
        '0' { Escrever '  Saindo.' 'DarkGray' }
        default { Escrever '  Opcao invalida. Nada foi feito.' 'Yellow' }
    }
}

# ==========================================================================
if     ($Menu)              { Modo-Menu }
elseif ($Varrer)            { Modo-Varrer }
elseif ($RestaurarLixeira)  { Modo-RestaurarLixeira }
elseif ($Lixeira)           { Modo-Lixeira }
elseif ($Termo)             { Modo-Termo }
elseif ($Assinaturas)       { Modo-Assinaturas }
else                        { Modo-Avaliar }

exit 0
