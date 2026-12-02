#Requires -Version 5.1
<#
    RaioX.Regras.psm1 - o cerebro do raio-x.

    Le a coleta e separa o que importa para fechar preco:

      HARDWARE -> peca com defeito. Formatar NAO resolve. Se formatar
                  antes de trocar, o problema volta e voce leva a culpa.
      SOFTWARE -> sujeira, virus, sistema machucado. Formatar RESOLVE.
                  E o que justifica o servico.
      LIMITE   -> a peca funciona, mas e fraca para o uso. Formatar
                  ajuda pouco; o que muda e o upgrade.

    Cada achado carrega a evidencia (o numero que voce mostra para o
    cliente) e os itens de orcamento que ele gera.

    Nada aqui executa nada na maquina. E so leitura da coleta.
#>

function New-RxAchado {
    param(
        [string] $Area,
        [ValidateSet('HARDWARE', 'SOFTWARE', 'LIMITE')] [string] $Tipo,
        [ValidateSet('CRITICO', 'ATENCAO', 'INFO')]     [string] $Gravidade,
        [string] $Titulo,
        [string] $Evidencia,
        [string] $ParaOCliente,
        [ValidateSet('SIM', 'NAO', 'EM PARTE', 'TALVEZ')] [string] $Formatar,
        [array]  $Orcamento = @()
    )
    return [pscustomobject]@{
        Area         = $Area
        Tipo         = $Tipo
        Gravidade    = $Gravidade
        Titulo       = $Titulo
        Evidencia    = $Evidencia
        ParaOCliente = $ParaOCliente
        Formatar     = $Formatar
        Orcamento    = $Orcamento
    }
}

function New-RxItemOrcamento {
    param(
        [ValidateSet('SERVICO', 'PECA', 'LICENCA', 'OBSERVACAO')] [string] $Grupo,
        [string] $Item
    )
    return [pscustomobject]@{ Grupo = $Grupo; Item = $Item }
}

# --------------------------------------------------------------------------
function Get-RxAchados {
    [CmdletBinding()]
    param([Parameter(Mandatory)] $Coleta, $Backup, $Memoria)

    $achados = @()
    $c = $Coleta

    # ======================================================================
    # DISCO - a causa numero 1 de "meu PC esta lento" e de formatacao que
    # nao resolve nada. Tem que vir primeiro.
    # ======================================================================
    foreach ($d in @($c.Discos)) {

        $rotulo = "disco $($d.Numero) ($($d.Nome), $($d.TamanhoGB) GB, $($d.Midia))"

        if ($d.FalhaPrevista) {
            $achados += New-RxAchado -Area 'Disco' -Tipo 'HARDWARE' -Gravidade 'CRITICO' `
                -Titulo 'O proprio disco avisa que vai falhar' `
                -Evidencia "$rotulo com SMART em FALHA PREVISTA" `
                -ParaOCliente 'O disco tem um sistema interno de auto-teste, e ele mesmo esta avisando que vai parar. Nao e opiniao minha, e o aviso do fabricante. Formatar nao conserta: o disco precisa ser trocado, e quanto antes, porque quando ele para de vez os dados vao com ele.' `
                -Formatar 'NAO' `
                -Orcamento @(
                    (New-RxItemOrcamento -Grupo 'PECA'    -Item "Disco novo (SSD) para substituir o $($d.TamanhoGB) GB atual"),
                    (New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Troca do disco e instalacao do Windows no disco novo'),
                    (New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Resgate dos dados do disco com defeito (urgente, antes de parar de vez)')
                )
        }

        $ruins = 0
        foreach ($v in @($d.SetoresRealocados, $d.SetoresPendentes, $d.SetoresIncorrigiveis)) {
            if ($v -and $v -gt 0) { $ruins += $v }
        }
        if ($ruins -gt 0) {
            $achados += New-RxAchado -Area 'Disco' -Tipo 'HARDWARE' -Gravidade 'CRITICO' `
                -Titulo 'Disco com setores ruins' `
                -Evidencia ("$rotulo - realocados: {0}, pendentes: {1}, incorrigiveis: {2}" -f `
                            $(if ($null -ne $d.SetoresRealocados) { $d.SetoresRealocados } else { '?' }), `
                            $(if ($null -ne $d.SetoresPendentes) { $d.SetoresPendentes } else { '?' }), `
                            $(if ($null -ne $d.SetoresIncorrigiveis) { $d.SetoresIncorrigiveis } else { '?' })) `
                -ParaOCliente 'O disco esta perdendo pedacos. Cada pedaco perdido e um trecho onde o Windows tenta ler, falha e tenta de novo - e por isso que a maquina travava. Isso nao se conserta com formatacao nem com programa nenhum: e desgaste fisico, e so aumenta.' `
                -Formatar 'NAO' `
                -Orcamento @(
                    (New-RxItemOrcamento -Grupo 'PECA'    -Item "Disco novo (SSD) para substituir o $($d.TamanhoGB) GB atual"),
                    (New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Troca do disco e instalacao do Windows no disco novo'),
                    (New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Copia dos dados do disco antigo para o novo')
                )
        }

        if ($d.Saude -and $d.Saude -notin @('Healthy', '')) {
            $achados += New-RxAchado -Area 'Disco' -Tipo 'HARDWARE' -Gravidade 'CRITICO' `
                -Titulo 'Windows classifica o disco como nao saudavel' `
                -Evidencia "$rotulo - saude: $($d.Saude) / estado: $($d.Operacional)" `
                -ParaOCliente 'O proprio Windows marcou este disco como com problema. E preciso trocar a peca.' `
                -Formatar 'NAO' `
                -Orcamento @(
                    (New-RxItemOrcamento -Grupo 'PECA'    -Item 'Disco novo (SSD)'),
                    (New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Troca do disco e instalacao do Windows')
                )
        }

        if (($d.LeiturasRuins -and $d.LeiturasRuins -gt 0) -or ($d.EscritasRuins -and $d.EscritasRuins -gt 0)) {
            $achados += New-RxAchado -Area 'Disco' -Tipo 'HARDWARE' -Gravidade 'CRITICO' `
                -Titulo 'Disco com leituras/escritas que falharam de vez' `
                -Evidencia "$rotulo - leituras perdidas: $($d.LeiturasRuins), escritas perdidas: $($d.EscritasRuins)" `
                -ParaOCliente 'Houve dados que o disco tentou ler ou gravar e nao conseguiu, nem na segunda tentativa. Isso significa arquivo corrompido. Trocar o disco e o unico caminho.' `
                -Formatar 'NAO' `
                -Orcamento @(
                    (New-RxItemOrcamento -Grupo 'PECA'    -Item 'Disco novo (SSD)'),
                    (New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Troca do disco e instalacao do Windows')
                )
        }

        if ($d.ErrosCabo -and $d.ErrosCabo -gt 50) {
            $achados += New-RxAchado -Area 'Disco' -Tipo 'HARDWARE' -Gravidade 'ATENCAO' `
                -Titulo 'Muitos erros de comunicacao com o disco (cabo/conector)' `
                -Evidencia "$rotulo - erros de CRC: $($d.ErrosCabo)" `
                -ParaOCliente 'O disco em si pode estar bom, mas a ligacao dele com a placa esta falhando - normalmente cabo ruim, conector frouxo ou sujo. E barato de resolver, mas precisa ser resolvido: por enquanto ele perde dados no caminho.' `
                -Formatar 'NAO' `
                -Orcamento @(
                    (New-RxItemOrcamento -Grupo 'PECA'    -Item 'Cabo SATA novo'),
                    (New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Troca do cabo e limpeza dos contatos')
                )
        }

        if ($d.TemperaturaC -and $d.TemperaturaC -ge 55) {
            $achados += New-RxAchado -Area 'Disco' -Tipo 'HARDWARE' -Gravidade 'ATENCAO' `
                -Titulo 'Disco esquentando acima do normal' `
                -Evidencia "$rotulo a $($d.TemperaturaC) C" `
                -ParaOCliente 'O disco esta trabalhando quente. Calor encurta a vida do disco e faz o sistema reduzir a velocidade de proposito para se proteger. Normalmente e falta de ventilacao ou poeira.' `
                -Formatar 'NAO' `
                -Orcamento @(
                    (New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Limpeza interna e revisao da ventilacao')
                )
        }

        if ($d.DesgastePct -and $d.DesgastePct -ge 80) {
            $achados += New-RxAchado -Area 'Disco' -Tipo 'HARDWARE' -Gravidade 'CRITICO' `
                -Titulo 'SSD perto do fim da vida util' `
                -Evidencia "$rotulo - desgaste em $($d.DesgastePct)%" `
                -ParaOCliente 'SSD tem um numero limitado de gravacoes, e este ja gastou quase tudo. Nao da erro ainda, mas vai dar. Formatar nao devolve vida util - ao contrario, gasta mais um pouco.' `
                -Formatar 'NAO' `
                -Orcamento @(
                    (New-RxItemOrcamento -Grupo 'PECA'    -Item 'SSD novo'),
                    (New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Troca do SSD e instalacao do Windows')
                )
        }
    }

    # Erros de disco no log de eventos: evidencia independente do SMART.
    #
    # A separacao grave/leve e o que evita o pior erro desta ferramenta:
    # acusar disco bom. Um "reset to device" (storahci 129) sai as dezenas em
    # maquina perfeita. Um "bloco defeituoso" (disk 7) nao sai nenhuma vez.
    $eventosDisco = @($c.EventosDisco)
    $discoGraves  = @($eventosDisco | Where-Object { $_.Grave })
    $discoLeves   = @($eventosDisco | Where-Object { -not $_.Grave })

    if ($discoGraves.Count -gt 0) {
        $amostra = ($discoGraves | Select-Object -First 3 | ForEach-Object { "$($_.Quando.ToString('dd/MM HH:mm')) id $($_.Id) ($($_.Fonte))" }) -join ' | '
        $gravidade = if ($discoGraves.Count -ge 3) { 'CRITICO' } else { 'ATENCAO' }
        $achados += New-RxAchado -Area 'Disco' -Tipo 'HARDWARE' -Gravidade $gravidade `
            -Titulo 'O Windows registrou falha real de leitura/escrita no disco' `
            -Evidencia "$($discoGraves.Count) evento(s) grave(s) em 30 dias. Exemplos: $amostra" `
            -ParaOCliente 'Nao e suposicao: o Windows anotou no registro dele que tentou usar o disco e falhou. E a prova de que o problema e a peca, nao o programa. Formatar em cima de um disco assim da trabalho e volta a travar em poucos dias.' `
            -Formatar 'NAO' `
            -Orcamento @(
                (New-RxItemOrcamento -Grupo 'PECA'    -Item 'Disco novo (SSD)'),
                (New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Troca do disco e instalacao do Windows')
            )
    }

    if ($discoLeves.Count -ge 15) {
        $achados += New-RxAchado -Area 'Disco' -Tipo 'HARDWARE' -Gravidade 'INFO' `
            -Titulo 'Muitos avisos de reinicio do disco (nao e defeito por si so)' `
            -Evidencia "$($discoLeves.Count) aviso(s) do tipo 'reset/tentativa repetida' em 30 dias, sem nenhuma falha de leitura ou escrita" `
            -ParaOCliente 'O disco levou varios reinicios momentaneos. Isso costuma ser economia de energia, cabo, firmware ou disco externo - e nao defeito. Nao justifica trocar peca nem cobrar por isso; anotei so para constar, e porque se um dia virar falha de verdade esse historico ajuda.' `
            -Formatar 'NAO' `
            -Orcamento @()
    }

    # ======================================================================
    # HARDWARE: memoria, CPU, barramento (WHEA)
    # ======================================================================
    # Erro CORRIGIDO (nivel Aviso/Informacao) e normal: o hardware errou e se
    # recuperou. Maquina boa gera isso. Tratar como defeito seria vender troca
    # de peca sem motivo. So o erro NAO CORRIGIDO (nivel Erro/Critico) indica
    # componente ruim.
    $eventosHw     = @($c.EventosHardware)
    $hwNaoCorrigido = @($eventosHw | Where-Object { -not $_.Corrigido })
    $hwCorrigido    = @($eventosHw | Where-Object { $_.Corrigido })

    if ($hwNaoCorrigido.Count -gt 0) {
        $achados += New-RxAchado -Area 'Hardware' -Tipo 'HARDWARE' -Gravidade 'CRITICO' `
            -Titulo 'O hardware reportou erro que NAO conseguiu corrigir (WHEA)' `
            -Evidencia "$($hwNaoCorrigido.Count) evento(s) nivel $($hwNaoCorrigido[0].Nivel) em 30 dias. Primeiro: $($hwNaoCorrigido[0].Mensagem)" `
            -ParaOCliente 'Existe um canal em que a propria placa avisa o Windows quando um componente erra - memoria, processador ou barramento. Esse canal registrou erro que o hardware nao conseguiu consertar sozinho. Formatar nao tem efeito nenhum sobre isso: e peca.' `
            -Formatar 'NAO' `
            -Orcamento @(
                (New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Teste de memoria e de componentes para identificar a peca que esta errando'),
                (New-RxItemOrcamento -Grupo 'OBSERVACAO' -Item 'Pode exigir troca de pente de memoria ou de placa - definir depois do teste')
            )
    } elseif ($hwCorrigido.Count -ge 20) {
        $achados += New-RxAchado -Area 'Hardware' -Tipo 'HARDWARE' -Gravidade 'INFO' `
            -Titulo 'Muitos erros de hardware corrigidos (so para constar)' `
            -Evidencia "$($hwCorrigido.Count) evento(s) WHEA de erro corrigido em 30 dias" `
            -ParaOCliente 'A maquina registrou varios errinhos de hardware que ela mesma corrigiu na hora. Isso acontece em maquina boa e nao e defeito. Nao entra no orcamento; so vale saber que o volume esta alto.' `
            -Formatar 'NAO' `
            -Orcamento @()
    }

    # ======================================================================
    # TELA AZUL E DESLIGAMENTO ANORMAL - a parte misturada
    # ======================================================================
    $quedas = @($c.EventosQueda)
    $telasAzuis = @($quedas | Where-Object { $_.Id -eq 1001 })
    $sujos      = @($quedas | Where-Object { $_.Id -in @(41, 6008) })

    # Quando o diagnostico de memoria foi coletado, ele analisa as telas azuis
    # pelo CODIGO de cada uma - evidencia muito melhor do que contar quantas
    # foram. Nesse caso a regra generica abaixo fica de fora, para o laudo nao
    # dizer duas vezes a mesma coisa (e com menos precisao na segunda).
    if (-not $Memoria) {
        if ($telasAzuis.Count -ge 3) {
            $achados += New-RxAchado -Area 'Estabilidade' -Tipo 'SOFTWARE' -Gravidade 'CRITICO' `
                -Titulo 'Telas azuis repetidas' `
                -Evidencia "$($telasAzuis.Count) telas azuis em 30 dias (ultima: $($telasAzuis[0].Quando.ToString('dd/MM/yyyy HH:mm')))" `
                -ParaOCliente 'A maquina esta dando tela azul com frequencia. Na maioria dos casos a causa e driver ou programa, e a formatacao resolve. Mas memoria ruim da exatamente o mesmo sintoma - por isso o teste de memoria entra no servico, para nao formatar e o problema continuar.' `
                -Formatar 'EM PARTE' `
                -Orcamento @(
                    (New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Formatacao com instalacao limpa de drivers do fabricante'),
                    (New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Teste de memoria antes de fechar o servico')
                )
        } elseif ($telasAzuis.Count -gt 0) {
            $achados += New-RxAchado -Area 'Estabilidade' -Tipo 'SOFTWARE' -Gravidade 'ATENCAO' `
                -Titulo 'Houve tela azul' `
                -Evidencia "$($telasAzuis.Count) em 30 dias" `
                -ParaOCliente 'Teve tela azul, mas pouca. Provavelmente driver. A instalacao limpa costuma resolver.' `
                -Formatar 'SIM' `
                -Orcamento @((New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Formatacao com instalacao limpa de drivers'))
        }
    }

    if ($sujos.Count -ge 5) {
        $achados += New-RxAchado -Area 'Energia' -Tipo 'HARDWARE' -Gravidade 'ATENCAO' `
            -Titulo 'A maquina desliga sozinha, sem desligar o Windows' `
            -Evidencia "$($sujos.Count) desligamentos anormais em 30 dias" `
            -ParaOCliente 'Desligar na tomada, sem o Windows encerrar, estraga arquivo com o tempo. Quando acontece muitas vezes, raramente e culpa do Windows: costuma ser queda de energia, fonte ruim ou superaquecimento. Vale conferir a fonte e o nobreak antes de formatar.' `
            -Formatar 'NAO' `
            -Orcamento @(
                (New-RxItemOrcamento -Grupo 'SERVICO'    -Item 'Teste de fonte e de temperatura'),
                (New-RxItemOrcamento -Grupo 'OBSERVACAO' -Item 'Verificar se a maquina esta em nobreak/estabilizador')
            )
    }

    # ======================================================================
    # DISPOSITIVOS COM ERRO - aqui o codigo diz se e peca ou driver
    # ======================================================================
    # 28 = sem driver instalado   (software: formatar e instalar resolve)
    # 10 = nao pode iniciar       (geralmente peca)
    # 43 = o Windows parou o dispositivo por erro reportado (peca)
    # 45 = nao esta conectado     (so informativo)
    $devs = @($c.DispositivosComErro | Where-Object { $_.Codigo -ne 45 })

    # Falta de driver vira UM achado com a lista, nao um achado por item:
    # cinco linhas dizendo "instale o driver" nao e cinco problemas, e um.
    $semDriver = @($devs | Where-Object { $_.Codigo -notin @(10, 43, 19, 31) })
    if ($semDriver.Count -gt 0) {
        $nomes = @($semDriver | ForEach-Object {
            if ($_.Nome) { $_.Nome } else { "dispositivo sem nome (classe $($_.Classe))" }
        } | Sort-Object -Unique)

        $achados += New-RxAchado -Area 'Dispositivo' -Tipo 'SOFTWARE' -Gravidade 'ATENCAO' `
            -Titulo ("{0} dispositivo(s) sem driver instalado" -f $semDriver.Count) `
            -Evidencia (($nomes | Select-Object -First 8) -join '; ') `
            -ParaOCliente 'Falta o driver destes componentes - e por isso que eles nao funcionam. Instalar o driver certo resolve, e isso ja esta incluido na formatacao. Em maquina de marca, baixar os drivers do site do fabricante pelo numero de serie resolve de uma vez.' `
            -Formatar 'SIM' `
            -Orcamento @((New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Instalacao dos drivers do fabricante'))
    }

    # Ja o dispositivo que o Windows DESLIGOU por erro merece linha propria:
    # pode ser peca, e cada peca tem custo diferente.
    foreach ($dev in @($devs | Where-Object { $_.Codigo -in @(10, 43, 19, 31) })) {
        $nome = if ($dev.Nome) { $dev.Nome } else { "dispositivo sem nome (classe $($dev.Classe))" }
        $achados += New-RxAchado -Area 'Dispositivo' -Tipo 'HARDWARE' -Gravidade 'ATENCAO' `
            -Titulo "Dispositivo com falha: $nome" `
            -Evidencia "codigo $($dev.Codigo) ($($dev.Classe))" `
            -ParaOCliente 'Este componente foi desligado pelo Windows porque deu erro. Pode ser a peca em si. Se depois da formatacao ele continuar assim, e peca - e isso ja esta sabido antes de cobrar, nao vira surpresa.' `
            -Formatar 'TALVEZ' `
            -Orcamento @((New-RxItemOrcamento -Grupo 'SERVICO' -Item "Avaliar o componente '$nome' apos a instalacao limpa"))
    }

    # ======================================================================
    # LIMITE: a peca funciona, mas nao da conta
    # ======================================================================
    if ($c.Memoria.InstaladaGB -le 4) {
        $achados += New-RxAchado -Area 'Memoria' -Tipo 'LIMITE' -Gravidade 'ATENCAO' `
            -Titulo 'Memoria insuficiente para o uso atual' `
            -Evidencia "$($c.Memoria.InstaladaGB) GB instalados, $($c.Memoria.SlotsUsados) de $($c.Memoria.SlotsTotais) slots ocupados" `
            -ParaOCliente 'A maquina tem pouca memoria. Com navegador e Office abertos ela comeca a usar o disco como memoria, e e isso que faz tudo arrastar. Formatar vai melhorar no primeiro dia e depois volta a travar, porque o limite e a peca. Com mais memoria a diferenca e grande.' `
            -Formatar 'EM PARTE' `
            -Orcamento @(
                (New-RxItemOrcamento -Grupo 'PECA'    -Item "Memoria adicional (hoje: $($c.Memoria.InstaladaGB) GB; recomendado: 8 GB ou mais)"),
                (New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Instalacao da memoria')
            )
    }

    $discoC = $c.DiscoDoSistema
    if ($discoC -and $discoC.Midia -eq 'HDD') {
        $horas = if ($discoC.HorasLigado) { ", $([math]::Round($discoC.HorasLigado / 8760, 1)) anos ligado" } else { '' }
        $achados += New-RxAchado -Area 'Disco' -Tipo 'LIMITE' -Gravidade 'ATENCAO' `
            -Titulo 'O Windows esta num disco mecanico (HD), nao em SSD' `
            -Evidencia "disco do sistema: $($discoC.Nome), $($discoC.TamanhoGB) GB, HDD$horas" `
            -ParaOCliente 'Este e um disco antigo, com peca girando dentro. E de longe o que mais deixa a maquina devagar hoje. Formatar vai deixar o Windows limpo, mas ele continua lento para abrir, porque o gargalo e o disco. Trocar por SSD e a mudanca que o cliente mais sente - costuma ser a diferenca entre 2 minutos e 15 segundos para ligar.' `
            -Formatar 'EM PARTE' `
            -Orcamento @(
                (New-RxItemOrcamento -Grupo 'PECA'    -Item "SSD para substituir o HD de $($discoC.TamanhoGB) GB"),
                (New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Instalacao do Windows no SSD e transferencia dos dados')
            )
    }

    if ($c.Bateria.Presente -and $null -ne $c.Bateria.CargaPct -and $c.Bateria.CargaPct -le 20 -and $c.Bateria.Estado -eq 1) {
        $achados += New-RxAchado -Area 'Bateria' -Tipo 'HARDWARE' -Gravidade 'INFO' `
            -Titulo 'Bateria com carga muito baixa no momento da coleta' `
            -Evidencia "carga em $($c.Bateria.CargaPct)% e descarregando" `
            -ParaOCliente 'No momento da analise a bateria estava fraca. Isso sozinho nao prova defeito, mas vale testar quanto tempo ela segura fora da tomada.' `
            -Formatar 'NAO' `
            -Orcamento @((New-RxItemOrcamento -Grupo 'OBSERVACAO' -Item 'Testar autonomia da bateria com o cliente presente'))
    }

    if ($c.TemperaturaPlacaC -and $c.TemperaturaPlacaC -ge 80) {
        $achados += New-RxAchado -Area 'Temperatura' -Tipo 'HARDWARE' -Gravidade 'ATENCAO' `
            -Titulo 'Maquina trabalhando quente' `
            -Evidencia "$($c.TemperaturaPlacaC) C na zona termica" `
            -ParaOCliente 'A maquina esta esquentando muito. Quando passa de certo ponto o processador se reduz de proposito para nao queimar - e a maquina fica lenta por calor, nao por software. Limpeza e troca da pasta termica resolvem, e isso formatacao nao faz.' `
            -Formatar 'NAO' `
            -Orcamento @(
                (New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Limpeza interna com troca de pasta termica')
            )
    }

    # ======================================================================
    # SOFTWARE: o que a formatacao de fato resolve
    # ======================================================================

    # Virus / ameacas
    $ameacas = @($c.AmeacasDefender)
    if ($ameacas.Count -gt 0) {
        $achados += New-RxAchado -Area 'Virus' -Tipo 'SOFTWARE' -Gravidade 'CRITICO' `
            -Titulo 'Ameacas detectadas pelo antivirus do Windows' `
            -Evidencia ("{0} deteccao(oes) em 90 dias. Ultima: {1} - {2}" -f `
                        $ameacas.Count, $ameacas[0].Quando, `
                        ((@($ameacas | ForEach-Object { $_.Ameaca }) | Sort-Object -Unique | Select-Object -First 5) -join ', ')) `
            -ParaOCliente 'Foram encontrados programas maliciosos nesta maquina. Mesmo quando o antivirus remove o arquivo, costuma sobrar configuracao alterada. Nesse caso a formatacao nao e luxo: e a unica forma de garantir que nao sobrou nada.' `
            -Formatar 'SIM' `
            -Orcamento @(
                (New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Formatacao com instalacao limpa do Windows'),
                (New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Conferencia dos dados do cliente antes de restaurar (para nao devolver o virus)')
            )
    }

    $avs = @($c.Antivirus)
    $avsAtivos = @($avs | Where-Object { $_.Ligado })
    if ($avs.Count -eq 0) {
        $achados += New-RxAchado -Area 'Virus' -Tipo 'SOFTWARE' -Gravidade 'ATENCAO' `
            -Titulo 'Nao achei antivirus registrado' `
            -Evidencia 'nenhum produto no Centro de Seguranca' `
            -ParaOCliente 'A maquina esta sem antivirus ativo. Depois da formatacao vale deixar o do proprio Windows ligado, que ja basta para uso normal.' `
            -Formatar 'SIM' `
            -Orcamento @((New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Configuracao da protecao do Windows apos a instalacao'))
    } elseif ($avsAtivos.Count -eq 0) {
        $achados += New-RxAchado -Area 'Virus' -Tipo 'SOFTWARE' -Gravidade 'ATENCAO' `
            -Titulo 'Antivirus instalado mas desligado' `
            -Evidencia (($avs | ForEach-Object { "$($_.Nome): protecao em tempo real desligada" }) -join ' | ') `
            -ParaOCliente 'Tem antivirus instalado, mas a protecao esta desligada - as vezes porque um virus a desligou. Ficou aberto esse tempo todo.' `
            -Formatar 'SIM' `
            -Orcamento @((New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Formatacao e configuracao da protecao'))
    } elseif ($avsAtivos.Count -ge 2) {
        $achados += New-RxAchado -Area 'Virus' -Tipo 'SOFTWARE' -Gravidade 'ATENCAO' `
            -Titulo 'Mais de um antivirus ativo ao mesmo tempo' `
            -Evidencia (($avsAtivos | ForEach-Object { $_.Nome }) -join ' + ') `
            -ParaOCliente 'Dois antivirus ligados juntos brigam entre si e deixam a maquina lenta - sem proteger mais por isso. Precisa ficar um so.' `
            -Formatar 'SIM' `
            -Orcamento @((New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Remocao do antivirus duplicado / instalacao limpa'))
    }

    # Lixo instalado
    $lixoConhecido = @(
        'Baidu', 'Hao123', 'Ask Toolbar', 'Babylon', 'Delta Search', 'MyStart',
        'SearchProtect', 'OpenCandy', 'Advanced SystemCare', 'Driver Booster',
        'DriverPack', 'PC Optimizer', 'Registry Cleaner', 'Wondershare',
        'WebDiscover', 'Bandoo', 'Mindspark', 'Conduit', 'Amigo', 'Yandex',
        'Toolbar', 'Coupon', 'Shopper', 'Opera GX Stable'
    )
    $lixoAchado = @()
    foreach ($p in @($c.Programas)) {
        foreach ($termo in $lixoConhecido) {
            if ($p.Nome -like "*$termo*") { $lixoAchado += $p.Nome; break }
        }
    }
    $lixoAchado = @($lixoAchado | Sort-Object -Unique)
    if ($lixoAchado.Count -gt 0) {
        $achados += New-RxAchado -Area 'Programas' -Tipo 'SOFTWARE' -Gravidade 'CRITICO' `
            -Titulo 'Programas indesejados instalados' `
            -Evidencia (($lixoAchado | Select-Object -First 10) -join '; ') `
            -ParaOCliente 'Estes programas entraram junto com algum download e servem para mostrar propaganda, mudar a busca do navegador ou "vender limpeza". Eles deixam a maquina lenta de proposito. Desinstalar um por um nem sempre tira tudo; formatar tira.' `
            -Formatar 'SIM' `
            -Orcamento @((New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Formatacao com instalacao limpa do Windows'))
    }

    if (@($c.Programas).Count -ge 120) {
        $achados += New-RxAchado -Area 'Programas' -Tipo 'SOFTWARE' -Gravidade 'ATENCAO' `
            -Titulo 'Excesso de programas instalados' `
            -Evidencia "$(@($c.Programas).Count) programas" `
            -ParaOCliente 'Tem muita coisa instalada, e boa parte nao e usada. Cada um deixa servico e atualizador rodando no fundo. Isso soma.' `
            -Formatar 'SIM' `
            -Orcamento @((New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Levantamento dos programas que o cliente realmente usa, para reinstalar so esses'))
    }

    $inicializacao = @($c.Inicializacao)
    if ($inicializacao.Count -ge 12) {
        $achados += New-RxAchado -Area 'Inicializacao' -Tipo 'SOFTWARE' -Gravidade 'ATENCAO' `
            -Titulo 'Muita coisa abrindo junto com o Windows' `
            -Evidencia "$($inicializacao.Count) programas na inicializacao" `
            -ParaOCliente 'Tudo isso tenta abrir ao mesmo tempo quando a maquina liga, e e por isso que ela demora para ficar usavel. Depois da formatacao, so o necessario volta.' `
            -Formatar 'SIM' `
            -Orcamento @((New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Ajuste do que inicia com o Windows'))
    }

    if ($c.BootSegundos -and $c.BootSegundos -ge 90) {
        $achados += New-RxAchado -Area 'Inicializacao' -Tipo 'SOFTWARE' -Gravidade 'ATENCAO' `
            -Titulo 'Tempo de inicializacao muito alto (medido)' `
            -Evidencia "$($c.BootSegundos) segundos em media nas ultimas inicializacoes" `
            -ParaOCliente "A maquina esta levando cerca de $([math]::Round($c.BootSegundos / 60, 1)) minuto(s) para ligar. Esse numero foi medido pelo proprio Windows, nao foi estimado. Uma instalacao limpa em SSD costuma cair para menos de 30 segundos." `
            -Formatar 'EM PARTE' `
            -Orcamento @((New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Instalacao limpa e ajuste da inicializacao'))
    }

    # Espaco em disco
    foreach ($v in @($c.Volumes)) {
        if ($v.TotalGB -gt 0 -and $v.LivrePct -lt 10) {
            $achados += New-RxAchado -Area 'Espaco' -Tipo 'SOFTWARE' -Gravidade 'ATENCAO' `
                -Titulo "Disco $($v.Letra) praticamente cheio" `
                -Evidencia "$($v.LivreGB) GB livres de $($v.TotalGB) GB ($($v.LivrePct)%)" `
                -ParaOCliente 'O Windows precisa de espaco vazio para trabalhar. Com o disco cheio assim ele nao consegue nem atualizar, e fica lento. Isso a formatacao resolve - mas o cliente precisa saber que os arquivos dele ocupam esse espaco, e vao voltar a ocupar.' `
                -Formatar 'SIM' `
                -Orcamento @((New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Organizacao dos dados do cliente / orientacao de armazenamento'))
        }
    }

    # Sistema machucado
    if ($c.DiscoSujo -eq $true) {
        $achados += New-RxAchado -Area 'Windows' -Tipo 'SOFTWARE' -Gravidade 'ATENCAO' `
            -Titulo 'O volume do Windows esta marcado como "sujo"' `
            -Evidencia 'fsutil dirty query C: = sujo (chkdsk pendente)' `
            -ParaOCliente 'O Windows marcou o disco como "precisa ser verificado" - isso acontece depois de desligamento forcado ou erro de gravacao. Existe arquivo inconsistente ai.' `
            -Formatar 'SIM' `
            -Orcamento @((New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Verificacao do sistema de arquivos / instalacao limpa'))
    }

    # Windows fora de suporte
    $win = [string] $c.Sistema.Windows
    $build = [int] $c.Sistema.BuildNumero
    if ($win -match 'Windows 7|Windows 8|Vista|Windows XP') {
        $achados += New-RxAchado -Area 'Windows' -Tipo 'SOFTWARE' -Gravidade 'CRITICO' `
            -Titulo 'Windows sem suporte da Microsoft' `
            -Evidencia "$win (build $build)" `
            -ParaOCliente 'Esta versao do Windows nao recebe mais correcao de seguranca. Na pratica, qualquer falha nova descoberta fica aberta para sempre nesta maquina. Trocar o sistema nao e so por velocidade, e por seguranca.' `
            -Formatar 'SIM' `
            -Orcamento @(
                (New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Instalacao de versao atual do Windows'),
                (New-RxItemOrcamento -Grupo 'LICENCA' -Item 'Verificar licenca do Windows para a versao nova')
            )
    } elseif ($win -match 'Windows 10' -and $build -gt 0 -and $build -lt 19045) {
        $achados += New-RxAchado -Area 'Windows' -Tipo 'SOFTWARE' -Gravidade 'ATENCAO' `
            -Titulo 'Windows 10 em versao antiga' `
            -Evidencia "build $build (a ultima do 10 e a 19045)" `
            -ParaOCliente 'A maquina esta numa versao antiga do Windows 10, que tambem ja saiu do suporte. Na formatacao ja entra uma versao atual.' `
            -Formatar 'SIM' `
            -Orcamento @((New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Instalacao de versao atual do Windows'))
    }

    if ($c.AtivacaoOk -eq $false) {
        $achados += New-RxAchado -Area 'Licenca' -Tipo 'SOFTWARE' -Gravidade 'ATENCAO' `
            -Titulo 'Windows nao esta ativado' `
            -Evidencia "ativacao: $($c.Ativacao)" `
            -ParaOCliente 'O Windows desta maquina nao esta ativado. Isso precisa entrar no orcamento: depois de formatar, ou usamos uma licenca que o cliente ja tenha, ou ele compra uma. Nao e algo que eu resolva formatando.' `
            -Formatar 'NAO' `
            -Orcamento @(
                (New-RxItemOrcamento -Grupo 'LICENCA'    -Item 'Licenca do Windows (confirmar com o cliente se ja possui)'),
                (New-RxItemOrcamento -Grupo 'OBSERVACAO' -Item 'Sem licenca valida o Windows fica com marca d agua e limita personalizacao')
            )
    }

    if ($c.AtualizacoesPendentes -and $c.AtualizacoesPendentes -ge 20) {
        $achados += New-RxAchado -Area 'Windows' -Tipo 'SOFTWARE' -Gravidade 'ATENCAO' `
            -Titulo 'Muitas atualizacoes pendentes' `
            -Evidencia "$($c.AtualizacoesPendentes) atualizacoes nao instaladas" `
            -ParaOCliente 'A maquina esta muito atrasada de atualizacao. Costuma ser disco cheio ou o Windows Update quebrado. Depois da instalacao limpa isso volta a funcionar sozinho.' `
            -Formatar 'SIM' `
            -Orcamento @((New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Atualizacao completa do Windows apos a instalacao'))
    }

    if ($c.Sistema.DiasLigada -ge 30) {
        $achados += New-RxAchado -Area 'Windows' -Tipo 'SOFTWARE' -Gravidade 'INFO' `
            -Titulo 'Maquina sem reiniciar ha muito tempo' `
            -Evidencia "$($c.Sistema.DiasLigada) dias desde o ultimo boot" `
            -ParaOCliente 'A maquina nao e reiniciada ha semanas. Parte da lentidao de hoje pode ser so isso. Vale reiniciar antes de decidir qualquer coisa.' `
            -Formatar 'SIM' `
            -Orcamento @()
    }

    # ======================================================================
    # MEMORIA
    # ======================================================================
    if ($Memoria) {
        $achados += @(Get-RxAchadosMemoria -Memoria $Memoria -Coleta $c)
    }

    return $achados
}

# --------------------------------------------------------------------------
function Get-RxAchadosMemoria {
    [CmdletBinding()]
    param([Parameter(Mandatory)] $Memoria, $Coleta)

    $achados = @()
    $m = $Memoria

    # ----------------------------------------------------------------------
    # 1. O teste do Windows ja rodou? Se rodou e achou erro, acabou a duvida.
    # ----------------------------------------------------------------------
    if ($m.TesteWindows.AchouErro) {
        $quando = @($m.TesteWindows.Resultados | Where-Object { $_.AchouErro })[0].Quando
        $achados += New-RxAchado -Area 'Memoria' -Tipo 'HARDWARE' -Gravidade 'CRITICO' `
            -Titulo 'MEMORIA COM DEFEITO CONFIRMADO PELO TESTE DO WINDOWS' `
            -Evidencia ("o teste de memoria do Windows rodou em {0} e ENCONTROU problema de hardware" -f $quando.ToString('dd/MM/yyyy HH:mm')) `
            -ParaOCliente 'Nao e suspeita: o teste de memoria do proprio Windows ja rodou nesta maquina e encontrou defeito. Memoria com defeito corrompe arquivo, da tela azul e faz o Windows parar de abrir. Formatar nao conserta nada disso - o pente precisa ser trocado. Pior: se formatar com a memoria ruim, a propria instalacao pode sair corrompida e o servico tem que ser refeito.' `
            -Formatar 'NAO' `
            -Orcamento @(
                (New-RxItemOrcamento -Grupo 'PECA'    -Item 'Pente de memoria novo (substituir o defeituoso)'),
                (New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Identificar qual pente esta ruim testando um por vez'),
                (New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Instalacao do Windows DEPOIS da troca da memoria')
            )
    }

    # ----------------------------------------------------------------------
    # 2. As telas azuis: o codigo diz se aponta para memoria ou para driver.
    #    Mesmo sintoma para o cliente, orcamento oposto.
    # ----------------------------------------------------------------------
    $bugs = @($m.Bugchecks)
    if ($bugs.Count -gt 0) {

        $porMemoria = @($bugs | Where-Object { $_.Aponta -eq 'MEMORIA' })
        $porDriver  = @($bugs | Where-Object { $_.Aponta -eq 'DRIVER' })
        $porDisco   = @($bugs | Where-Object { $_.Aponta -eq 'DISCO' })
        $fortesMem  = @($porMemoria | Where-Object { $_.Forca -eq 'forte' })

        # Monta "0x1A MEMORY_MANAGEMENT x13" em vez de listar 13 linhas iguais.
        function Resumir($lista) {
            $grupos = $lista | Group-Object Codigo | Sort-Object Count -Descending
            return (($grupos | ForEach-Object {
                $n = $_.Group[0].Nome
                if ($_.Count -gt 1) { "$($_.Name) $n x$($_.Count)" } else { "$($_.Name) $n" }
            }) -join '; ')
        }

        $suspeitaMemoria = ($fortesMem.Count -ge 1 -or $porMemoria.Count -ge 2)

        if ($suspeitaMemoria -and -not $m.TesteWindows.AchouErro) {

            # Quando foi a ultima? Um surto que acabou ha dois meses nao e o
            # mesmo problema que um surto que continua - e cobrar troca de
            # peca por algo que parou sozinho queima a confianca do cliente.
            $ultima = $porMemoria[0].Quando
            $diasAtras = [math]::Round(((Get-Date) - $ultima).TotalDays)
            $recente = ($diasAtras -le 30)

            if ($recente) {
                $achados += New-RxAchado -Area 'Memoria' -Tipo 'HARDWARE' -Gravidade 'CRITICO' `
                    -Titulo 'As telas azuis apontam para a MEMORIA' `
                    -Evidencia ("{0} tela(s) azul em {1} dias com codigo de memoria (ultima ha {2} dia(s)): {3}" -f `
                                $porMemoria.Count, $m.Dias, $diasAtras, (Resumir $porMemoria)) `
                    -ParaOCliente 'Cada tela azul deixa gravado um codigo que diz o que falhou. Os codigos desta maquina sao os de erro de memoria, e repetiram. Isso muda o servico: formatar nao resolve erro de memoria, e vale testar a memoria ANTES de instalar o Windows - instalar com memoria ruim pode sair com defeito e ter que refazer.' `
                    -Formatar 'NAO' `
                    -Orcamento @(
                        (New-RxItemOrcamento -Grupo 'SERVICO'    -Item 'Teste de memoria (reinicia a maquina, 20 a 60 min) ANTES de formatar'),
                        (New-RxItemOrcamento -Grupo 'OBSERVACAO' -Item 'Se o teste confirmar, entra pente de memoria novo - definir valor depois do teste')
                    )
            } else {
                $achados += New-RxAchado -Area 'Memoria' -Tipo 'HARDWARE' -Gravidade 'ATENCAO' `
                    -Titulo 'Houve surto de telas azuis de memoria, mas parou' `
                    -Evidencia ("{0} tela(s) azul com codigo de memoria, a ultima ha {1} dias ({2}): {3}" -f `
                                $porMemoria.Count, $diasAtras, $ultima.ToString('dd/MM/yyyy'), (Resumir $porMemoria)) `
                    -ParaOCliente ("Esta maquina deu varias telas azuis com codigo de erro de memoria, mas a ultima foi em {0} e desde entao nao houve mais. Isso costuma significar uma de duas coisas: alguem ja mexeu (trocou pente, reencaixou, tirou um overclock), ou o defeito e intermitente e esta quieto. Vale perguntar ao cliente o que mudou nessa epoca. Nao cobre troca de peca sem testar - mas tambem nao garanta que esta resolvido." -f $ultima.ToString('MMMM/yyyy')) `
                    -Formatar 'NAO' `
                    -Orcamento @(
                        (New-RxItemOrcamento -Grupo 'OBSERVACAO' -Item 'Perguntar ao cliente o que foi feito na maquina na epoca das telas azuis'),
                        (New-RxItemOrcamento -Grupo 'SERVICO'    -Item 'Teste de memoria para confirmar se o problema esta resolvido')
                    )
            }
        }

        if ($porDriver.Count -gt 0 -and $porDriver.Count -ge $porMemoria.Count) {
            $achados += New-RxAchado -Area 'Estabilidade' -Tipo 'SOFTWARE' -Gravidade 'ATENCAO' `
                -Titulo 'Telas azuis com codigo de driver' `
                -Evidencia ("{0} tela(s) azul apontando driver: {1}" -f $porDriver.Count, (Resumir $porDriver)) `
                -ParaOCliente 'Estes codigos de tela azul sao de driver, nao de peca. Driver e software: a instalacao limpa com os drivers certos do fabricante resolve. Esse e o caso bom - entra em mao de obra, sem peca.' `
                -Formatar 'SIM' `
                -Orcamento @((New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Formatacao com instalacao dos drivers do fabricante'))
        }

        if ($porDisco.Count -gt 0) {
            $achados += New-RxAchado -Area 'Disco' -Tipo 'HARDWARE' -Gravidade 'ATENCAO' `
                -Titulo 'Telas azuis com codigo de disco' `
                -Evidencia ("{0} tela(s) azul apontando disco: {1}" -f $porDisco.Count, (Resumir $porDisco)) `
                -ParaOCliente 'Estes codigos aparecem quando o Windows nao consegue ler do disco o que precisava. Junto com os outros sinais de disco deste laudo, reforca que o problema e a peca.' `
                -Formatar 'NAO' `
                -Orcamento @((New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Conferir o disco junto com o teste de memoria'))
        }
    }

    # ----------------------------------------------------------------------
    # 3. Pente misturado. Funciona quase sempre - e quando nao funciona, da
    #    instabilidade que ninguem relaciona com a memoria.
    # ----------------------------------------------------------------------
    $p = $m.Pentes
    $misturas = @()
    if ($p.MisturaVelocidade) { $misturas += 'velocidades diferentes' }
    if ($p.MisturaTamanho)    { $misturas += 'tamanhos diferentes' }
    if ($p.MisturaMarca)      { $misturas += 'marcas diferentes' }
    if ($p.MisturaModelo)     { $misturas += 'modelos diferentes' }

    if ($misturas.Count -gt 0 -and $p.Quantidade -gt 1) {
        $lista = (@($p.Pentes | ForEach-Object { "$($_.Slot): $($_.GB) GB $($_.MHzNominal) MHz $($_.Fabricante)" }) -join ' | ')
        $gravidade = if ($p.MisturaVelocidade) { 'ATENCAO' } else { 'INFO' }

        $achados += New-RxAchado -Area 'Memoria' -Tipo 'HARDWARE' -Gravidade $gravidade `
            -Titulo ("Pentes de memoria misturados ({0})" -f ($misturas -join ', ')) `
            -Evidencia $lista `
            -ParaOCliente 'Os pentes de memoria desta maquina nao sao iguais. Na maioria das vezes funciona, e nao e defeito - mas e a primeira coisa a olhar quando a maquina da tela azul sem explicacao, porque pente diferente as vezes nao conversa bem com o outro. Se houver instabilidade, testar com um pente de cada vez resolve a duvida de graca, sem comprar nada.' `
            -Formatar 'NAO' `
            -Orcamento @(
                (New-RxItemOrcamento -Grupo 'OBSERVACAO' -Item 'Memoria com pentes diferentes - se houver instabilidade, testar com um pente de cada vez antes de comprar peca')
            )
    }

    if (@($p.AbaixoDoNominal).Count -gt 0) {
        $det = (@($p.AbaixoDoNominal | ForEach-Object { "$($_.Slot): roda a $($_.MHzReal) MHz mas e de $($_.MHzNominal) MHz" }) -join ' | ')
        $achados += New-RxAchado -Area 'Memoria' -Tipo 'LIMITE' -Gravidade 'INFO' `
            -Titulo 'Memoria rodando abaixo da velocidade dela' `
            -Evidencia $det `
            -ParaOCliente 'A memoria instalada e mais rapida do que a velocidade em que esta trabalhando. Normalmente e so a configuracao da placa, e da para acertar sem comprar nada - ganho pequeno, mas de graca. Em alguns casos a placa nao suporta a velocidade do pente, e ai nao tem o que fazer.' `
            -Formatar 'NAO' `
            -Orcamento @((New-RxItemOrcamento -Grupo 'OBSERVACAO' -Item 'Conferir na BIOS se a memoria pode rodar na velocidade nominal'))
    }

    # ----------------------------------------------------------------------
    # 4. Pressao de memoria: a maquina esta lenta por falta de RAM?
    # ----------------------------------------------------------------------
    if ($m.Pressao) {
        $pr = $m.Pressao
        $faltando = ($pr.DisponivelMB -and $pr.DisponivelMB -lt 500) -or ($pr.CompromissoPct -ge 90)

        if ($faltando) {
            $comoUpgrade = if ($p.SlotsLivres -gt 0) {
                "Tem {0} slot(s) livre(s): da para ACRESCENTAR memoria sem jogar fora a que existe - e o upgrade mais barato que existe." -f $p.SlotsLivres
            } else {
                'Os slots estao todos ocupados: para aumentar a memoria e preciso TROCAR os pentes por maiores, nao da para somar.'
            }

            $achados += New-RxAchado -Area 'Memoria' -Tipo 'LIMITE' -Gravidade 'ATENCAO' `
                -Titulo 'A maquina esta sem memoria sobrando AGORA' `
                -Evidencia ("disponivel: {0} MB | memoria comprometida: {1}% ({2} GB de {3} GB) | leituras do disco por segundo: {4}" -f `
                            $pr.DisponivelMB, $pr.CompromissoPct, $pr.CompromissoGB, $pr.LimiteGB, $pr.LeiturasDoDisco) `
                -ParaOCliente ("Neste momento a maquina esta no limite da memoria. Quando acaba a memoria, o Windows passa a usar o disco no lugar dela - e disco e centenas de vezes mais lento. E isso que o usuario sente como 'travou do nada'. Formatar da alivio no comeco, porque sobra menos coisa aberta, mas o limite volta assim que ele reinstalar o que usa. $comoUpgrade") `
                -Formatar 'EM PARTE' `
                -Orcamento @(
                    (New-RxItemOrcamento -Grupo 'PECA'    -Item $(if ($p.SlotsLivres -gt 0) { "Pente de memoria adicional (ha $($p.SlotsLivres) slot livre; maximo da placa: $($p.MaximoGB) GB)" } else { "Pentes de memoria maiores para substituir os atuais (maximo da placa: $($p.MaximoGB) GB)" })),
                    (New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Instalacao da memoria')
                )
        }

        if ($pr.LeiturasDoDisco -and $pr.LeiturasDoDisco -gt 50) {
            $achados += New-RxAchado -Area 'Memoria' -Tipo 'LIMITE' -Gravidade 'ATENCAO' `
                -Titulo 'A maquina esta usando o disco como memoria neste momento' `
                -Evidencia ("{0} leituras de pagina do disco por segundo" -f $pr.LeiturasDoDisco) `
                -ParaOCliente 'Esta acontecendo agora: a maquina esta buscando no disco dados que deveriam estar na memoria. E o sintoma mais direto de falta de memoria, e explica travada com o disco trabalhando sem parar.' `
                -Formatar 'EM PARTE' `
                -Orcamento @((New-RxItemOrcamento -Grupo 'OBSERVACAO' -Item 'Falta de memoria confirmada em uso real - priorizar o upgrade de memoria no orcamento'))
        }
    }

    # ----------------------------------------------------------------------
    # 5. Vale pedir o teste de verdade?
    # ----------------------------------------------------------------------
    $suspeitaDeMemoria = @($achados | Where-Object { $_.Area -eq 'Memoria' -and $_.Tipo -eq 'HARDWARE' -and $_.Gravidade -in @('CRITICO', 'ATENCAO') }).Count -gt 0
    $wheaRuim = @($Coleta.EventosHardware | Where-Object { -not $_.Corrigido }).Count -gt 0

    if (($suspeitaDeMemoria -or $wheaRuim) -and -not $m.TesteWindows.JaRodou) {
        $achados += New-RxAchado -Area 'Memoria' -Tipo 'HARDWARE' -Gravidade 'ATENCAO' `
            -Titulo 'A memoria nunca foi testada nesta maquina' `
            -Evidencia 'nao existe registro de teste de memoria no log de eventos' `
            -ParaOCliente 'Existe suspeita de memoria neste laudo e a memoria nunca foi testada aqui. O teste e gratuito (ja vem no Windows), mas precisa reiniciar a maquina e leva de 20 a 60 minutos. Vale fazer ANTES de formatar: se a memoria estiver ruim, a instalacao nova pode sair corrompida e o servico tem que ser refeito de graca. As instrucoes estao no fim desta secao do laudo.' `
            -Formatar 'NAO' `
            -Orcamento @((New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Teste de memoria antes de iniciar a formatacao'))
    } elseif ($m.TesteWindows.JaRodou -and -not $m.TesteWindows.AchouErro) {
        $achados += New-RxAchado -Area 'Memoria' -Tipo 'HARDWARE' -Gravidade 'INFO' `
            -Titulo 'Memoria ja testada e aprovada' `
            -Evidencia ("teste do Windows em {0}: nenhum erro encontrado" -f $m.TesteWindows.UltimoTeste.ToString('dd/MM/yyyy HH:mm')) `
            -ParaOCliente 'A memoria desta maquina ja foi testada e passou. Vale lembrar que teste limpo nao garante para sempre - defeito intermitente pode nao aparecer num teste curto - mas por enquanto a memoria nao e suspeita.' `
            -Formatar 'NAO' `
            -Orcamento @()
    }

    if (@($m.Dumps).Count -gt 0) {
        $d = @($m.Dumps)[0]
        $achados += New-RxAchado -Area 'Memoria' -Tipo 'SOFTWARE' -Gravidade 'INFO' `
            -Titulo 'Existe arquivo de despejo da tela azul guardado' `
            -Evidencia ("{0} arquivo(s). Mais recente: {1} ({2} MB, {3})" -f @($m.Dumps).Count, $d.Arquivo, $d.MB, $d.Quando.ToString('dd/MM/yyyy')) `
            -ParaOCliente 'A maquina guardou o arquivo que o Windows gera na tela azul. Se precisar saber exatamente qual driver causou, esse arquivo responde - abre no WinDbg ou no BlueScreenView. Vale copiar antes de formatar, porque a formatacao apaga.' `
            -Formatar 'NAO' `
            -Orcamento @((New-RxItemOrcamento -Grupo 'OBSERVACAO' -Item 'Copiar o arquivo de despejo antes de formatar, caso precise identificar o driver culpado'))
    }

    return $achados
}

# --------------------------------------------------------------------------
function Get-RxVeredito {
    [CmdletBinding()]
    param([array] $Achados)

    $hwCritico  = @($Achados | Where-Object { $_.Tipo -eq 'HARDWARE' -and $_.Gravidade -eq 'CRITICO' })
    $hwAtencao  = @($Achados | Where-Object { $_.Tipo -eq 'HARDWARE' -and $_.Gravidade -eq 'ATENCAO' })
    $swCritico  = @($Achados | Where-Object { $_.Tipo -eq 'SOFTWARE' -and $_.Gravidade -in @('CRITICO', 'ATENCAO') })
    $limites    = @($Achados | Where-Object { $_.Tipo -eq 'LIMITE' })

    if ($hwCritico.Count -gt 0) {
        return [pscustomobject]@{
            Titulo = 'NAO FORMATE AINDA - TEM PECA COM DEFEITO'
            Texto  = @(
                'Existe defeito fisico confirmado nesta maquina. Formatar por cima nao resolve:',
                'o problema volta em poucos dias, o cliente acha que o servico foi mal feito e',
                'voce perde o cliente e o trabalho.',
                '',
                'Ordem certa: resolver a peca primeiro, instalar o Windows no hardware bom depois.',
                'Isso tambem muda o orcamento - tem peca envolvida, nao e so mao de obra.'
            ) -join "`n"
            Cor = 'Red'
        }
    }

    if ($hwAtencao.Count -gt 0 -and $swCritico.Count -gt 0) {
        return [pscustomobject]@{
            Titulo = 'FORMATAR RESOLVE A MAIOR PARTE, MAS TEM HARDWARE A CONFERIR'
            Texto  = @(
                'A sujeira de software explica boa parte do problema e a formatacao resolve.',
                'Mas ha sinal de hardware que precisa ser conferido ANTES de fechar o preco,',
                'senao o custo da peca aparece depois e o cliente nao esperava.'
            ) -join "`n"
            Cor = 'Yellow'
        }
    }

    if ($hwAtencao.Count -gt 0) {
        return [pscustomobject]@{
            Titulo = 'HARDWARE A CONFERIR ANTES DE FORMATAR'
            Texto  = @(
                'Nao achei sujeira de software que justifique formatar, mas achei sinal de hardware.',
                'Formatar aqui provavelmente nao vai mudar nada para o cliente.',
                'Confira a peca primeiro.'
            ) -join "`n"
            Cor = 'Yellow'
        }
    }

    if ($swCritico.Count -gt 0 -and $limites.Count -gt 0) {
        return [pscustomobject]@{
            Titulo = 'FORMATAR RESOLVE - MAS AVISE DO LIMITE DA MAQUINA'
            Texto  = @(
                'O hardware esta sao. A lentidao e sujeira de software, e a formatacao resolve.',
                '',
                'Porem esta maquina tem limite de peca (ver os itens marcados como LIMITE).',
                'Diga isso ANTES de cobrar: ela vai ficar boa, nao vai ficar rapida.',
                'Se o cliente quer rapida, o upgrade entra no mesmo orcamento - e a hora de oferecer.'
            ) -join "`n"
            Cor = 'Cyan'
        }
    }

    if ($swCritico.Count -gt 0) {
        return [pscustomobject]@{
            Titulo = 'FORMATAR RESOLVE'
            Texto  = @(
                'O hardware esta sao e o problema e software. A formatacao resolve, e voce pode',
                'prometer melhora com seguranca. Orcamento so de mao de obra.'
            ) -join "`n"
            Cor = 'Green'
        }
    }

    if ($limites.Count -gt 0) {
        return [pscustomobject]@{
            Titulo = 'MAQUINA SA, MAS FRACA - FORMATAR NAO E O QUE ELA PRECISA'
            Texto  = @(
                'Nao achei defeito nem sujeira grave. O que existe e limite de hardware.',
                'Formatar vai dar pouca diferenca; o que muda e o upgrade.',
                'Vender formatacao aqui e vender o que nao resolve.'
            ) -join "`n"
            Cor = 'Cyan'
        }
    }

    return [pscustomobject]@{
        Titulo = 'MAQUINA SAUDAVEL - NAO ACHEI MOTIVO PARA FORMATAR'
        Texto  = @(
            'Nenhum defeito de hardware e nenhuma sujeira relevante de software.',
            'Se o cliente reclama de lentidao, o problema pode estar em algo que esta',
            'ferramenta nao ve: internet, um programa especifico, ou uso.',
            'Investigue antes de formatar - e antes de cobrar por isso.'
        ) -join "`n"
        Cor = 'Green'
    }
}

# --------------------------------------------------------------------------
function Get-RxOrcamento {
    [CmdletBinding()]
    param([array] $Achados, $Backup)

    $itens = @()
    foreach ($a in $Achados) {
        foreach ($i in @($a.Orcamento)) { $itens += $i }
    }

    # Backup entra sempre que existe dado do cliente para salvar: e trabalho
    # real, e e o item que os tecnicos mais esquecem de cobrar.
    if ($Backup -and $Backup.TotalGB -gt 0) {
        $itens += New-RxItemOrcamento -Grupo 'SERVICO' -Item ("Backup dos dados do cliente ({0} GB, {1} arquivos)" -f $Backup.TotalGB, $Backup.TotalArquivos)
        $itens += New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Restauracao dos dados depois da instalacao'
        if ($Backup.TotalGB -ge 100) {
            $itens += New-RxItemOrcamento -Grupo 'OBSERVACAO' -Item ("Volume alto de dados ({0} GB) - prever tempo de copia e midia de destino com espaco" -f $Backup.TotalGB)
        }
        if ($Backup.TotalEhParcial) {
            $quais = (@($Backup.PerfisNaoLidos | ForEach-Object { $_.Usuario }) -join ', ')
            $itens += New-RxItemOrcamento -Grupo 'OBSERVACAO' -Item ("O total de backup esta INCOMPLETO: nao foi possivel ler o perfil de {0}. Refaca a analise como administrador antes de fechar o preco do backup" -f $quais)
        }
        if ($Backup.ArquivosSoNaNuvem -gt 0) {
            $itens += New-RxItemOrcamento -Grupo 'OBSERVACAO' -Item ("{0} arquivo(s) do OneDrive estao apenas na nuvem - precisam ser baixados ANTES de formatar ou serao perdidos" -f $Backup.ArquivosSoNaNuvem)
        }
    }

    $temFormatacao = @($itens | Where-Object { $_.Item -match 'instalacao do Windows|instalacao limpa|Formatacao' }).Count -gt 0
    if ($temFormatacao) {
        $itens += New-RxItemOrcamento -Grupo 'SERVICO' -Item 'Instalacao dos programas de uso do cliente (Office, navegador, impressora)'
    }

    $grupos = [ordered]@{}
    foreach ($grupo in @('PECA', 'LICENCA', 'SERVICO', 'OBSERVACAO')) {
        $lista = @($itens | Where-Object { $_.Grupo -eq $grupo } | ForEach-Object { $_.Item } | Sort-Object -Unique)
        if ($lista.Count -gt 0) { $grupos[$grupo] = $lista }
    }

    return $grupos
}

Export-ModuleMember -Function Get-RxAchados, Get-RxAchadosMemoria, Get-RxVeredito, Get-RxOrcamento,
                              New-RxAchado, New-RxItemOrcamento
