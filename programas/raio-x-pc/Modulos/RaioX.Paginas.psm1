#Requires -Version 5.1
<#
    RaioX.Paginas.psm1 - monta as quatro páginas do relatório.

      index.html            o resumo e o caminho para as outras
      01-diagnostico.html   o estado do PC, o backup e o orçamento
      02-memoria.html       memória: telas azuis, pentes, teste
      03-placa-mae.html     o que a placa aceita e o que dá para melhorar

    Por que separado e não um documento só: cada página tem uma plateia.
    O cliente que só quer o preço lê a 1. Quem vai decidir upgrade lê a 3.
    O técnico na bancada usa a 2. Documento único obriga todo mundo a rolar
    pelo que não é da sua conta — e papel grande demais não é lido.

    SOMENTE LEITURA: este módulo só monta texto.
#>

function Get-RxTomGravidade {
    param([array] $Achados)
    if (@($Achados | Where-Object { $_.Gravidade -eq 'CRITICO' }).Count -gt 0) { return 'ruim' }
    if (@($Achados | Where-Object { $_.Gravidade -eq 'ATENCAO' }).Count -gt 0) { return 'atencao' }
    return 'bom'
}

function Get-RxTomVeredito {
    param([string] $TituloVeredito)
    if ($TituloVeredito -match 'NÃO FORMATE|NAO FORMATE') { return 'ruim' }
    if ($TituloVeredito -match 'CONFERIR|MAS TEM|AVISE|FRACA')  { return 'atencao' }
    if ($TituloVeredito -match 'SAUDÁVEL|SAUDAVEL|RESOLVE')     { return 'bom' }
    return 'neutro'
}

# ==========================================================================
function New-RxHtmlDiagnostico {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] $Coleta,
        [Parameter(Mandatory)] [array] $Achados,
        [Parameter(Mandatory)] $Veredito,
        $Orcamento, $Backup,
        [string] $Cliente = '', [string] $Tecnico = ''
    )

    $c = $Coleta
    $corpo = ''

    $hw    = @($Achados | Where-Object { $_.Tipo -eq 'HARDWARE' -and $_.Gravidade -ne 'INFO' })
    $sw    = @($Achados | Where-Object { $_.Tipo -eq 'SOFTWARE' -and $_.Gravidade -ne 'INFO' })
    $lm    = @($Achados | Where-Object { $_.Tipo -eq 'LIMITE'   -and $_.Gravidade -ne 'INFO' })
    $notas = @($Achados | Where-Object { $_.Gravidade -eq 'INFO' })

    # ---------------- veredito ----------------
    $corpo += New-RxVeredito -Rotulo 'Conclusão da análise' -Titulo $Veredito.Titulo `
                             -Texto $Veredito.Texto -Tom (Get-RxTomVeredito $Veredito.Titulo)

    # ---------------- números ----------------
    $numeros = @(
        @{ Valor = $hw.Count; Nome = 'peça com defeito ou suspeita — formatar NÃO resolve'; Tom = $(if ($hw.Count -gt 0) { 'ruim' } else { 'bom' }) },
        @{ Valor = $sw.Count; Nome = 'problema de software — formatar RESOLVE'; Tom = $(if ($sw.Count -gt 0) { 'atencao' } else { 'bom' }) },
        @{ Valor = $lm.Count; Nome = 'limite de hardware — só melhora com upgrade'; Tom = $(if ($lm.Count -gt 0) { 'atencao' } else { '' }) },
        @{ Valor = $notas.Count; Nome = 'anotações que não são defeito'; Tom = '' }
    )
    if ($Backup) {
        $rotulo = if ($Backup.TotalEhParcial) { 'GB a salvar (no mínimo — total incompleto)' } else { 'GB de dados a salvar' }
        $numeros += @{ Valor = $Backup.TotalGB; Nome = $rotulo; Tom = $(if ($Backup.TotalEhParcial) { 'atencao' } else { '' }) }
    }

    $corpo += New-RxBloco -Titulo 'Resumo em números' `
        -Ajuda 'Cada problema encontrado foi classificado pelo que resolve. É essa separação que decide o orçamento: peça com defeito é custo de material, sujeira de software é mão de obra.' `
        -Conteudo (New-RxNumeros -Itens $numeros)

    # ---------------- o que formatar não resolve ----------------
    $interno = ''
    if ($hw.Count -eq 0) {
        $interno = New-RxAviso -Titulo 'Nenhum defeito de hardware encontrado' `
            -Texto 'Boa notícia para o orçamento: o serviço é de mão de obra, sem peça.' -Tom 'ok'
    } else {
        $ordem = @{ 'CRITICO' = 0; 'ATENCAO' = 1; 'INFO' = 2 }
        foreach ($a in ($hw | Sort-Object { $ordem[$_.Gravidade] })) {
            $interno += New-RxAchadoHtml -Achado $a
        }
    }
    $corpo += New-RxBloco -Titulo '1. O que formatar NÃO resolve' `
        -Ajuda 'Itens físicos. Instalar o Windows de novo não muda nenhum deles — e formatar por cima faz o problema voltar em poucos dias, com o cliente achando que o serviço foi mal feito.' `
        -Conteudo $interno

    # ---------------- o que formatar resolve ----------------
    $interno = ''
    if ($sw.Count -eq 0) {
        $interno = New-RxAviso -Titulo 'Nenhuma sujeira de software relevante' `
            -Texto 'Se a reclamação é de lentidão, formatar provavelmente não vai mudar o que o cliente sente. Investigue antes de vender o serviço.'
    } else {
        $ordem = @{ 'CRITICO' = 0; 'ATENCAO' = 1; 'INFO' = 2 }
        foreach ($a in ($sw | Sort-Object { $ordem[$_.Gravidade] })) {
            $interno += New-RxAchadoHtml -Achado $a
        }
    }
    $corpo += New-RxBloco -Titulo '2. O que formatar RESOLVE' `
        -Ajuda 'É isto que justifica o serviço. Tudo aqui desaparece com uma instalação limpa.' `
        -Conteudo $interno

    # ---------------- limite ----------------
    if ($lm.Count -gt 0) {
        $interno = ''
        foreach ($a in $lm) { $interno += New-RxAchadoHtml -Achado $a }
        $corpo += New-RxBloco -Titulo '3. O limite desta máquina' `
            -Ajuda 'Estas peças funcionam, mas são fracas para o uso de hoje. Diga isso ANTES de cobrar: a máquina vai ficar limpa, não vai ficar rápida. Se o cliente quer rápida, o upgrade entra no mesmo orçamento — e a página 3 mostra o que cabe nesta placa.' `
            -Conteudo $interno
    }

    # ---------------- anotações ----------------
    if ($notas.Count -gt 0) {
        $interno = ''
        foreach ($a in $notas) { $interno += New-RxAchadoHtml -Achado $a -SemResolve }
        $corpo += New-RxBloco -Titulo 'Anotações — não são defeito, não entram no preço' `
            -Ajuda 'Coisas que apareceram na análise e que não justificam serviço nem troca de peça. Ficam registradas para constar.' `
            -Conteudo $interno
    }

    # ---------------- backup ----------------
    if ($Backup) {
        $interno = ''

        if ($Backup.TotalEhParcial) {
            $quais = (@($Backup.PerfisNaoLidos | ForEach-Object { "$($_.Usuario)" }) -join ', ')
            $interno += New-RxAviso -Tom 'perigo' -Titulo "Este total está INCOMPLETO — no mínimo $($Backup.TotalGB) GB" `
                -Texto "Não foi possível ler o perfil de $quais, então os arquivos desse usuário não estão somados. O backup real é maior. Refaça a análise como administrador antes de dimensionar a mídia e o tempo, ou confirme com o cliente se esse usuário tem arquivo para salvar."
        }

        $midia = if ($Backup.TotalGB -le 15) { 'Cabe num pendrive de 32 GB.' }
                 elseif ($Backup.TotalGB -le 50) { 'Precisa de pendrive de 64 GB ou HD externo.' }
                 elseif ($Backup.TotalGB -le 200) { 'Precisa de HD externo. Reserve tempo: cópia nessa faixa leva horas.' }
                 else { 'Volume grande. HD externo obrigatório e a cópia pode levar o dia.' }

        $interno += New-RxNumeros -Itens @(
            @{ Valor = (Format-RxGB $Backup.TotalGB); Nome = 'total a salvar'; Tom = '' },
            @{ Valor = (Format-RxInteiro $Backup.TotalArquivos);   Nome = 'arquivos'; Tom = '' },
            @{ Valor = $Backup.ArquivosSoNaNuvem; Nome = 'arquivos só na nuvem — some se não baixar'; Tom = $(if ($Backup.ArquivosSoNaNuvem -gt 0) { 'ruim' } else { 'bom' }) }
        )
        $interno += "  <p class=`"ajuda`">$(Protect-RxHtml $midia)</p>`n"

        if ($Backup.ArquivosSoNaNuvem -gt 0) {
            $interno += New-RxAviso -Tom 'perigo' -Titulo 'Risco de perda: arquivos que só existem na nuvem' `
                -Texto "Há $($Backup.ArquivosSoNaNuvem) arquivo(s) que aparecem na pasta mas estão apenas no OneDrive. Copiar a pasta NÃO copia o conteúdo deles. Antes de formatar, confirme o login do OneDrive com o cliente e baixe esses arquivos, ou eles vão sumir sem aviso."
        }

        foreach ($p in @($Backup.Perfis)) {
            $interno += New-RxSubtitulo "Usuário: $($p.Usuario) — $(Format-RxGB $p.TotalGB)"
            $itens = ''
            foreach ($pasta in @($p.Pastas)) {
                $nuvem = if ($pasta.SoNaNuvem -gt 0) { " <span class=`"etiqueta et-critico`">$($pasta.SoNaNuvem) só na nuvem</span>" } else { '' }
                $itens += "    <li><span class=`"caixa`"></span><span class=`"texto`"><b>$(Protect-RxHtml $pasta.Pasta)</b>$nuvem<br><small style=`"color:var(--fraco)`">$(Protect-RxHtml $pasta.Caminho)</small></span><span class=`"peso`">$(Format-RxGB $pasta.GB) · $(Format-RxInteiro $pasta.Arquivos) arq.</span></li>`n"
            }
            foreach ($mail in @($p.Emails)) {
                $itens += "    <li><span class=`"caixa`"></span><span class=`"texto`"><b>Caixa de e-mail</b> <span class=`"etiqueta et-atencao`">não esquecer</span><br><small style=`"color:var(--fraco)`">$(Protect-RxHtml $mail.Arquivo)</small></span><span class=`"peso`">$(Format-RxGB $mail.GB)</span></li>`n"
            }
            foreach ($prog in @($p.Programas)) {
                $itens += "    <li><span class=`"caixa`"></span><span class=`"texto`"><b>$(Protect-RxHtml $prog.Programa)</b><br><small style=`"color:var(--fraco)`">favoritos, senhas salvas, conversas</small></span><span class=`"peso`">$(Format-RxGB $prog.GB)</span></li>`n"
            }
            $interno += "  <ul class=`"conferir`">`n$itens  </ul>`n"
        }

        if (@($Backup.ForaDoPerfil).Count -gt 0) {
            $interno += New-RxSubtitulo 'Pastas fora da área do usuário — as mais esquecidas'
            $itens = ''
            foreach ($f in @($Backup.ForaDoPerfil)) {
                $itens += "    <li><span class=`"caixa`"></span><span class=`"texto`">$(Protect-RxHtml $f.Caminho)</span><span class=`"peso`">$(Format-RxGB $f.GB) · $(Format-RxInteiro $f.Arquivos) arq.</span></li>`n"
            }
            $interno += "  <ul class=`"conferir`">`n$itens  </ul>`n"
        }

        $interno += New-RxSubtitulo 'Confirmar com o cliente antes de apagar o disco'
        $perguntas = @(
            'Senha do e-mail — sem ela a caixa não volta',
            'Login e senha do OneDrive / Google Drive',
            'Licença do Office e a conta de e-mail da assinatura',
            'Programa de trabalho específico (sistema da empresa, contábil, odonto)',
            'Certificado digital A1 (arquivo .pfx) e a senha dele',
            'Impressora: modelo e como está conectada',
            'Senha do Wi-Fi',
            'Jogos com progresso salvo na máquina'
        )
        $itens = ''
        foreach ($q in $perguntas) {
            $itens += "    <li><span class=`"caixa`"></span><span class=`"texto`">$(Protect-RxHtml $q)</span></li>`n"
        }
        $interno += "  <ul class=`"conferir`">`n$itens  </ul>`n"

        $corpo += New-RxBloco -Titulo 'O que salvar antes de formatar' `
            -Ajuda 'Marque cada item depois de copiar. O que não estiver nesta lista e for apagado não volta.' `
            -Conteudo $interno
    }

    # ---------------- orçamento ----------------
    $interno = ''
    if (-not $Orcamento -or $Orcamento.Keys.Count -eq 0) {
        $interno = New-RxAviso -Titulo 'Nenhum item de orçamento' -Texto 'A análise não encontrou motivo para serviço.' -Tom 'ok'
    } else {
        $rotulos = @{
            'PECA'       = 'Peças necessárias'
            'LICENCA'    = 'Licenças'
            'SERVICO'    = 'Serviços (mão de obra)'
            'OBSERVACAO' = 'Observações — não são itens de cobrança'
        }

        $linhas = ''
        foreach ($grupo in $Orcamento.Keys) {
            if ($grupo -eq 'OBSERVACAO') { continue }
            $linhas += "      <tr><td colspan=`"2`" class=`"grupo-orc`">$(Protect-RxHtml $rotulos[$grupo])</td></tr>`n"
            foreach ($item in $Orcamento[$grupo]) {
                $linhas += "      <tr><td>$(Protect-RxHtml $item)</td><td class=`"valor`">R$ _____________</td></tr>`n"
            }
        }
        $linhas += "      <tr class=`"total`"><td>TOTAL</td><td class=`"valor`">R$ _____________</td></tr>`n"

        $interno += "  <table class=`"orcamento`">`n$linhas  </table>`n"

        if ($Orcamento.Contains('OBSERVACAO')) {
            $interno += New-RxSubtitulo $rotulos['OBSERVACAO']
            $itens = ''
            foreach ($item in $Orcamento['OBSERVACAO']) {
                $itens += "    <li><span class=`"caixa`"></span><span class=`"texto`">$(Protect-RxHtml $item)</span></li>`n"
            }
            $interno += "  <ul class=`"conferir`">`n$itens  </ul>`n"
        }

        $interno += New-RxSubtitulo 'Cliente ciente de que'
        $ciente = @('Os dados serão apagados do disco na formatação',
                    'O backup listado acima foi conferido por ele')
        if ($hw.Count -gt 0) { $ciente += 'Existe PEÇA com defeito, e o problema volta se ela não for trocada' }
        if ($lm.Count -gt 0) { $ciente += 'A máquina tem limite de hardware e não vai ficar rápida sem upgrade' }
        $itens = ''
        foreach ($i in $ciente) {
            $itens += "    <li><span class=`"caixa`"></span><span class=`"texto`">$(Protect-RxHtml $i)</span></li>`n"
        }
        $interno += "  <ul class=`"conferir`">`n$itens  </ul>`n"

        $interno += @"
  <div class="assinatura">
    <div><div class="linha"></div><small>Assinatura do cliente</small></div>
    <div><div class="linha"></div><small>Prazo combinado</small></div>
    <div><div class="linha"></div><small>Data</small></div>
  </div>
"@
    }

    $corpo += New-RxBloco -Titulo 'Orçamento' `
        -Ajuda 'Itens levantados pela análise, sem valores — o preço é seu e muda com o cliente. Preencha na frente dele, item por item, mostrando a evidência de cada um nas seções acima.' `
        -Conteudo $interno

    # ---------------- montagem ----------------
    $identidade = New-RxIdentidade -Ordem @('Cliente', 'Técnico', 'Equipamento', 'Número de série', 'Nome na rede', 'Sistema', 'Processador', 'Memória', 'Disco', 'Data da análise') -Campos @{
        'Cliente'         = $(if ($Cliente) { $Cliente } else { '—' })
        'Técnico'         = $(if ($Tecnico) { $Tecnico } else { '—' })
        'Equipamento'     = "$($c.Sistema.Fabricante) $($c.Sistema.Modelo)"
        'Número de série' = $c.Sistema.NumeroSerie
        'Nome na rede'    = $c.Sistema.Nome
        'Sistema'         = $c.Sistema.Windows
        'Processador'     = $c.Processador.Nome
        'Memória'         = (Format-RxGB $c.Memoria.InstaladaGB)
        'Disco'           = $(if ($c.DiscoDoSistema) { "$($c.DiscoDoSistema.Nome) — $(Format-RxGB $c.DiscoDoSistema.TamanhoGB) ($($c.DiscoDoSistema.Midia))" } else { '—' })
        'Data da análise' = $c.Quando
    }

    $rodape = @"
<p><b>Análise somente de leitura.</b> Nada foi alterado nesta máquina: nenhum programa instalado ou removido, nenhuma configuração mudada, nenhum arquivo apagado.</p>
<p>Coletado por $(Protect-RxHtml $c.Coletor) em $(Protect-RxHtml $c.Quando).</p>
"@
    if (-not $c.Admin) {
        $rodape += '<p><b>Atenção:</b> a análise rodou sem privilégio de administrador. Parte da saúde do disco e dos logs pode não ter sido lida.</p>'
    }

    return New-RxPaginaHtml -Titulo 'Diagnóstico do PC — análise antes de formatar' `
        -Subtitulo "$($c.Sistema.Nome) · $($c.Quando)" `
        -Identidade $identidade `
        -Navegacao (New-RxNavegacao -Atual '01-diagnostico.html') `
        -Conteudo $corpo -Rodape $rodape
}

# ==========================================================================
function New-RxHtmlMemoria {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] $Coleta,
        [Parameter(Mandatory)] $Memoria,
        [array] $Achados = @(),
        [string] $Cliente = '', [string] $Tecnico = ''
    )

    $c = $Coleta
    $m = $Memoria
    $p = $m.Pentes
    $tw = $m.TesteWindows
    $bugs = @($m.Bugchecks)
    $porMemoria = @($bugs | Where-Object { $_.Aponta -eq 'MEMORIA' })
    $achadosMem = @($Achados | Where-Object { $_.Area -eq 'Memoria' })

    $corpo = ''

    # ---------------- veredito ----------------
    if ($tw.AchouErro) {
        $corpo += New-RxVeredito -Rotulo 'Diagnóstico de memória' -Tom 'ruim' `
            -Titulo 'Memória com defeito CONFIRMADO' `
            -Texto 'O teste de memória do próprio Windows já rodou nesta máquina e encontrou defeito. Não é suspeita. Formatar não conserta: o pente precisa ser trocado, e a troca tem de vir ANTES da instalação do Windows — instalar com memória ruim pode gerar uma instalação corrompida e o serviço teria que ser refeito.'
    } elseif ($porMemoria.Count -gt 0) {
        $dias = [math]::Round(((Get-Date) - $porMemoria[0].Quando).TotalDays)
        if ($dias -le 30) {
            $corpo += New-RxVeredito -Rotulo 'Diagnóstico de memória' -Tom 'ruim' `
                -Titulo 'As telas azuis apontam para a memória' `
                -Texto "Foram $($porMemoria.Count) tela(s) azul com código de erro de memória, a mais recente há $dias dia(s). Teste a memória ANTES de formatar."
        } else {
            $corpo += New-RxVeredito -Rotulo 'Diagnóstico de memória' -Tom 'atencao' `
                -Titulo 'Houve surto de telas azuis de memória, mas parou' `
                -Texto "Foram $($porMemoria.Count) tela(s) azul com código de memória, a última há $dias dias. Isso costuma significar uma de duas coisas: alguém já mexeu na máquina nessa época, ou o defeito é intermitente e está quieto. Pergunte ao cliente o que mudou. Não cobre troca de peça sem testar — mas também não garanta que está resolvido."
        }
    } elseif ($tw.JaRodou) {
        $corpo += New-RxVeredito -Rotulo 'Diagnóstico de memória' -Tom 'bom' `
            -Titulo 'Memória já testada e aprovada' `
            -Texto "O teste rodou em $($tw.UltimoTeste.ToString('dd/MM/yyyy HH:mm')) e não encontrou erro. Teste limpo não é garantia eterna — defeito intermitente pode não aparecer num teste curto — mas por enquanto a memória não é suspeita."
        } else {
        $corpo += New-RxVeredito -Rotulo 'Diagnóstico de memória' -Tom 'bom' `
            -Titulo 'Nenhum sinal de problema de memória' `
            -Texto 'Não houve tela azul com código de memória nem erro de hardware relacionado. A memória não é suspeita, e testar aqui seria deixar a máquina do cliente fora do ar sem ganho.'
    }

    # ---------------- números ----------------
    $corpo += New-RxBloco -Titulo 'A memória desta máquina' -Conteudo (
        (New-RxNumeros -Itens @(
            @{ Valor = (Format-RxGB $c.Memoria.InstaladaGB); Nome = 'instalados no total'; Tom = $(if ($c.Memoria.InstaladaGB -le 4) { 'ruim' } else { '' }) },
            @{ Valor = "$($p.Quantidade)/$($p.SlotsTotais)"; Nome = 'slots ocupados'; Tom = '' },
            @{ Valor = (Format-RxGB $p.MaximoGB); Nome = 'máximo que a placa aceita'; Tom = '' },
            @{ Valor = $porMemoria.Count; Nome = 'telas azuis apontando memória'; Tom = $(if ($porMemoria.Count -gt 0) { 'ruim' } else { 'bom' }) }
        )) +
        (New-RxSubtitulo 'Pentes instalados') +
        (New-RxTabela -Colunas @('Slot', 'Tamanho', 'Velocidade', 'Rodando a', 'Fabricante', 'Nº de série') `
            -Classes @('mono', 'num', 'num', 'num', '', 'mono') `
            -Linhas @(
                foreach ($pt in @($p.Pentes)) {
                    $real = if ($pt.MhzReal) { "$($pt.MHzReal) MHz" } else { '—' }
                    if ($pt.MHzReal -and $pt.MHzNominal -and $pt.MHzReal -lt $pt.MHzNominal) {
                        $real = "<span class=`"etiqueta et-atencao`">$($pt.MHzReal) MHz</span>"
                    }
                    ,@($pt.Slot, (Format-RxGB $pt.GB), "$($pt.MHzNominal) MHz", $real, $pt.Fabricante, $pt.NumeroSerie)
                }
            )) +
        # A diferença entre "o que está nos pentes" e "o que o Windows mostra"
        # é a pergunta que mais aparece no balcão: "comprei 16 e só tem 15,8?".
        # Explicar isso no papel evita a desconfiança de que faltou peça.
        $(
            $somaPentes = (@($p.Pentes) | Measure-Object -Property GB -Sum).Sum
            if ($somaPentes -and [Math]::Abs($somaPentes - $c.Memoria.InstaladaGB) -gt 0.1) {
                New-RxAviso -Titulo "Por que os pentes somam $(Format-RxGB $somaPentes) e o Windows mostra $(Format-RxGB $c.Memoria.InstaladaGB)?" `
                    -Texto 'Não falta peça e não é defeito. Uma parte da memória é reservada pelo hardware — em geral pelo vídeo integrado e pela própria placa — e some da conta do Windows. É normal, acontece em toda máquina, e vale explicar ao cliente antes que ele ache que foi enganado na compra.'
            } else { '' }
        )
    )

    # ---------------- telas azuis ----------------
    $interno = ''
    if ($bugs.Count -eq 0) {
        $interno = New-RxAviso -Tom 'ok' -Titulo "Nenhuma tela azul nos últimos $($m.Dias) dias" `
            -Texto 'Boa notícia e informação útil: se o cliente reclama de travamento, não é tela azul — é outra coisa.'
    } else {
        $ordemAponta = @{ 'MEMORIA' = 0; 'DISCO' = 1; 'DRIVER' = 2; 'INDEFINIDO' = 3 }
        $linhas = foreach ($g in ($bugs | Group-Object Codigo |
                        Sort-Object @{ e = { $ordemAponta[$_.Group[0].Aponta] } }, @{ e = 'Count'; Descending = $true })) {
            $b = $g.Group[0]
            $tom = switch ($b.Aponta) {
                'MEMORIA' { 'critico' }
                'DISCO'   { 'critico' }
                'DRIVER'  { 'azul' }
                default   { 'info' }
            }
            ,@($b.Codigo, $b.Nome, (New-RxEtiqueta -Texto $b.Aponta -Tipo $tom), $g.Count, $b.Forca)
        }

        $interno += New-RxTabela -Colunas @('Código', 'Nome do erro', 'Aponta para', 'Quantas vezes', 'Força do sinal') `
            -Classes @('mono', 'mono', '', 'num', '') -Linhas $linhas

        $interno += "  <p class=`"ajuda`" style=`"margin-top:14px`"><b>MEMÓRIA</b> = suspeita de pente ruim, formatar não resolve · <b>DRIVER</b> = software, formatar resolve · <b>DISCO</b> = o Windows não conseguiu ler do disco.</p>`n"

        $interno += New-RxSubtitulo 'As mais recentes, com data e hora'
        $linhas = foreach ($b in ($bugs | Select-Object -First 8)) {
            ,@($b.Quando.ToString('dd/MM/yyyy HH:mm'), $b.Codigo, $b.Nome, $b.Parametros)
        }
        $interno += New-RxTabela -Colunas @('Quando', 'Código', 'Nome', 'Parâmetros registrados') `
            -Classes @('mono', 'mono', 'mono', 'mono') -Linhas $linhas
    }

    $corpo += New-RxBloco -Titulo "Telas azuis nos últimos $($m.Dias) dias" `
        -Ajuda 'Cada tela azul deixa gravado um código. É esse código que separa memória ruim de driver ruim — mesmo sintoma para o cliente, orçamento oposto. Esta é a evidência que você mostra para justificar o preço.' `
        -Conteudo $interno

    # ---------------- teste do Windows ----------------
    $interno = ''
    if (-not $tw.JaRodou) {
        $interno += New-RxAviso -Titulo 'A memória nunca foi testada nesta máquina' `
            -Texto 'Não existe registro de teste de memória no log de eventos.'
    } elseif ($tw.AchouErro) {
        $interno += New-RxAviso -Tom 'perigo' -Titulo 'O teste já rodou e encontrou defeito' `
            -Texto 'Diagnóstico fechado: é peça. Com mais de um pente, teste um por vez no mesmo slot para descobrir se o problema é o pente ou o slot da placa — isso muda o orçamento, porque pente é barato e placa não é.'
    } else {
        $interno += New-RxAviso -Tom 'ok' -Titulo "Testada em $($tw.UltimoTeste.ToString('dd/MM/yyyy HH:mm')) — nenhum erro" `
            -Texto 'Lembre que teste limpo não garante para sempre: defeito intermitente pode não aparecer num teste curto.'
    }

    if (@($tw.Resultados).Count -gt 0) {
        $linhas = foreach ($r in @($tw.Resultados)) {
            $et = if ($r.AchouErro) { New-RxEtiqueta -Texto 'ERRO ENCONTRADO' -Tipo 'critico' } else { New-RxEtiqueta -Texto 'sem erro' -Tipo 'bom' }
            ,@($r.Quando.ToString('dd/MM/yyyy HH:mm'), $et, $r.Mensagem)
        }
        $interno += New-RxTabela -Colunas @('Quando', 'Resultado', 'Mensagem do Windows') -Classes @('mono', '', '') -Linhas $linhas
    }

    $corpo += New-RxBloco -Titulo 'Teste de memória do Windows' `
        -Ajuda 'O resultado de um teste anterior, se algum dia houve. Se houve e deu erro, o diagnóstico está fechado e não precisa testar de novo.' `
        -Conteudo $interno

    # ---------------- uso atual ----------------
    if ($m.Pressao) {
        $pr = $m.Pressao
        $tomUso = if ($pr.CompromissoPct -ge 90) { 'ruim' } elseif ($pr.CompromissoPct -ge 80) { 'atencao' } else { 'bom' }

        $interno = (New-RxNumeros -Itens @(
            @{ Valor = ((Format-RxInteiro $pr.DisponivelMB) + ' MB'); Nome = 'memória disponível agora'; Tom = $(if ($pr.DisponivelMB -lt 500) { 'ruim' } elseif ($pr.DisponivelMB -lt 1000) { 'atencao' } else { 'bom' }) },
            @{ Valor = "$($pr.CompromissoPct)%"; Nome = "comprometida — $(Format-RxGB $pr.CompromissoGB) de $(Format-RxGB $pr.LimiteGB)"; Tom = $tomUso },
            @{ Valor = $pr.LeiturasDoDisco; Nome = 'páginas/segundo buscadas no disco — se for alto, falta RAM'; Tom = $(if ($pr.LeiturasDoDisco -gt 50) { 'ruim' } else { 'bom' }) }
        ))
        $interno += New-RxBarra -Porcento $pr.CompromissoPct -Tom $tomUso

        if (@($pr.Paginacao).Count -gt 0) {
            $interno += New-RxSubtitulo 'Arquivo de paginação (a "memória de mentira", no disco)'
            $linhas = foreach ($pg in @($pr.Paginacao)) {
                ,@($pg.Arquivo, ((Format-RxInteiro $pg.AtualMB) + ' MB'), ((Format-RxInteiro $pg.PicoMB) + ' MB'), ((Format-RxInteiro $pg.MaximoMB) + ' MB'))
            }
            $interno += New-RxTabela -Colunas @('Arquivo', 'Em uso', 'Pico', 'Tamanho') -Classes @('mono', 'num', 'num', 'num') -Linhas $linhas
        }

        $corpo += New-RxBloco -Titulo 'Uso da memória no momento da análise' `
            -Ajuda 'Quando a memória acaba, o Windows passa a usar o disco no lugar dela — e disco é centenas de vezes mais lento. É isso que o usuário sente como "travou do nada". Esse número é foto do momento, não média.' `
            -Conteudo $interno
    }

    # ---------------- achados ----------------
    if ($achadosMem.Count -gt 0) {
        $interno = ''
        foreach ($a in $achadosMem) { $interno += New-RxAchadoHtml -Achado $a }
        $corpo += New-RxBloco -Titulo 'O que isso significa para o serviço' -Conteudo $interno
    }

    # ---------------- como testar ----------------
    $suspeita = @($achadosMem | Where-Object { $_.Tipo -eq 'HARDWARE' -and $_.Gravidade -in @('CRITICO', 'ATENCAO') }).Count -gt 0
    $interno = ''
    if ($suspeita) {
        $interno += New-RxAviso -Titulo 'Este relatório recomenda testar a memória' `
            -Texto 'O teste exige reiniciar a máquina — a memória em uso pelo Windows não pode ser testada. Combine com o cliente: a máquina fica fora do ar de 20 a 60 minutos.'
    } else {
        $interno += New-RxAviso -Tom 'ok' -Titulo 'Não há motivo para pedir o teste' `
            -Texto 'Testar aqui seria deixar a máquina do cliente fora do ar por 40 minutos sem ganho.'
    }

    $interno += New-RxSubtitulo 'A ferramenta de teste é separada, de propósito'
    $interno += @"
  <p class="ajuda">O teste é a única parte que mexe na máquina do cliente, então ele não roda junto com a análise: ninguém dispara por engano. No mesmo pendrive existe <code>Teste-Memoria.bat</code> — clique duplo abre um menu em modo somente leitura, e nada muda sem você digitar uma confirmação.</p>
  <ul class="conferir">
    <li><span class="caixa"></span><span class="texto"><b>Gerar o termo de autorização</b> — imprime o papel para o cliente assinar, já citando os códigos de tela azul desta máquina</span></li>
    <li><span class="caixa"></span><span class="texto"><b>Abrir a janela do Windows</b> — o cliente decide se reinicia agora ou no próximo boot. É o caminho mais seguro: não mexe na inicialização</span></li>
    <li><span class="caixa"></span><span class="texto"><b>Agendar para o próximo boot</b> — testa quando a máquina ligar de novo, sem reiniciar agora</span></li>
    <li><span class="caixa"></span><span class="texto"><b>Ler o resultado</b> — depois que a máquina voltar, grava o anexo com o que o resultado significa para o orçamento</span></li>
  </ul>
"@
    $interno += New-RxAviso -Tom 'perigo' -Titulo 'Cuidado com BitLocker' `
        -Texto 'Agendar o teste altera a configuração de inicialização. Em máquina com BitLocker ligado, o Windows pode pedir a chave de recuperação de 48 dígitos no próximo boot — e sem a chave o cliente perde o acesso ao disco. A ferramenta BLOQUEIA o agendamento nesse caso. Os caminhos sem esse risco são a janela do Windows e o MemTest86 por pendrive, que não tocam na inicialização.'

    $interno += New-RxSubtitulo 'MemTest86 — quando o teste do Windows não basta'
    $interno += @"
  <p class="ajuda">O teste do Windows é rápido e pega defeito grosseiro. Defeito intermitente costuma aparecer só no segundo ou terceiro passe de um teste mais rigoroso. Grave o MemTest86 num pendrive, ligue a máquina por ele e deixe rodar <b>no mínimo 2 passes completos</b>. Um passe limpo não prova que a memória está boa.</p>
  <p class="ajuda">Com mais de um pente, se der erro: teste um pente por vez, sempre no mesmo slot. É assim que se separa pente ruim de slot ruim na placa — e a diferença de preço entre os dois é grande.</p>
"@

    $corpo += New-RxBloco -Titulo 'Como fazer o teste de verdade' `
        -Ajuda 'Não existe teste de memória confiável com o Windows ligado: a memória em uso pelo sistema não pode ser testada. Qualquer programa que prometa testar RAM em 10 segundos dentro do Windows está mentindo.' `
        -Conteudo $interno

    # ---------------- montagem ----------------
    $identidade = New-RxIdentidade -Ordem @('Cliente', 'Técnico', 'Máquina', 'Memória instalada', 'Pentes', 'Slots', 'Máximo da placa', 'Data da análise') -Campos @{
        'Cliente'           = $(if ($Cliente) { $Cliente } else { '—' })
        'Técnico'           = $(if ($Tecnico) { $Tecnico } else { '—' })
        'Máquina'           = $c.Sistema.Nome
        'Memória instalada' = (Format-RxGB $c.Memoria.InstaladaGB)
        'Pentes'            = $(if ($p.Quantidade) { "$($p.Quantidade) pente(s)" } else { '—' })
        'Slots'             = "$($p.Quantidade) de $($p.SlotsTotais) ocupado(s)"
        'Máximo da placa'   = (Format-RxGB $p.MaximoGB)
        'Data da análise'   = $c.Quando
    }

    return New-RxPaginaHtml -Titulo 'Diagnóstico de memória (RAM)' `
        -Subtitulo "$($c.Sistema.Nome) · $($c.Quando)" `
        -Identidade $identidade `
        -Navegacao (New-RxNavegacao -Atual '02-memoria.html') `
        -Conteudo $corpo `
        -Rodape '<p><b>Análise somente de leitura.</b> Nenhum teste foi executado e nada foi agendado nesta máquina. O teste de memória é uma ferramenta separada, e só roda com autorização do cliente.</p>'
}

# ==========================================================================
function New-RxHtmlPlacaMae {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] $Coleta,
        [Parameter(Mandatory)] $Placa,
        [array] $Upgrades = @(),
        $Windows11,
        [string] $Cliente = '', [string] $Tecnico = ''
    )

    $c = $Coleta
    $p = $Placa
    $corpo = ''

    # ---------------- veredito ----------------
    $p1 = @($Upgrades | Where-Object { $_.Prioridade -eq 1 -and $_.Viavel })
    if ($p1.Count -gt 0) {
        $lista = (@($p1 | ForEach-Object { $_.Area }) | Sort-Object -Unique) -join ', '
        $corpo += New-RxVeredito -Rotulo 'Vale a pena melhorar esta máquina?' -Tom 'atencao' `
            -Titulo 'Sim — e há ganho grande por pouco dinheiro' `
            -Texto "Esta placa aceita upgrade, e existe pelo menos um que muda o dia a dia do cliente de verdade: $lista. Comece por eles. Fazer na ordem errada é a forma mais comum de o cliente dizer que o upgrade não mudou nada."
    } elseif (@($Upgrades | Where-Object { $_.Viavel }).Count -gt 0) {
        $corpo += New-RxVeredito -Rotulo 'Vale a pena melhorar esta máquina?' -Tom 'bom' `
            -Titulo 'Dá para melhorar, mas não é urgente' `
            -Texto 'Não encontrei gargalo que esteja atrapalhando hoje. Existem caminhos de upgrade, listados abaixo por prioridade — guarde para quando o uso do cliente aumentar. Vender upgrade que não resolve nada hoje é o jeito mais rápido de perder a confiança dele.'
    } else {
        $corpo += New-RxVeredito -Rotulo 'Vale a pena melhorar esta máquina?' -Tom 'neutro' `
            -Titulo 'Não encontrei upgrade que valha a pena' `
            -Texto 'A máquina está equilibrada para o que a placa oferece, ou é um equipamento em que pouca coisa se troca (notebook, por exemplo). Nesse caso, melhorar significa trocar de máquina — e isso é outra conversa.'
    }

    # ---------------- identificação da placa ----------------
    $interno = New-RxNumeros -Itens @(
        @{ Valor = $p.Processador.Socket; Nome = 'socket do processador'; Tom = '' },
        @{ Valor = $p.Memoria.Tipo; Nome = 'tipo de memória que ela aceita'; Tom = '' },
        @{ Valor = "$($p.Memoria.MaximoGB) GB"; Nome = 'memória máxima'; Tom = '' },
        @{ Valor = @($p.SlotsLivres).Count; Nome = 'slot(s) de expansão livre(s)'; Tom = $(if (@($p.SlotsLivres).Count -gt 0) { 'bom' } else { '' }) }
    )

    $interno += New-RxSubtitulo 'A placa'
    $interno += New-RxTabela -Colunas @('Item', 'Valor') -Classes @('', '') -Linhas @(
        ,@('Fabricante',       $p.Identificacao.Fabricante)
        ,@('Modelo',           $p.Identificacao.Modelo)
        ,@('Revisão',          $p.Identificacao.Revisao)
        ,@('Número de série',  $p.Identificacao.NumeroSerie)
        ,@('Tipo de gabinete', $p.Identificacao.TipoDeCaixa)
        ,@('BIOS',             "$($p.Firmware.Fabricante) versão $($p.Firmware.Versao)")
        ,@('Data da BIOS',     $(if ($p.Firmware.Data) { "$($p.Firmware.Data.ToString('dd/MM/yyyy')) — $(Format-RxNumero $p.Firmware.IdadeAnos) ano(s)" } else { '—' }))
        ,@('Inicialização',    $p.Firmware.ModoBoot)
        ,@('Secure Boot',      $p.Firmware.SecureBoot)
    )

    $interno += New-RxAviso -Titulo 'Anote o modelo exato antes de comprar peça' `
        -Texto "O modelo desta placa é $($p.Identificacao.Modelo). Procure por ele no site do fabricante antes de fechar qualquer peça: lá estão a lista de processadores suportados por versão de BIOS, o número exato de portas SATA, o comprimento de M.2 aceito e a memória homologada. O Windows não informa nada disso, e peça comprada pelo palpite volta como prejuízo."

    $corpo += New-RxBloco -Titulo 'A placa-mãe desta máquina' `
        -Ajuda 'O que a placa é, e o que ela aceita. Isso define a fronteira de tudo que dá para melhorar sem trocar de máquina.' `
        -Conteudo $interno

    # ---------------- upgrades ----------------
    $interno = ''
    $viaveis = @($Upgrades | Where-Object { $_.Viavel })
    if ($viaveis.Count -eq 0) {
        $interno = New-RxAviso -Tom 'ok' -Titulo 'Nenhum upgrade recomendado' -Texto 'Não há gargalo claro nem caminho de melhoria com bom retorno.'
    } else {
        foreach ($u in $viaveis) {
            $tomP = "p$($u.Prioridade)"
            $rotuloP = switch ($u.Prioridade) {
                1 { 'PRIORIDADE 1 — faça primeiro' }
                2 { 'PRIORIDADE 2' }
                default { 'PRIORIDADE 3 — só se o uso pedir' }
            }
            $classe = switch ($u.Prioridade) { 1 { 'critico' } 2 { 'atencao' } default { 'info' } }

            $interno += @"
  <div class="achado $classe">
    <div class="cabeca">
      <h4>$(Protect-RxHtml $u.Titulo)</h4>
      $(New-RxEtiqueta -Texto $u.Area -Tipo 'azul')$(New-RxEtiqueta -Texto $rotuloP -Tipo $tomP)
    </div>
    <div class="evidencia"><b>Hoje:</b> $(Protect-RxHtml $u.Hoje)
<b>Para:</b> $(Protect-RxHtml $u.Para)
<b>Peça:</b> $(Protect-RxHtml $u.Peca)</div>
    <p class="cliente">$(Protect-RxHtml (($u.Ganho -replace '\s+', ' ').Trim()))</p>
"@
            if ($u.Cuidado -and $u.Cuidado -ne '-') {
                $interno += New-RxAviso -Titulo 'Cuidado' -Texto $u.Cuidado
            }
            $interno += "  </div>`n"
        }
    }

    $naoViaveis = @($Upgrades | Where-Object { -not $_.Viavel })
    if ($naoViaveis.Count -gt 0) {
        $interno += New-RxSubtitulo 'O que NÃO dá para trocar nesta máquina'
        foreach ($u in $naoViaveis) {
            $interno += New-RxAviso -Titulo $u.Titulo -Texto $u.Ganho
        }
    }

    $corpo += New-RxBloco -Titulo 'O que dá para melhorar — em ordem de prioridade' `
        -Ajuda 'A ordem importa mais que a lista. Gastar em placa de vídeo numa máquina com pouca memória e disco mecânico é jogar dinheiro fora, e o cliente vai dizer que não mudou nada. Faça a prioridade 1 primeiro, sempre.' `
        -Conteudo $interno

    # ---------------- memória: capacidade ----------------
    $m = $p.Memoria
    $interno = New-RxTabela -Colunas @('Item', 'Situação') -Classes @('', '') -Linhas @(
        ,@('Tipo aceito',        $m.Tipo)
        ,@('Instalado hoje',     (Format-RxGB $m.InstaladoGB))
        ,@('Slots',              "$($m.SlotsUsados) de $($m.SlotsTotais) ocupado(s) — $($m.SlotsLivres) livre(s)")
        ,@('Máximo da placa',    (Format-RxGB $m.MaximoGB))
        ,@('Velocidade atual',   "$($m.VelocidadeMHz) MHz")
        ,@('Dual channel',       $(if ($m.DualChannel) { (New-RxEtiqueta -Texto 'SIM — dois canais em uso' -Tipo 'bom') } else { (New-RxEtiqueta -Texto 'NÃO — rodando em canal único' -Tipo 'atencao') }))
        ,@('Dá para crescer?',   $(if ($m.PodeCrescer) { (New-RxEtiqueta -Texto "SIM — até $($m.MaximoGB) GB" -Tipo 'bom') } else { (New-RxEtiqueta -Texto 'não — já está no máximo' -Tipo 'info') }))
    )

    if ($m.SlotsLivres -eq 0 -and $m.PodeCrescer) {
        $interno += New-RxAviso -Titulo 'Slots cheios: para aumentar, tem que SUBSTITUIR' `
            -Texto "Os $($m.SlotsTotais) slots estão ocupados. Não dá para somar memória: para passar de $($m.InstaladoGB) GB é preciso trocar os pentes por maiores. Isso muda o orçamento, porque os pentes atuais saem da máquina — combine com o cliente se ele fica com eles."
    } elseif ($m.SlotsLivres -gt 0 -and $m.PodeCrescer) {
        $interno += New-RxAviso -Tom 'ok' -Titulo "Há $($m.SlotsLivres) slot(s) livre(s): dá para ACRESCENTAR" `
            -Texto "É o upgrade de memória mais barato que existe, porque aproveita o que já está instalado. Para rodar em dual channel, o pente novo deve ser igual ao atual em tamanho e velocidade. Compre $($m.Tipo) — outro tipo nem encaixa no slot."
    }

    $corpo += New-RxBloco -Titulo 'Memória: o que cabe nesta placa' `
        -Ajuda 'Serve para comprar o pente certo. Tipo errado não encaixa, e passar do máximo da placa é dinheiro que não vira desempenho.' `
        -Conteudo $interno

    # ---------------- slots de expansão ----------------
    $interno = ''
    if (@($p.Slots).Count -eq 0) {
        $interno = New-RxAviso -Titulo 'A placa não informou os slots de expansão' `
            -Texto 'Comum em notebook e em algumas placas de fábrica. Confira visualmente, com a máquina aberta e desligada.'
    } else {
        $linhas = foreach ($s in @($p.Slots)) {
            $et = if ($s.Uso -eq 'LIVRE') { New-RxEtiqueta -Texto 'LIVRE' -Tipo 'bom' } else { New-RxEtiqueta -Texto 'ocupado' -Tipo 'info' }
            ,@($s.Nome, $et)
        }
        $interno += New-RxTabela -Colunas @('Slot', 'Situação') -Classes @('mono', '') -Linhas $linhas
        $interno += "  <p class=`"ajuda`" style=`"margin-top:12px`">Slot livre significa que cabe placa nova sem tirar nada. O <code>x16</code> é o da placa de vídeo; os <code>x1</code> servem para placa de rede, USB, som e adaptadores.</p>`n"
    }
    $corpo += New-RxBloco -Titulo 'Slots de expansão' -Conteudo $interno

    # ---------------- armazenamento ----------------
    $arm = $p.Armazenamento
    $interno = New-RxTabela -Colunas @('Recurso', 'Situação') -Classes @('', '') -Linhas @(
        ,@('Conexão NVMe / M.2', $(if ($arm.TemNvme) { "sim — $($arm.NvmeEmUso) disco(s) NVMe instalado(s)" } else { 'não detectada' }))
        ,@('Conexão SATA',       $(if ($arm.TemSata) { "sim — $($arm.SataEmUso) disco(s) SATA instalado(s)" } else { 'não detectada' }))
    )

    if (@($arm.Discos).Count -gt 0) {
        $interno += New-RxSubtitulo 'Discos instalados'
        $linhas = foreach ($d in @($arm.Discos)) {
            $etm = if ($d.Midia -eq 'HDD') { New-RxEtiqueta -Texto 'HDD (mecânico)' -Tipo 'atencao' } else { New-RxEtiqueta -Texto $d.Midia -Tipo 'bom' }
            ,@($d.Nome, (Format-RxGB $d.GB), $d.Barramento, $etm)
        }
        $interno += New-RxTabela -Colunas @('Disco', 'Tamanho', 'Conexão', 'Tipo') -Classes @('', 'num', 'mono', '') -Linhas $linhas
    }

    $interno += New-RxAviso -Titulo 'O Windows não sabe quantas portas sobraram' `
        -Texto 'Esta é uma limitação real: o sistema informa as controladoras e os discos ligados, mas não quantas portas SATA a placa tem no total, nem se há um segundo slot M.2. Para isso, só a especificação da placa no site do fabricante — ou abrir a máquina e olhar.'

    $corpo += New-RxBloco -Titulo 'Armazenamento: o que a placa oferece' `
        -Ajuda 'Decide se dá para acrescentar disco ou se é preciso substituir.' `
        -Conteudo $interno

    # ---------------- vídeo, rede, USB ----------------
    $interno = New-RxSubtitulo 'Vídeo'
    $linhas = foreach ($v in @($p.Video)) {
        $tipo = if ($v.Integrado) { New-RxEtiqueta -Texto 'integrado ao processador' -Tipo 'info' } else { New-RxEtiqueta -Texto 'placa dedicada' -Tipo 'azul' }
        $idade = if ($v.FamiliaAntiga) { New-RxEtiqueta -Texto 'geração antiga' -Tipo 'atencao' } else { New-RxEtiqueta -Texto 'atual' -Tipo 'bom' }
        ,@($v.Nome, ((Format-RxInteiro $v.VramMB) + ' MB'), $v.Resolucao, $tipo, $idade)
    }
    $interno += New-RxTabela -Colunas @('Placa de vídeo', 'Memória', 'Resolução atual', 'Tipo', 'Geração') `
        -Classes @('', 'num', 'mono', '', '') -Linhas $linhas

    if ($p.Processador.SemVideoIntegrado) {
        $interno += New-RxAviso -Tom 'perigo' -Titulo 'Este processador NÃO tem vídeo integrado' `
            -Texto "O sufixo F em $($p.Processador.Nome) significa exatamente isso. Consequência prática: a máquina DEPENDE de uma placa de vídeo para dar imagem. Se a placa de vídeo queimar, a máquina não liga a tela — não há vídeo da placa-mãe para socorrer. Importante saber na hora de diagnosticar 'não dá imagem'."
    }

    $interno += New-RxSubtitulo 'Rede'
    if (@($p.Rede).Count -eq 0) {
        $interno += "  <p class=`"ajuda`">Nenhum adaptador de rede físico encontrado.</p>`n"
    } else {
        $linhas = foreach ($r in @($p.Rede)) {
            $tipo = if ($r.SemFio) { 'Wi-Fi' } else { 'cabo' }
            ,@($r.Descricao, $tipo, $r.Velocidade, $r.Estado)
        }
        $interno += New-RxTabela -Colunas @('Adaptador', 'Tipo', 'Velocidade', 'Estado') -Classes @('', '', 'num', '') -Linhas $linhas
    }

    $interno += New-RxSubtitulo 'USB'
    $interno += "  <p class=`"ajuda`">Geração mais alta encontrada: <b>$(Protect-RxHtml $p.UsbGeracao)</b>. Isso define a velocidade de cópia para pendrive e HD externo — e portanto quanto tempo leva o backup do cliente.</p>`n"
    $linhas = foreach ($u in @($p.Usb)) { ,@($u.Nome) }
    if ($linhas) { $interno += New-RxTabela -Colunas @('Controladora USB') -Classes @('') -Linhas $linhas }

    $corpo += New-RxBloco -Titulo 'Vídeo, rede e USB' -Conteudo $interno

    # ---------------- Windows 11 ----------------
    if ($Windows11) {
        $tom = if ($Windows11.Reprovados -gt 0) { 'atencao' } elseif ($Windows11.Indefinidos -gt 0) { '' } else { 'ok' }
        $interno = New-RxAviso -Tom $tom -Titulo $Windows11.Veredito `
            -Texto 'O Windows 10 saiu do suporte em outubro de 2025 — não recebe mais correção de segurança. Por isso esta conta deixou de ser opcional: ou a máquina vai para o 11, ou o cliente precisa saber que está rodando um sistema sem correção.'

        $linhas = foreach ($i in @($Windows11.Itens)) {
            $et = if ($i.Atende -eq $true) { New-RxEtiqueta -Texto 'ATENDE' -Tipo 'bom' }
                  elseif ($i.Atende -eq $false) { New-RxEtiqueta -Texto 'NÃO ATENDE' -Tipo 'critico' }
                  else { New-RxEtiqueta -Texto 'não confirmado' -Tipo 'info' }
            ,@($i.Requisito, $et, $i.Detalhe)
        }
        $interno += New-RxTabela -Colunas @('Requisito', 'Situação', 'O que foi lido') -Classes @('', '', '') -Linhas $linhas

        $interno += New-RxSubtitulo 'Observações sobre cada requisito'
        $itens = ''
        foreach ($i in @($Windows11.Itens)) {
            if (-not $i.Comentario) { continue }
            $itens += "    <li><span class=`"caixa`"></span><span class=`"texto`"><b>$(Protect-RxHtml $i.Requisito):</b> $(Protect-RxHtml $i.Comentario)</span></li>`n"
        }
        $interno += "  <ul class=`"conferir`">`n$itens  </ul>`n"

        $corpo += New-RxBloco -Titulo 'Esta máquina aceita Windows 11?' `
            -Ajuda 'Decide qual sistema instalar na formatação. Atenção: requisito que falta muitas vezes é só coisa de ligar na BIOS, não de trocar peça.' `
            -Conteudo $interno
    }

    # ---------------- montagem ----------------
    $identidade = New-RxIdentidade -Ordem @('Cliente', 'Técnico', 'Placa-mãe', 'Processador', 'Socket', 'Memória', 'Gabinete', 'Data da análise') -Campos @{
        'Cliente'         = $(if ($Cliente) { $Cliente } else { '—' })
        'Técnico'         = $(if ($Tecnico) { $Tecnico } else { '—' })
        'Placa-mãe'       = "$($p.Identificacao.Fabricante) $($p.Identificacao.Modelo)"
        'Processador'     = $p.Processador.Nome
        'Socket'          = $p.Processador.Socket
        'Memória'         = "$(Format-RxGB $p.Memoria.InstaladoGB) $($p.Memoria.Tipo)"
        'Gabinete'        = $p.Identificacao.TipoDeCaixa
        'Data da análise' = $c.Quando
    }

    return New-RxPaginaHtml -Titulo 'Placa-mãe e caminhos de upgrade' `
        -Subtitulo "$($p.Identificacao.Fabricante) $($p.Identificacao.Modelo) · $($c.Quando)" `
        -Identidade $identidade `
        -Navegacao (New-RxNavegacao -Atual '03-placa-mae.html') `
        -Conteudo $corpo `
        -Rodape '<p><b>Análise somente de leitura.</b> Nada foi alterado: a BIOS não foi tocada, nenhuma configuração foi mudada.</p><p>As informações de compatibilidade de processador e de socket são <b>referência geral</b>, não promessa — o suporte real depende do chipset e da versão da BIOS. Confirme sempre no site do fabricante, pelo modelo exato da placa, antes de comprar peça.</p>'
}

# ==========================================================================
function New-RxHtmlIndice {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] $Coleta,
        [Parameter(Mandatory)] [array] $Achados,
        [Parameter(Mandatory)] $Veredito,
        $Backup, $Memoria, $Placa, [array] $Upgrades = @(),
        [string] $Cliente = '', [string] $Tecnico = ''
    )

    $c = $Coleta
    $corpo = ''

    $hw = @($Achados | Where-Object { $_.Tipo -eq 'HARDWARE' -and $_.Gravidade -ne 'INFO' })
    $sw = @($Achados | Where-Object { $_.Tipo -eq 'SOFTWARE' -and $_.Gravidade -ne 'INFO' })
    $lm = @($Achados | Where-Object { $_.Tipo -eq 'LIMITE'   -and $_.Gravidade -ne 'INFO' })

    $corpo += New-RxVeredito -Rotulo 'Conclusão geral' -Titulo $Veredito.Titulo `
                             -Texto $Veredito.Texto -Tom (Get-RxTomVeredito $Veredito.Titulo)

    # ---------------- números gerais ----------------
    $numeros = @(
        @{ Valor = $hw.Count; Nome = 'peça com defeito ou suspeita'; Tom = $(if ($hw.Count -gt 0) { 'ruim' } else { 'bom' }) },
        @{ Valor = $sw.Count; Nome = 'problema que formatar resolve'; Tom = $(if ($sw.Count -gt 0) { 'atencao' } else { 'bom' }) },
        @{ Valor = $lm.Count; Nome = 'limite de hardware'; Tom = $(if ($lm.Count -gt 0) { 'atencao' } else { '' }) }
    )
    if ($Backup) { $numeros += @{ Valor = (Format-RxGB $Backup.TotalGB); Nome = 'dados a salvar antes de formatar'; Tom = '' } }
    if ($Memoria) {
        $pm = @($Memoria.Bugchecks | Where-Object { $_.Aponta -eq 'MEMORIA' }).Count
        $numeros += @{ Valor = $pm; Nome = 'telas azuis apontando memória'; Tom = $(if ($pm -gt 0) { 'ruim' } else { 'bom' }) }
    }
    if ($Upgrades) {
        $p1 = @($Upgrades | Where-Object { $_.Prioridade -eq 1 -and $_.Viavel }).Count
        $numeros += @{ Valor = $p1; Nome = 'upgrades de prioridade 1'; Tom = $(if ($p1 -gt 0) { 'atencao' } else { '' }) }
    }

    $corpo += New-RxBloco -Titulo 'Resumo de tudo' `
        -Ajuda 'O retrato da máquina em números. O detalhe de cada um está nas páginas abaixo.' `
        -Conteudo (New-RxNumeros -Itens $numeros)

    # ---------------- cartões das páginas ----------------
    $marcasDiag = ''
    if ($hw.Count -gt 0) { $marcasDiag += New-RxEtiqueta -Texto "$($hw.Count) de hardware" -Tipo 'critico' }
    if ($sw.Count -gt 0) { $marcasDiag += New-RxEtiqueta -Texto "$($sw.Count) de software" -Tipo 'azul' }
    if ($lm.Count -gt 0) { $marcasDiag += New-RxEtiqueta -Texto "$($lm.Count) de limite" -Tipo 'atencao' }
    if (-not $marcasDiag) { $marcasDiag = New-RxEtiqueta -Texto 'nada encontrado' -Tipo 'bom' }

    $marcasMem = ''
    if ($Memoria) {
        if ($Memoria.TesteWindows.AchouErro) { $marcasMem = New-RxEtiqueta -Texto 'DEFEITO CONFIRMADO' -Tipo 'critico' }
        else {
            $pm = @($Memoria.Bugchecks | Where-Object { $_.Aponta -eq 'MEMORIA' }).Count
            if ($pm -gt 0) { $marcasMem = New-RxEtiqueta -Texto "$pm tela(s) azul de memória" -Tipo 'critico' }
            else { $marcasMem = New-RxEtiqueta -Texto 'sem sinal de problema' -Tipo 'bom' }
        }
        if (-not $Memoria.TesteWindows.JaRodou) { $marcasMem += New-RxEtiqueta -Texto 'nunca testada' -Tipo 'atencao' }
    } else {
        $marcasMem = New-RxEtiqueta -Texto 'não analisada' -Tipo 'info'
    }

    $marcasPlaca = ''
    if ($Placa) {
        $marcasPlaca = New-RxEtiqueta -Texto $Placa.Processador.Socket -Tipo 'info'
        $marcasPlaca += New-RxEtiqueta -Texto $Placa.Memoria.Tipo -Tipo 'info'
        $livres = @($Placa.SlotsLivres).Count
        if ($livres -gt 0) { $marcasPlaca += New-RxEtiqueta -Texto "$livres slot livre" -Tipo 'bom' }
        $p1 = @($Upgrades | Where-Object { $_.Prioridade -eq 1 -and $_.Viavel }).Count
        if ($p1 -gt 0) { $marcasPlaca += New-RxEtiqueta -Texto "$p1 upgrade prioritário" -Tipo 'atencao' }
    } else {
        $marcasPlaca = New-RxEtiqueta -Texto 'não analisada' -Tipo 'info'
    }

    $corpo += New-RxBloco -Titulo 'Os três relatórios' `
        -Ajuda 'Cada página tem uma plateia. O cliente que só quer o preço lê a primeira. Quem vai decidir upgrade lê a terceira. A segunda é para a bancada.' `
        -Conteudo @"
  <div class="cartoes">
    <a class="cartao" href="01-diagnostico.html">
      <div class="n">Relatório 1</div>
      <h3>Diagnóstico do PC</h3>
      <p>O estado da máquina, o que formatar resolve e o que não resolve, o backup a fazer e o orçamento em itens.</p>
      <div class="marcas">$marcasDiag</div>
    </a>
    <a class="cartao" href="02-memoria.html">
      <div class="n">Relatório 2</div>
      <h3>Memória (RAM)</h3>
      <p>Código de cada tela azul, pentes instalados, teste anterior e uso real. Separa memória ruim de driver ruim.</p>
      <div class="marcas">$marcasMem</div>
    </a>
    <a class="cartao" href="03-placa-mae.html">
      <div class="n">Relatório 3</div>
      <h3>Placa-mãe e upgrades</h3>
      <p>O que a placa aceita, o que dá para melhorar, em que ordem, com que peça — e se ela aceita Windows 11.</p>
      <div class="marcas">$marcasPlaca</div>
    </a>
  </div>
"@

    # ---------------- como usar ----------------
    $corpo += New-RxBloco -Titulo 'Como usar isto na frente do cliente' -Conteudo @"
  <ul class="conferir">
    <li><span class="caixa"></span><span class="texto"><b>Comece pela conclusão desta página.</b> Uma frase. Se tem peça com defeito, diga isso antes de qualquer preço.</span></li>
    <li><span class="caixa"></span><span class="texto"><b>Mostre a evidência, não a opinião.</b> Cada item dos relatórios traz o número que o Windows registrou. "Seu disco tem 37 setores realocados" fecha serviço; "acho que está ruim" não.</span></li>
    <li><span class="caixa"></span><span class="texto"><b>Separe peça de mão de obra.</b> O cliente aceita melhor quando entende que uma parte é material e a outra é trabalho.</span></li>
    <li><span class="caixa"></span><span class="texto"><b>Confira o backup com ele, item por item.</b> O que não estiver na lista e for apagado não volta — e a assinatura dele na lista protege os dois.</span></li>
    <li><span class="caixa"></span><span class="texto"><b>Ofereça o upgrade na hora certa.</b> Se o relatório 3 aponta prioridade 1, é agora: a máquina já está aberta e o cliente já está decidindo gastar.</span></li>
    <li><span class="caixa"></span><span class="texto"><b>Para imprimir:</b> abra a página e use Ctrl+P. O desenho já está preparado para papel — use "Salvar como PDF" para mandar por WhatsApp.</span></li>
  </ul>
"@

    $identidade = New-RxIdentidade -Ordem @('Cliente', 'Técnico', 'Equipamento', 'Placa-mãe', 'Processador', 'Memória', 'Disco', 'Sistema', 'Data da análise') -Campos @{
        'Cliente'         = $(if ($Cliente) { $Cliente } else { '—' })
        'Técnico'         = $(if ($Tecnico) { $Tecnico } else { '—' })
        'Equipamento'     = "$($c.Sistema.Fabricante) $($c.Sistema.Modelo)"
        'Placa-mãe'       = $(if ($Placa) { "$($Placa.Identificacao.Fabricante) $($Placa.Identificacao.Modelo)" } else { '—' })
        'Processador'     = $c.Processador.Nome
        'Memória'         = (Format-RxGB $c.Memoria.InstaladaGB)
        'Disco'           = $(if ($c.DiscoDoSistema) { "$(Format-RxGB $c.DiscoDoSistema.TamanhoGB) ($($c.DiscoDoSistema.Midia))" } else { '—' })
        'Sistema'         = $c.Sistema.Windows
        'Data da análise' = $c.Quando
    }

    return New-RxPaginaHtml -Titulo "Raio-X de $($c.Sistema.Nome)" `
        -Subtitulo "Análise completa antes de formatar · $($c.Quando)" `
        -Identidade $identidade `
        -Navegacao (New-RxNavegacao -Atual 'index.html') `
        -Conteudo $corpo `
        -Rodape @"
<p><b>Análise somente de leitura.</b> Nada foi alterado nesta máquina: nenhum programa instalado ou removido, nenhuma configuração mudada, nenhum arquivo apagado, nenhum teste disparado.</p>
<p>Coletado por $(Protect-RxHtml $c.Coletor) em $(Protect-RxHtml $c.Quando).</p>
"@
}

Export-ModuleMember -Function New-RxHtmlIndice, New-RxHtmlDiagnostico, New-RxHtmlMemoria,
                              New-RxHtmlPlacaMae, Get-RxTomVeredito, Get-RxTomGravidade
