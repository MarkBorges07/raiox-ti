#Requires -Version 5.1
<#
.SYNOPSIS
    Teste de memoria RAM - ferramenta separada, so quando o cliente autorizar.

.DESCRIPTION
    Esta e a UNICA parte do Raio-X que mexe na maquina do cliente, e por isso
    ela e um programa separado: ninguem dispara por engano junto com a analise.

    Por que nao esta junto com o Raio-X:
      - o teste exige REINICIAR a maquina (memoria em uso pelo Windows nao
        pode ser testada);
      - a maquina fica fora do ar de 20 a 60 minutos, as vezes mais;
      - em maquina com BitLocker, mexer na inicializacao pode fazer o Windows
        pedir a chave de recuperacao de 48 digitos no proximo boot. Sem a
        chave, o cliente perde o acesso ao disco. Isso nao pode acontecer
        por acidente.

    Nada aqui roda sozinho. Cada acao que muda algo pede confirmacao digitada,
    e o modo padrao e somente leitura.

.PARAMETER Status
    (PADRAO) So mostra a situacao: se ja existe teste agendado, se a memoria
    ja foi testada antes, se tem BitLocker. NAO ALTERA NADA.

.PARAMETER Abrir
    Abre a janela de teste de memoria do proprio Windows e deixa a escolha
    para quem esta na frente da maquina. Este script nao clica em nada.
    E o caminho mais seguro: nao mexe na inicializacao.

.PARAMETER AgendarProximoBoot
    Agenda o teste para a PROXIMA vez que a maquina ligar, e nao reinicia
    agora. Serve para combinar com o cliente: "pode desligar no fim do dia,
    ele testa sozinho". Altera a inicializacao (bcdedit) - pede confirmacao.

.PARAMETER Cancelar
    Desfaz o agendamento feito acima.

.PARAMETER Resultado
    Le o resultado do ultimo teste no log de eventos e grava um anexo em
    Relatorios\. Rode isto depois que a maquina voltar do teste.

.PARAMETER Termo
    Gera o termo de autorizacao para o cliente assinar antes do teste.

.PARAMETER Instrucoes
    Mostra o passo a passo, incluindo o MemTest86. Nao altera nada.

.PARAMETER Simular
    Mostra exatamente o comando que seria executado, sem executar.
    Use para conferir antes de fazer de verdade.

.PARAMETER ConfirmoRiscoBitLocker
    Necessario para agendar em maquina com BitLocker ligado. Use somente
    depois de confirmar com o cliente que ele TEM a chave de recuperacao.

.EXAMPLE
    .\Testar-Memoria.ps1
    Mostra a situacao da memoria desta maquina. Nao altera nada.

.EXAMPLE
    .\Testar-Memoria.ps1 -Abrir
    Abre a janela do Windows para o cliente decidir se reinicia agora.

.EXAMPLE
    .\Testar-Memoria.ps1 -AgendarProximoBoot -Simular
    Mostra o que seria feito, sem fazer.

.EXAMPLE
    .\Testar-Memoria.ps1 -Resultado -Cliente "Maria Souza"
    Le o resultado do teste e grava o anexo do laudo.
#>
[CmdletBinding()]
param(
    [switch] $Status,
    [switch] $Abrir,
    [switch] $AgendarProximoBoot,
    [switch] $Cancelar,
    [switch] $Resultado,
    [switch] $Termo,
    [switch] $Instrucoes,
    [switch] $Menu,
    [switch] $Simular,
    [switch] $ConfirmoRiscoBitLocker,
    [string] $Cliente = '',
    [string] $Tecnico = '',
    [string] $Pasta   = ''
)

$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

Import-Module (Join-Path $PSScriptRoot 'Modulos\RaioX.Coleta.psm1')  -Force
Import-Module (Join-Path $PSScriptRoot 'Modulos\RaioX.Memoria.psm1') -Force

# {memdiag} e o identificador fixo do teste de memoria no gerenciador de
# inicializacao do Windows. Nao muda de maquina para maquina.
$script:IdMemdiag = '{memdiag}'

# ==========================================================================
function Escrever { param([string] $Texto, [string] $Cor = 'Gray') Write-Host $Texto -ForegroundColor $Cor }

function Cabecalho {
    Write-Host ''
    Escrever '  TESTE DE MEMORIA RAM' 'White'
    Escrever '  ferramenta separada - roda so quando o cliente autorizar' 'DarkGray'
    Write-Host ''
}

function Exigir-Admin {
    if (Test-RxAdmin) { return $true }
    Escrever '  PRECISO DE ADMINISTRADOR.' 'Red'
    Escrever '  Feche, clique com o botao direito no Teste-Memoria.bat e escolha' 'Yellow'
    Escrever '  "Executar como administrador".' 'Yellow'
    Write-Host ''
    return $false
}

# --------------------------------------------------------------------------
# Le o estado do BitLocker. Precisa de administrador.
# Devolve: 'ligado' | 'desligado' | 'desconhecido'
# --------------------------------------------------------------------------
function Get-EstadoBitLocker {
    $sistema = $env:SystemDrive

    try {
        $vol = Get-BitLockerVolume -MountPoint $sistema -ErrorAction Stop
        if ($vol.ProtectionStatus -eq 'On' -or $vol.ProtectionStatus -eq 1) { return 'ligado' }
        return 'desligado'
    } catch { }

    # Sem o modulo do BitLocker (edicao Home, por exemplo), tenta a
    # ferramenta de linha de comando.
    try {
        $saida = (& manage-bde -status $sistema 2>&1) -join "`n"
        if ($saida -match 'Acesso negado|Access is denied') { return 'desconhecido' }
        if ($saida -match 'Protection On|Prote(c|ç)(a|ã)o ativada|Prote(c|ç)(a|ã)o:\s*Ativada') { return 'ligado' }
        if ($saida -match 'Protection Off|Prote(c|ç)(a|ã)o desativada') { return 'desligado' }
        if ($saida -match 'Totalmente Descriptografado|Fully Decrypted') { return 'desligado' }
    } catch { }

    return 'desconhecido'
}

# --------------------------------------------------------------------------
function Get-TesteAgendado {
    try {
        $saida = (& bcdedit /enum $script:IdMemdiag 2>&1) -join "`n"
        if ($saida -match 'Acesso negado|Access is denied') { return 'sem permissao' }

        $mgr = (& bcdedit /enum '{bootmgr}' 2>&1) -join "`n"
        if ($mgr -match '(?im)^bootsequence.*memdiag' -or $mgr -match '(?im)^bootsequence\s+\{b2721d73') { return 'agendado' }
        return 'nao agendado'
    } catch {
        return 'desconhecido'
    }
}

# --------------------------------------------------------------------------
function Confirmar {
    param([string] $Palavra, [string] $OQueVaiAcontecer)

    Write-Host ''
    Escrever '  O QUE VAI ACONTECER:' 'Yellow'
    foreach ($linha in ($OQueVaiAcontecer -split "`n")) { Escrever "    $linha" 'Yellow' }
    Write-Host ''
    Escrever "  Para confirmar, digite exatamente:  $Palavra" 'White'
    $digitado = Read-Host '  Digite aqui'
    if ($digitado -ne $Palavra) {
        Write-Host ''
        Escrever '  Cancelado. Nada foi alterado.' 'Green'
        return $false
    }
    return $true
}

# ==========================================================================
function Mostrar-Status {
    Cabecalho

    $m = Get-RxMemoria
    $p = $m.Pentes

    Escrever '  MEMORIA INSTALADA' 'White'
    Escrever ("    {0} pente(s), {1} de {2} slot(s) ocupado(s), placa aceita ate {3} GB" -f `
        $p.Quantidade, $p.Quantidade, $p.SlotsTotais, $p.MaximoGB)
    foreach ($pente in @($p.Pentes)) {
        Escrever ("    {0,-28} {1,5} GB  {2,5} MHz  {3}" -f $pente.Slot, $pente.GB, $pente.MHzNominal, $pente.Fabricante) 'DarkGray'
    }

    Write-Host ''
    Escrever '  JA FOI TESTADA?' 'White'
    if (-not $m.TesteWindows.JaRodou) {
        Escrever '    Nao. Nunca houve teste de memoria nesta maquina.' 'Yellow'
    } elseif ($m.TesteWindows.AchouErro) {
        Escrever '    SIM, E DEU ERRO. A memoria tem defeito confirmado.' 'Red'
        foreach ($r in @($m.TesteWindows.Resultados)) {
            Escrever ("      {0}  {1}" -f $r.Quando.ToString('dd/MM/yyyy HH:mm'), $(if ($r.AchouErro) { 'ERRO ENCONTRADO' } else { 'sem erro' })) 'Red'
        }
        Escrever '    Nao precisa testar de novo: ja esta provado. Troque o pente.' 'Red'
    } else {
        Escrever ("    Sim, em {0} - nenhum erro encontrado." -f $m.TesteWindows.UltimoTeste.ToString('dd/MM/yyyy HH:mm')) 'Green'
    }

    Write-Host ''
    Escrever '  TELAS AZUIS (90 dias)' 'White'
    $bugs = @($m.Bugchecks)
    $porMemoria = @($bugs | Where-Object { $_.Aponta -eq 'MEMORIA' })
    if ($bugs.Count -eq 0) {
        Escrever '    Nenhuma.' 'Green'
    } else {
        foreach ($g in ($bugs | Group-Object Codigo | Sort-Object Count -Descending)) {
            $b = $g.Group[0]
            $cor = if ($b.Aponta -eq 'MEMORIA') { 'Red' } else { 'DarkGray' }
            Escrever ("    {0,-8} {1,-40} {2,-11} x{3}" -f $b.Codigo, $b.Nome, $b.Aponta, $g.Count) $cor
        }
        if ($porMemoria.Count -gt 0) {
            $dias = [math]::Round(((Get-Date) - $porMemoria[0].Quando).TotalDays)
            Escrever ("    -> {0} aponta(m) para memoria; a ultima foi ha {1} dia(s)." -f $porMemoria.Count, $dias) 'Yellow'
        }
    }

    Write-Host ''
    Escrever '  SITUACAO DA MAQUINA' 'White'
    if (Test-RxAdmin) {
        $bit = Get-EstadoBitLocker
        $agendado = Get-TesteAgendado

        $corBit = switch ($bit) { 'ligado' { 'Red' } 'desligado' { 'Green' } default { 'Yellow' } }
        Escrever ("    BitLocker no {0} : {1}" -f $env:SystemDrive, $bit) $corBit
        if ($bit -eq 'ligado') {
            Escrever '      ATENCAO: com BitLocker ligado, mexer na inicializacao pode fazer' 'Red'
            Escrever '      o Windows pedir a chave de recuperacao de 48 digitos no proximo' 'Red'
            Escrever '      boot. Confirme com o cliente que ele TEM essa chave antes de' 'Red'
            Escrever '      agendar. Alternativa sem risco: use -Abrir, ou o MemTest86 por' 'Red'
            Escrever '      pendrive (nao mexe na inicializacao do Windows).' 'Red'
        }
        Escrever ("    Teste agendado    : {0}" -f $agendado) $(if ($agendado -eq 'agendado') { 'Cyan' } else { 'Gray' })
    } else {
        Escrever '    BitLocker e agendamento: preciso de administrador para ler.' 'Yellow'
    }

    Write-Host ''
    Escrever '  O QUE FAZER' 'White'
    if ($m.TesteWindows.AchouErro) {
        Escrever '    Nada a testar - o defeito ja esta confirmado.' 'Red'
    } elseif ($porMemoria.Count -gt 0 -or -not $m.TesteWindows.JaRodou) {
        Escrever '    Vale testar. Opcoes, da mais segura para a mais invasiva:' 'Cyan'
        Escrever '      .\Testar-Memoria.ps1 -Termo                 gera o termo para o cliente assinar'
        Escrever '      .\Testar-Memoria.ps1 -Abrir                 abre a janela do Windows (o cliente decide)'
        Escrever '      .\Testar-Memoria.ps1 -AgendarProximoBoot    testa quando a maquina ligar de novo'
        Escrever '      .\Testar-Memoria.ps1 -Instrucoes            passo a passo, inclusive MemTest86'
    } else {
        Escrever '    Nao ha motivo para testar. Nao gaste 40 minutos da maquina do' 'Green'
        Escrever '    cliente sem necessidade.' 'Green'
    }
    Write-Host ''
}

# ==========================================================================
function Abrir-Janela {
    Cabecalho
    Escrever '  Vou abrir a janela de teste de memoria do Windows.' 'Cyan'
    Escrever '  Este script NAO clica em nada - quem decide e quem esta na maquina.' 'Cyan'
    Write-Host ''
    Escrever '  Na janela aparecem duas opcoes:' 'White'
    Escrever '    "Reiniciar agora e procurar problemas"  -> reinicia JA'
    Escrever '    "Procurar problemas na proxima vez..."  -> testa no proximo boot'
    Write-Host ''
    Escrever '  Em notebook: deixe na tomada. Se a bateria acabar no meio, o teste' 'Yellow'
    Escrever '  se perde e tem que comecar de novo.' 'Yellow'
    Write-Host ''

    if ($Simular) {
        Escrever "  [SIMULACAO] executaria: Start-Process $env:SystemRoot\System32\mdsched.exe" 'DarkGray'
        return
    }

    try {
        Start-Process (Join-Path $env:SystemRoot 'System32\mdsched.exe')
        Escrever '  Janela aberta.' 'Green'
    } catch {
        Escrever "  Nao consegui abrir: $($_.Exception.Message)" 'Red'
    }
    Write-Host ''
}

# ==========================================================================
function Agendar {
    Cabecalho

    # A simulacao vem ANTES da exigencia de administrador: ela nao altera
    # nada, e e justamente o que se quer poder ver antes de elevar.
    if ($Simular) {
        Escrever '  [SIMULACAO] nada sera alterado.' 'DarkGray'
        Write-Host ''
        Escrever '  No modo real, nesta ordem, eu faria:' 'DarkGray'
        Escrever '    1. exigir administrador' 'DarkGray'
        Escrever '    2. conferir o BitLocker e BLOQUEAR se estiver ligado sem o' 'DarkGray'
        Escrever '       parametro -ConfirmoRiscoBitLocker' 'DarkGray'
        Escrever '    3. pedir a palavra AGENDAR digitada' 'DarkGray'
        Escrever "    4. executar:  bcdedit /bootsequence $script:IdMemdiag" 'DarkGray'
        Write-Host ''
        Escrever '  A maquina NAO seria reiniciada por este script em nenhum momento.' 'DarkGray'
        Write-Host ''
        return
    }

    if (-not (Exigir-Admin)) { return }

    $bit = Get-EstadoBitLocker

    if ($bit -eq 'ligado' -and -not $ConfirmoRiscoBitLocker) {
        Escrever '  BLOQUEADO: esta maquina tem BitLocker LIGADO.' 'Red'
        Write-Host ''
        Escrever '  Agendar o teste muda a configuracao de inicializacao, e o BitLocker' 'Yellow'
        Escrever '  pode entender isso como alteracao suspeita e pedir a chave de' 'Yellow'
        Escrever '  recuperacao de 48 digitos no proximo boot. Sem a chave, o cliente' 'Yellow'
        Escrever '  nao entra mais na maquina e os dados ficam inacessiveis.' 'Yellow'
        Write-Host ''
        Escrever '  Caminhos sem esse risco:' 'Cyan'
        Escrever '    1. .\Testar-Memoria.ps1 -Abrir   (o Windows cuida, sem bcdedit)'
        Escrever '    2. MemTest86 por pendrive        (nem toca na inicializacao)'
        Write-Host ''
        Escrever '  Se o cliente CONFIRMOU que tem a chave de recuperacao, repita com:' 'White'
        Escrever '    .\Testar-Memoria.ps1 -AgendarProximoBoot -ConfirmoRiscoBitLocker'
        Write-Host ''
        return
    }

    if ($bit -eq 'desconhecido') {
        Escrever '  AVISO: nao consegui confirmar se o BitLocker esta ligado.' 'Yellow'
        Escrever '  Confira manualmente antes de seguir (Painel de Controle > BitLocker).' 'Yellow'
    }

    $oQue = @(
        'Vou marcar o teste de memoria para rodar na PROXIMA vez que esta',
        'maquina ligar. A maquina NAO vai reiniciar agora.',
        '',
        'Quando ela for reiniciada, o teste roda antes do Windows abrir e',
        'leva de 20 a 60 minutos. Nesse tempo a maquina nao pode ser usada.',
        '',
        'Comando: bcdedit /bootsequence {memdiag}',
        'E uma marcacao de uso unico: depois do teste ela se apaga sozinha.',
        'Para desfazer antes de reiniciar: .\Testar-Memoria.ps1 -Cancelar'
    ) -join "`n"

    if (-not (Confirmar -Palavra 'AGENDAR' -OQueVaiAcontecer $oQue)) { return }

    $saida = (& bcdedit /bootsequence $script:IdMemdiag 2>&1) -join "`n"
    Write-Host ''
    if ($LASTEXITCODE -eq 0) {
        Escrever '  AGENDADO.' 'Green'
        Escrever '  O teste roda na proxima vez que a maquina ligar.' 'Green'
        Write-Host ''
        Escrever '  Combine com o cliente quando reiniciar. Em notebook, na tomada.' 'Cyan'
        Escrever '  Depois que a maquina voltar, rode:' 'Cyan'
        Escrever '    .\Testar-Memoria.ps1 -Resultado' 'White'
    } else {
        Escrever '  NAO consegui agendar. Nada foi alterado.' 'Red'
        Escrever "  Resposta do Windows: $saida" 'DarkGray'
    }
    Write-Host ''
}

# ==========================================================================
function Cancelar-Agendamento {
    Cabecalho

    if ($Simular) {
        Escrever '  [SIMULACAO] nada sera alterado.' 'DarkGray'
        Escrever '  No modo real eu pediria administrador, pediria a palavra CANCELAR' 'DarkGray'
        Escrever '  digitada e executaria:' 'DarkGray'
        Escrever '    bcdedit /deletevalue {bootmgr} bootsequence' 'DarkGray'
        Write-Host ''
        return
    }

    if (-not (Exigir-Admin)) { return }

    $oQue = @(
        'Vou remover o agendamento do teste de memoria.',
        'A maquina volta a ligar normalmente no Windows.',
        'Nenhum dado e afetado.'
    ) -join "`n"

    if (-not (Confirmar -Palavra 'CANCELAR' -OQueVaiAcontecer $oQue)) { return }

    $saida = (& bcdedit /deletevalue '{bootmgr}' bootsequence 2>&1) -join "`n"
    Write-Host ''
    if ($LASTEXITCODE -eq 0) {
        Escrever '  Agendamento removido. A maquina liga normal.' 'Green'
    } else {
        # Quando nao havia agendamento, o bcdedit reclama - e isso nao e erro.
        Escrever '  Nao havia agendamento para remover (ou ja tinha sido consumido).' 'Yellow'
        Escrever "  Resposta do Windows: $saida" 'DarkGray'
    }
    Write-Host ''
}

# ==========================================================================
function Ler-Resultado {
    Cabecalho

    $tw = Get-RxTesteMemoriaWindows

    $linhas = @()
    $linhas += ('=' * 78)
    $linhas += '  RESULTADO DO TESTE DE MEMORIA'
    $linhas += ('=' * 78)
    $linhas += ''
    $linhas += ("  Cliente   : {0}" -f $(if ($Cliente) { $Cliente } else { '__________________________________' }))
    $linhas += ("  Tecnico   : {0}" -f $(if ($Tecnico) { $Tecnico } else { '__________________________________' }))
    $linhas += ("  Maquina   : {0}" -f $env:COMPUTERNAME)
    $linhas += ("  Lido em   : {0}" -f (Get-Date -Format 'dd/MM/yyyy HH:mm:ss'))
    $linhas += ''

    if (-not $tw.JaRodou) {
        Escrever '  Nao encontrei resultado de teste de memoria nesta maquina.' 'Yellow'
        Write-Host ''
        Escrever '  Se o teste acabou de rodar e nao aparece aqui, pode ser que:' 'Cyan'
        Escrever '    - o teste foi interrompido antes de terminar (tecla Esc, falta de luz,' 'Cyan'
        Escrever '      bateria acabou) - nesse caso nao grava resultado;' 'Cyan'
        Escrever '    - a maquina ainda nao voltou do teste;' 'Cyan'
        Escrever '    - voce usou o MemTest86, que nao escreve no log do Windows - nesse' 'Cyan'
        Escrever '      caso anote o resultado na mao.' 'Cyan'
        Write-Host ''
        $linhas += '  SEM RESULTADO REGISTRADO'
        $linhas += ''
        $linhas += '  Nao havia resultado de teste de memoria no log de eventos desta'
        $linhas += '  maquina no momento desta leitura. Teste interrompido nao grava'
        $linhas += '  resultado, e o MemTest86 nao escreve no log do Windows.'
    } elseif ($tw.AchouErro) {
        Escrever '  O TESTE ENCONTROU DEFEITO NA MEMORIA.' 'Red'
        Write-Host ''
        Escrever '  Diagnostico fechado: e peca. Formatar nao resolve.' 'Red'
        Escrever '  Com mais de um pente, teste um por vez no mesmo slot para descobrir' 'Yellow'
        Escrever '  se o problema e o pente ou o slot da placa.' 'Yellow'
        Write-Host ''

        $linhas += '  RESULTADO: DEFEITO ENCONTRADO NA MEMORIA'
        $linhas += ''
        $linhas += '  O teste de memoria do Windows encontrou erro de hardware nesta'
        $linhas += '  maquina. Isso significa que um pente de memoria esta com defeito.'
        $linhas += ''
        $linhas += '  O que isso quer dizer para o servico:'
        $linhas += '    - formatar NAO resolve: memoria com defeito e peca;'
        $linhas += '    - instalar o Windows com a memoria ruim pode gerar uma instalacao'
        $linhas += '      corrompida, e o servico teria que ser refeito;'
        $linhas += '    - a troca do pente precisa vir ANTES da formatacao.'
        $linhas += ''
        $linhas += '  ORCAMENTO A ACRESCENTAR                                  valor'
        $linhas += ('  ' + ('-' * 74))
        $linhas += '    Pente de memoria novo                                 R$ __________'
        $linhas += '    Identificar qual pente esta ruim (um por vez)         R$ __________'
        $linhas += '    Instalacao da memoria                                 R$ __________'
    } else {
        Escrever ("  Teste concluido em {0}: NENHUM ERRO ENCONTRADO." -f $tw.UltimoTeste.ToString('dd/MM/yyyy HH:mm')) 'Green'
        Write-Host ''
        Escrever '  A memoria passou. Lembre que teste limpo nao garante para sempre:' 'Yellow'
        Escrever '  defeito intermitente pode nao aparecer num teste curto. Se as telas' 'Yellow'
        Escrever '  azuis de memoria continuarem, rode o MemTest86 com 2 ou 3 passes.' 'Yellow'
        Write-Host ''

        $linhas += '  RESULTADO: NENHUM ERRO ENCONTRADO'
        $linhas += ''
        $linhas += ("  O teste de memoria do Windows rodou em {0} e nao" -f $tw.UltimoTeste.ToString('dd/MM/yyyy HH:mm'))
        $linhas += '  encontrou erro.'
        $linhas += ''
        $linhas += '  Limite honesto deste resultado: teste limpo nao e garantia eterna.'
        $linhas += '  Defeito intermitente pode nao aparecer num teste curto. Se as telas'
        $linhas += '  azuis com codigo de memoria continuarem depois da formatacao, o'
        $linhas += '  proximo passo e o MemTest86 com 2 ou 3 passes completos.'
        $linhas += ''
        $linhas += '  Para o servico: a memoria deixa de ser suspeita. Se o laudo principal'
        $linhas += '  aponta sujeira de software, a formatacao pode seguir.'
    }

    $linhas += ''
    foreach ($r in @($tw.Resultados)) {
        $linhas += ("    {0}  {1}" -f $r.Quando.ToString('dd/MM/yyyy HH:mm'), $r.Mensagem)
    }
    $linhas += ''
    $linhas += ('=' * 78)

    if (-not $Pasta) { $Pasta = Join-Path $PSScriptRoot 'Relatorios' }
    $destino = Join-Path $Pasta ('{0}-{1}' -f $env:COMPUTERNAME, (Get-Date -Format 'yyyy-MM-dd-HHmm'))
    if (-not (Test-Path $destino)) { New-Item -ItemType Directory -Path $destino -Force | Out-Null }

    $arquivo = Join-Path $destino 'teste-memoria.txt'
    ($linhas -join "`r`n") | Out-File -FilePath $arquivo -Encoding utf8 -Force

    Escrever ("  anexo gravado: {0}" -f $arquivo) 'White'
    Write-Host ''
}

# ==========================================================================
function Gerar-Termo {
    Cabecalho

    $m = Get-RxMemoria
    $bugs = @($m.Bugchecks | Where-Object { $_.Aponta -eq 'MEMORIA' })

    $t = @()
    $t += ('=' * 78)
    $t += '  AUTORIZACAO PARA TESTE DE MEMORIA'
    $t += ('=' * 78)
    $t += ''
    $t += ("  Cliente   : {0}" -f $(if ($Cliente) { $Cliente } else { '__________________________________' }))
    $t += ("  Tecnico   : {0}" -f $(if ($Tecnico) { $Tecnico } else { '__________________________________' }))
    $t += ("  Maquina   : {0}" -f $env:COMPUTERNAME)
    $t += ("  Data      : {0}" -f (Get-Date -Format 'dd/MM/yyyy'))
    $t += ''
    $t += '  POR QUE ESTOU PEDINDO ESTE TESTE'
    $t += ('  ' + ('-' * 74))

    if ($m.TesteWindows.AchouErro) {
        $t += '    O teste de memoria ja rodou nesta maquina e ENCONTROU defeito.'
        $t += '    Novo teste serve para identificar QUAL pente esta ruim.'
    } elseif ($bugs.Count -gt 0) {
        $t += ("    Esta maquina registrou {0} tela(s) azul cujo codigo aponta erro de" -f $bugs.Count)
        $t += '    memoria. Os codigos encontrados foram:'
        foreach ($g in ($bugs | Group-Object Codigo | Sort-Object Count -Descending)) {
            $t += ("      {0}  {1}  (x{2})" -f $g.Group[0].Codigo, $g.Group[0].Nome, $g.Count)
        }
        $t += ''
        $t += '    Memoria com defeito corrompe arquivo e da tela azul. Se eu instalar o'
        $t += '    Windows sem testar, a instalacao nova pode sair com defeito e o'
        $t += '    servico tera que ser refeito.'
    } else {
        $t += '    A memoria nunca foi testada nesta maquina e existe suspeita no laudo.'
    }

    $t += ''
    $t += '  O QUE VAI ACONTECER'
    $t += ('  ' + ('-' * 74))
    $t += '    1. A maquina vai ser REINICIADA. A memoria em uso pelo Windows nao'
    $t += '       pode ser testada, por isso o teste roda antes do Windows abrir.'
    $t += '    2. O teste leva de 20 a 60 minutos, as vezes mais. Nesse tempo a'
    $t += '       maquina NAO pode ser usada.'
    $t += '    3. Em notebook, a maquina deve ficar na tomada. Se a energia cair no'
    $t += '       meio, o teste se perde e precisa comecar de novo.'
    $t += '    4. O teste NAO apaga arquivo nenhum e NAO altera programa nenhum.'
    $t += '    5. Se o teste encontrar defeito, sera necessario trocar o pente de'
    $t += '       memoria - isso e peca, e entra no orcamento separadamente.'
    $t += ''
    $t += '  SOBRE O BITLOCKER (criptografia de disco)'
    $t += ('  ' + ('-' * 74))
    $t += '    Se esta maquina usa BitLocker, o Windows pode pedir a CHAVE DE'
    $t += '    RECUPERACAO de 48 digitos quando ligar para o teste. Sem essa chave'
    $t += '    nao e possivel entrar na maquina.'
    $t += ''
    $t += '    [ ] A maquina NAO usa BitLocker'
    $t += '    [ ] A maquina usa BitLocker e o cliente CONFIRMA que tem a chave de'
    $t += '        recuperacao guardada e acessivel'
    $t += ''
    $t += '  DECLARACAO DO CLIENTE'
    $t += ('  ' + ('-' * 74))
    $t += '    Declaro que fui informado do acima, que autorizo reiniciar a maquina'
    $t += '    para o teste de memoria, e que estou ciente de que ela ficara'
    $t += '    indisponivel durante o teste.'
    $t += ''
    $t += '    Nome    : ______________________________________________'
    $t += ''
    $t += '    Assinatura: ____________________________________________'
    $t += ''
    $t += '    Data: ______/______/__________        Hora: _______:_______'
    $t += ''
    $t += ('=' * 78)

    if (-not $Pasta) { $Pasta = Join-Path $PSScriptRoot 'Relatorios' }
    $destino = Join-Path $Pasta ('{0}-{1}' -f $env:COMPUTERNAME, (Get-Date -Format 'yyyy-MM-dd-HHmm'))
    if (-not (Test-Path $destino)) { New-Item -ItemType Directory -Path $destino -Force | Out-Null }

    $arquivo = Join-Path $destino 'autorizacao-teste-memoria.txt'
    ($t -join "`r`n") | Out-File -FilePath $arquivo -Encoding utf8 -Force

    Escrever '  Termo gerado. Imprima ou mostre na tela para o cliente assinar.' 'Green'
    Escrever ("  {0}" -f $arquivo) 'White'
    Write-Host ''
}

# ==========================================================================
function Mostrar-Instrucoes {
    Cabecalho
    foreach ($linha in (Get-RxComoTestarMemoria)) {
        if ($linha) { Escrever "  $linha" } else { Write-Host '' }
    }
    Write-Host ''
}

# ==========================================================================
function Mostrar-Menu {
    Cabecalho
    Escrever '  O que voce quer fazer?' 'White'
    Write-Host ''
    Escrever '    1  Ver a situacao da memoria desta maquina (nao altera nada)'
    Escrever '    2  Gerar o termo de autorizacao para o cliente assinar'
    Escrever '    3  Abrir a janela do Windows (o cliente decide se reinicia)'
    Escrever '    4  Agendar o teste para a proxima vez que a maquina ligar'
    Escrever '    5  Cancelar um teste agendado'
    Escrever '    6  Ler o resultado de um teste que ja rodou'
    Escrever '    7  Ver o passo a passo (inclusive MemTest86)'
    Escrever '    0  Sair'
    Write-Host ''
    $op = Read-Host '  Numero'

    switch ($op) {
        '1' { Mostrar-Status }
        '2' { Gerar-Termo }
        '3' { Abrir-Janela }
        '4' { Agendar }
        '5' { Cancelar-Agendamento }
        '6' { Ler-Resultado }
        '7' { Mostrar-Instrucoes }
        '0' { Escrever '  Saindo.' 'DarkGray' }
        default { Escrever '  Opcao invalida. Nada foi feito.' 'Yellow' }
    }
}

# ==========================================================================
if     ($Menu)               { Mostrar-Menu }
elseif ($Abrir)              { Abrir-Janela }
elseif ($AgendarProximoBoot) { Agendar }
elseif ($Cancelar)           { Cancelar-Agendamento }
elseif ($Resultado)          { Ler-Resultado }
elseif ($Termo)              { Gerar-Termo }
elseif ($Instrucoes)         { Mostrar-Instrucoes }
else                         { Mostrar-Status }

exit 0
