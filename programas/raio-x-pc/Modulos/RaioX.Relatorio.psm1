#Requires -Version 5.1
<#
    RaioX.Relatorio.psm1 - monta o laudo em texto.

    Duas plateias no mesmo arquivo, de proposito:
      - as secoes 1 a 5 sao para o CLIENTE: linguagem simples, sem jargao,
        com o numero que prova o que voce esta dizendo;
      - o ANEXO TECNICO e para voce, na bancada.

    O orcamento sai so com os itens, sem valor. O preco e seu, e muda com
    o cliente, com a cidade e com o dia. O papel chega com as linhas
    prontas para voce preencher na frente dele.
#>

$script:Largura = 78

function Add-RxTitulo {
    param([System.Collections.ArrayList] $Linhas, [string] $Texto)
    [void] $Linhas.Add('')
    [void] $Linhas.Add(('=' * $script:Largura))
    [void] $Linhas.Add("  $Texto")
    [void] $Linhas.Add(('=' * $script:Largura))
}

function Add-RxSub {
    param([System.Collections.ArrayList] $Linhas, [string] $Texto)
    [void] $Linhas.Add('')
    [void] $Linhas.Add("  $Texto")
    [void] $Linhas.Add('  ' + ('-' * ($script:Largura - 4)))
}

# Quebra texto corrido em linhas, para o laudo nao sair com paragrafo
# de 400 caracteres numa unica linha dentro do Notepad.
#
# Linha vazia separa paragrafo; quebra de linha solta e tratada como espaco.
# Sem isso, um texto que ja vem com quebras manuais sai picado - frase de
# tres palavras por linha, com buraco no meio.
function Format-RxParagrafo {
    param([string] $Texto, [int] $Recuo = 4, [int] $Largura = 78)

    if (-not $Texto) { return @() }

    $saida = @()
    $paragrafos = $Texto -split "(?:`r?`n)\s*(?:`r?`n)"
    $primeiro = $true

    foreach ($paragrafo in $paragrafos) {
        if (-not $primeiro) { $saida += '' }
        $primeiro = $false

        $linha = ''
        foreach ($palavra in ($paragrafo -split '\s+')) {
            if (-not $palavra) { continue }
            if ($linha -and ($Recuo + $linha.Length + 1 + $palavra.Length) -gt $Largura) {
                $saida += (' ' * $Recuo) + $linha
                $linha = $palavra
            } elseif ($linha) {
                $linha = "$linha $palavra"
            } else {
                $linha = $palavra
            }
        }
        if ($linha) { $saida += (' ' * $Recuo) + $linha }
    }
    return $saida
}

# Linha de orcamento: o item quebra por palavra, e o campo de valor fica na
# primeira linha. Cortar no caractere 58 partia palavra no meio ("navega /
# dor") e o papel ficava com cara de erro.
function Format-RxItemOrcamento {
    param([string] $Item, [int] $LarguraItem = 56)

    $linhas = @()
    $atual = ''
    foreach ($palavra in ($Item -split '\s+')) {
        if (-not $palavra) { continue }
        if ($atual -and ($atual.Length + 1 + $palavra.Length) -gt $LarguraItem) {
            $linhas += $atual
            $atual = $palavra
        } elseif ($atual) {
            $atual = "$atual $palavra"
        } else {
            $atual = $palavra
        }
    }
    if ($atual) { $linhas += $atual }

    $saida = @()
    for ($i = 0; $i -lt $linhas.Count; $i++) {
        if ($i -eq 0) {
            $saida += ("    {0,-$LarguraItem}  R$ __________" -f $linhas[0])
        } else {
            $saida += ('      ' + $linhas[$i])
        }
    }
    return $saida
}

function New-RxLaudo {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] $Coleta,
        [Parameter(Mandatory)] [array] $Achados,
        [Parameter(Mandatory)] $Veredito,
        $Orcamento,
        $Backup,
        $Memoria,
        [string] $Cliente = '',
        [string] $Tecnico = ''
    )

    $L = New-Object System.Collections.ArrayList
    $c = $Coleta

    # ------------------------------------------------------------------
    [void] $L.Add(('=' * $script:Largura))
    [void] $L.Add('  RAIO-X DA MAQUINA - ANALISE ANTES DE FORMATAR')
    [void] $L.Add(('=' * $script:Largura))
    [void] $L.Add('')
    [void] $L.Add(("  Cliente      : {0}" -f $(if ($Cliente) { $Cliente } else { '__________________________________' })))
    [void] $L.Add(("  Tecnico      : {0}" -f $(if ($Tecnico) { $Tecnico } else { '__________________________________' })))
    [void] $L.Add(("  Data         : {0}" -f $c.Quando))
    [void] $L.Add('')
    [void] $L.Add(("  Equipamento  : {0} {1}" -f $c.Sistema.Fabricante, $c.Sistema.Modelo))
    [void] $L.Add(("  Numero serie : {0}" -f $c.Sistema.NumeroSerie))
    [void] $L.Add(("  Nome na rede : {0}" -f $c.Sistema.Nome))
    [void] $L.Add(("  Sistema      : {0}" -f $c.Sistema.Windows))
    [void] $L.Add(("  Processador  : {0}" -f $c.Processador.Nome))
    [void] $L.Add(("  Memoria      : {0} GB" -f $c.Memoria.InstaladaGB))
    if ($c.DiscoDoSistema) {
        [void] $L.Add(("  Disco        : {0} - {1} GB ({2})" -f $c.DiscoDoSistema.Nome, $c.DiscoDoSistema.TamanhoGB, $c.DiscoDoSistema.Midia))
    }
    if (-not $c.Admin) {
        [void] $L.Add('')
        [void] $L.Add('  AVISO: a analise rodou SEM privilegio de administrador. Parte da')
        [void] $L.Add('         saude do disco e dos logs pode nao ter sido lida. Rode como')
        [void] $L.Add('         administrador para o laudo ficar completo.')
    }

    # ------------------------------------------------------------------
    # Achados com gravidade INFO ficam FORA das contas e das secoes
    # principais. Eles existem para constar - coisas que nao sao defeito.
    # Se entrassem na secao "o que formatar nao resolve", o laudo diria
    # "peca com defeito: 1" numa maquina sa, e isso faria voce cobrar
    # troca de peca sem motivo.
    $hw    = @($Achados | Where-Object { $_.Tipo -eq 'HARDWARE' -and $_.Gravidade -ne 'INFO' })
    $sw    = @($Achados | Where-Object { $_.Tipo -eq 'SOFTWARE' -and $_.Gravidade -ne 'INFO' })
    $lm    = @($Achados | Where-Object { $_.Tipo -eq 'LIMITE'   -and $_.Gravidade -ne 'INFO' })
    $notas = @($Achados | Where-Object { $_.Gravidade -eq 'INFO' })

    $n = 1

    # ------------------------------------------------------------------
    Add-RxTitulo $L "$n. CONCLUSAO"
    [void] $L.Add('')
    [void] $L.Add("  >>> $($Veredito.Titulo)")
    [void] $L.Add('')
    $L.AddRange([string[]] (Format-RxParagrafo $Veredito.Texto))

    [void] $L.Add('')
    [void] $L.Add('  Em numeros:')
    [void] $L.Add(("    peca com defeito ou suspeita (formatar NAO resolve) : {0}" -f $hw.Count))
    [void] $L.Add(("    problema de software (formatar RESOLVE)             : {0}" -f $sw.Count))
    [void] $L.Add(("    limite de hardware (so melhora com upgrade)         : {0}" -f $lm.Count))
    if ($notas.Count -gt 0) {
        [void] $L.Add(("    anotacoes que NAO sao defeito                       : {0}" -f $notas.Count))
    }

    # ------------------------------------------------------------------
    $n++
    Add-RxTitulo $L "$n. O QUE FORMATAR NAO RESOLVE"
    if ($hw.Count -eq 0) {
        [void] $L.Add('')
        [void] $L.Add('  Nada. Nao encontrei defeito de hardware. Boa noticia: o servico')
        [void] $L.Add('  e de mao de obra, sem peca.')
    } else {
        [void] $L.Add('')
        [void] $L.Add('  Os itens abaixo sao fisicos. Instalar o Windows de novo nao muda')
        [void] $L.Add('  nenhum deles.')
        foreach ($a in ($hw | Sort-Object { @{ 'CRITICO'=0; 'ATENCAO'=1; 'INFO'=2 }[$_.Gravidade] })) {
            Add-RxSub $L ("[{0}] {1}" -f $a.Gravidade, $a.Titulo)
            [void] $L.Add(("    Evidencia : {0}" -f $a.Evidencia))
            [void] $L.Add('')
            $L.AddRange([string[]] (Format-RxParagrafo $a.ParaOCliente))
        }
    }

    # ------------------------------------------------------------------
    $n++
    Add-RxTitulo $L "$n. O QUE FORMATAR RESOLVE"
    if ($sw.Count -eq 0) {
        [void] $L.Add('')
        [void] $L.Add('  Nao encontrei sujeira de software relevante. Se a reclamacao e de')
        [void] $L.Add('  lentidao, formatar provavelmente nao vai mudar o que o cliente sente.')
    } else {
        foreach ($a in ($sw | Sort-Object { @{ 'CRITICO'=0; 'ATENCAO'=1; 'INFO'=2 }[$_.Gravidade] })) {
            Add-RxSub $L ("[{0}] {1}" -f $a.Gravidade, $a.Titulo)
            [void] $L.Add(("    Evidencia : {0}" -f $a.Evidencia))
            [void] $L.Add('')
            $L.AddRange([string[]] (Format-RxParagrafo $a.ParaOCliente))
        }
    }

    # ------------------------------------------------------------------
    if ($lm.Count -gt 0) {
        $n++
        Add-RxTitulo $L "$n. O LIMITE DESTA MAQUINA (diga antes de cobrar)"
        [void] $L.Add('')
        [void] $L.Add('  Estas pecas funcionam, mas sao fracas para o uso de hoje. A maquina')
        [void] $L.Add('  vai ficar limpa com a formatacao - rapida, nao. Vale alinhar isso')
        [void] $L.Add('  ANTES, para o cliente nao achar depois que o servico nao funcionou.')
        foreach ($a in $lm) {
            Add-RxSub $L $a.Titulo
            [void] $L.Add(("    Evidencia : {0}" -f $a.Evidencia))
            [void] $L.Add('')
            $L.AddRange([string[]] (Format-RxParagrafo $a.ParaOCliente))
        }
    }

    # ------------------------------------------------------------------
    # A memoria ganha secao propria porque e o caso em que o mesmo sintoma
    # ("deu tela azul") pode ser peca ou software, e o que decide e uma
    # evidencia que nao da para resumir em uma linha: o codigo de cada tela
    # azul. O tecnico precisa ver a lista para defender o orcamento.
    if ($Memoria) {
        $n++
        Add-RxTitulo $L "$n. DIAGNOSTICO DE MEMORIA (RAM)"

        $p  = $Memoria.Pentes
        $tw = $Memoria.TesteWindows
        $bugs = @($Memoria.Bugchecks)

        [void] $L.Add('')
        [void] $L.Add(("  Instalada    : {0} GB em {1} pente(s)" -f $c.Memoria.InstaladaGB, $p.Quantidade))
        [void] $L.Add(("  Slots        : {0} ocupado(s) de {1}  |  livre(s): {2}" -f $p.Quantidade, $p.SlotsTotais, $p.SlotsLivres))
        if ($p.MaximoGB) {
            [void] $L.Add(("  Maximo       : a placa aceita ate {0} GB" -f $p.MaximoGB))
        }
        [void] $L.Add(("  Correcao     : {0}" -f $p.Correcao))

        Add-RxSub $L 'Pentes instalados'
        foreach ($pente in @($p.Pentes)) {
            [void] $L.Add(("    {0,-28} {1,5} GB  {2,5} MHz  {3}" -f $pente.Slot, $pente.GB, $pente.MHzNominal, $pente.Fabricante))
            if ($pente.MHzReal -and $pente.MHzNominal -and $pente.MHzReal -lt $pente.MHzNominal) {
                [void] $L.Add(("    {0,-28} rodando a {1} MHz (abaixo do nominal)" -f '', $pente.MHzReal))
            }
        }

        Add-RxSub $L 'Teste de memoria do Windows'
        if (-not $tw.JaRodou) {
            [void] $L.Add('    NUNCA FOI TESTADA nesta maquina.')
        } elseif ($tw.AchouErro) {
            [void] $L.Add('    JA FOI TESTADA E DEU ERRO - a memoria tem defeito confirmado.')
            foreach ($r in @($tw.Resultados)) {
                [void] $L.Add(("      {0}  {1}" -f $r.Quando.ToString('dd/MM/yyyy HH:mm'), $(if ($r.AchouErro) { 'ERRO ENCONTRADO' } else { 'sem erro' })))
            }
        } else {
            [void] $L.Add(("    Testada em {0} - nenhum erro encontrado." -f $tw.UltimoTeste.ToString('dd/MM/yyyy HH:mm')))
        }

        Add-RxSub $L ("Telas azuis nos ultimos {0} dias" -f $Memoria.Dias)
        if ($bugs.Count -eq 0) {
            [void] $L.Add('    Nenhuma. Bom sinal.')
        } else {
            [void] $L.Add(("    {0} tela(s) azul. O codigo diz para onde aponta cada uma:" -f $bugs.Count))
            [void] $L.Add('')
            [void] $L.Add(("    {0,-8} {1,-42} {2,-11} {3}" -f 'CODIGO', 'NOME', 'APONTA', 'QTD'))
            # Agrupado por destino, nao por quantidade: o cliente le a coluna
            # APONTA de cima para baixo e ve o bloco de "MEMORIA" junto. Se
            # ficasse ordenado por contagem, memoria e driver se intercalam e
            # a tabela deixa de contar a historia.
            $ordemAponta = @{ 'MEMORIA' = 0; 'DISCO' = 1; 'DRIVER' = 2; 'INDEFINIDO' = 3 }
            foreach ($g in ($bugs | Group-Object Codigo |
                            Sort-Object @{ e = { $ordemAponta[$_.Group[0].Aponta] } }, @{ e = 'Count'; Descending = $true })) {
                $b = $g.Group[0]
                [void] $L.Add(("    {0,-8} {1,-42} {2,-11} {3}" -f $b.Codigo, $b.Nome, $b.Aponta, $g.Count))
            }
            [void] $L.Add('')
            [void] $L.Add('    MEMORIA = suspeita de pente ruim (formatar nao resolve)')
            [void] $L.Add('    DRIVER  = software (formatar resolve)')
            [void] $L.Add('    DISCO   = o Windows nao conseguiu ler do disco')
            [void] $L.Add('')
            [void] $L.Add('    As 5 mais recentes, com data e hora:')
            foreach ($b in ($bugs | Select-Object -First 5)) {
                [void] $L.Add(("      {0}  {1,-8} {2}" -f $b.Quando.ToString('dd/MM/yyyy HH:mm'), $b.Codigo, $b.Nome))
            }
        }

        if ($Memoria.Pressao) {
            $pr = $Memoria.Pressao
            Add-RxSub $L 'Uso da memoria no momento da analise'
            [void] $L.Add(("    Disponivel            : {0} MB" -f $pr.DisponivelMB))
            [void] $L.Add(("    Comprometida          : {0}% ({1} GB de {2} GB)" -f $pr.CompromissoPct, $pr.CompromissoGB, $pr.LimiteGB))
            [void] $L.Add(("    Buscando no disco     : {0} pagina(s)/segundo" -f $pr.LeiturasDoDisco))
            foreach ($pg in @($pr.Paginacao)) {
                [void] $L.Add(("    Arquivo de paginacao  : {0} - usando {1} MB (pico {2} MB)" -f $pg.Arquivo, $pg.AtualMB, $pg.PicoMB))
            }
        }

        # As instrucoes do teste saem so quando ha motivo. Num laudo de
        # maquina sem suspeita, elas seriam ruido - e pior, poderiam fazer o
        # tecnico vender um teste de 40 minutos que nao precisava.
        $suspeita = @($Achados | Where-Object { $_.Area -eq 'Memoria' -and $_.Tipo -eq 'HARDWARE' -and $_.Gravidade -in @('CRITICO', 'ATENCAO') })
        if ($suspeita.Count -gt 0) {
            Add-RxSub $L 'ESTE LAUDO RECOMENDA TESTAR A MEMORIA'
            [void] $L.Add('')
            # As instrucoes moram no modulo de memoria. Se ele nao estiver
            # carregado, o laudo diz o essencial em vez de quebrar.
            if (Get-Command Get-RxComoTestarMemoria -ErrorAction SilentlyContinue) {
                foreach ($linha in (Get-RxComoTestarMemoria)) {
                    if ($linha) { [void] $L.Add("    $linha") } else { [void] $L.Add('') }
                }
            } else {
                [void] $L.Add('    Rode o teste do Windows: tecla Windows, digite mdsched, escolha')
                [void] $L.Add('    "Reiniciar agora e procurar problemas". Leva de 20 a 60 minutos.')
            }
        } else {
            Add-RxSub $L 'Teste completo de memoria'
            [void] $L.Add('    Nao foi encontrado motivo para pedir o teste. Testar aqui seria')
            [void] $L.Add('    deixar a maquina do cliente fora do ar por 40 minutos sem ganho.')
        }
    }

    # ------------------------------------------------------------------
    if ($notas.Count -gt 0) {
        $n++
        Add-RxTitulo $L "$n. ANOTACOES (nao sao defeito, nao entram no preco)"
        [void] $L.Add('')
        [void] $L.Add('  Coisas que apareceram na analise e que NAO justificam servico nem')
        [void] $L.Add('  troca de peca. Estao aqui para constar.')
        foreach ($a in $notas) {
            Add-RxSub $L $a.Titulo
            [void] $L.Add(("    Evidencia : {0}" -f $a.Evidencia))
            [void] $L.Add('')
            $L.AddRange([string[]] (Format-RxParagrafo $a.ParaOCliente))
        }
    }

    # ------------------------------------------------------------------
    $n++
    $secaoBackup = $n
    Add-RxTitulo $L "$n. O QUE SALVAR ANTES DE FORMATAR"
    if (-not $Backup) {
        [void] $L.Add('')
        [void] $L.Add('  A varredura de dados do cliente nao foi executada nesta analise.')
        [void] $L.Add('  Rode sem o parametro -SemBackup para levantar o que precisa ser salvo.')
    } else {
        [void] $L.Add('')
        if ($Backup.TotalEhParcial) {
            [void] $L.Add(("  TOTAL A SALVAR : NO MINIMO {0} GB em {1} arquivos" -f $Backup.TotalGB, $Backup.TotalArquivos))
            [void] $L.Add('')
            [void] $L.Add('  !! ESTE TOTAL ESTA INCOMPLETO !!')
            $L.AddRange([string[]] (Format-RxParagrafo (
                'Nao foi possivel ler o(s) perfil(is) de usuario abaixo, entao os arquivos ' +
                'deles NAO estao somados. O backup real e maior do que o numero acima. ' +
                'Rode a analise como administrador antes de dimensionar a midia e o tempo, ' +
                'ou confirme com o cliente se esses usuarios tem arquivo para salvar.'
            )))
            foreach ($p in @($Backup.PerfisNaoLidos)) {
                [void] $L.Add(("    - {0}  ({1})" -f $p.Usuario, $p.Motivo))
            }
            [void] $L.Add('')
        } else {
            [void] $L.Add(("  TOTAL A SALVAR : {0} GB em {1} arquivos" -f $Backup.TotalGB, $Backup.TotalArquivos))
            [void] $L.Add('')
        }
        if ($Backup.TotalGB -le 15)      { [void] $L.Add('  Cabe num pendrive de 32 GB.') }
        elseif ($Backup.TotalGB -le 50)  { [void] $L.Add('  Precisa de pendrive de 64 GB ou HD externo.') }
        elseif ($Backup.TotalGB -le 200) { [void] $L.Add('  Precisa de HD externo. Reserve tempo: copia nessa faixa leva horas.') }
        else                             { [void] $L.Add('  Volume grande. HD externo obrigatorio e a copia pode levar o dia.') }

        if ($Backup.ArquivosSoNaNuvem -gt 0) {
            [void] $L.Add('')
            [void] $L.Add('  !! ATENCAO - RISCO DE PERDA !!')
            $L.AddRange([string[]] (Format-RxParagrafo (
                "Existem $($Backup.ArquivosSoNaNuvem) arquivo(s) que aparecem na pasta mas estao " +
                'apenas na nuvem (OneDrive). Copiar a pasta NAO copia o conteudo deles. ' +
                'Antes de formatar, confirme o login do OneDrive com o cliente e baixe esses ' +
                'arquivos, ou eles vao sumir sem aviso.'
            )))
        }

        foreach ($p in @($Backup.Perfis)) {
            Add-RxSub $L ("Usuario: {0}  ({1} GB)" -f $p.Usuario, $p.TotalGB)
            foreach ($pasta in @($p.Pastas)) {
                $nuvem = if ($pasta.SoNaNuvem -gt 0) { "  [{0} so na nuvem]" -f $pasta.SoNaNuvem } else { '' }
                [void] $L.Add(("    [ ] {0,-14} {1,8} GB  {2,7} arquivos{3}" -f $pasta.Pasta, $pasta.GB, $pasta.Arquivos, $nuvem))
            }
            foreach ($mail in @($p.Emails)) {
                [void] $L.Add(("    [ ] E-MAIL     {0,8} GB  {1}" -f $mail.GB, $mail.Arquivo))
            }
            foreach ($prog in @($p.Programas)) {
                [void] $L.Add(("    [ ] {0,-14} {1,8} GB  (favoritos / senhas / conversas)" -f $prog.Programa, $prog.GB))
            }
        }

        if (@($Backup.ForaDoPerfil).Count -gt 0) {
            Add-RxSub $L 'Pastas fora da area do usuario (as mais esquecidas)'
            foreach ($f in @($Backup.ForaDoPerfil)) {
                [void] $L.Add(("    [ ] {0,8} GB  {1,7} arquivos  {2}" -f $f.GB, $f.Arquivos, $f.Caminho))
            }
        }

        Add-RxSub $L 'Confirmar com o cliente antes de apagar o disco'
        [void] $L.Add('    [ ] Senha do e-mail (sem ela a caixa nao volta)')
        [void] $L.Add('    [ ] Login e senha do OneDrive / Google Drive')
        [void] $L.Add('    [ ] Licenca do Office - e conta de e-mail da assinatura')
        [void] $L.Add('    [ ] Programa de trabalho especifico (sistema da empresa, contabil, odonto)')
        [void] $L.Add('    [ ] Certificado digital A1 (arquivo .pfx) e a senha dele')
        [void] $L.Add('    [ ] Impressora: modelo e como esta conectada')
        [void] $L.Add('    [ ] Senha do Wi-Fi')
        [void] $L.Add('    [ ] Jogos com progresso salvo na maquina')
    }

    # ------------------------------------------------------------------
    $n++
    Add-RxTitulo $L "$n. ORCAMENTO"
    [void] $L.Add('')
    [void] $L.Add('  Itens levantados pela analise. Valores a combinar.')

    $rotulos = @{
        'PECA'       = 'PECAS NECESSARIAS'
        'LICENCA'    = 'LICENCAS'
        'SERVICO'    = 'SERVICOS (mao de obra)'
        'OBSERVACAO' = 'OBSERVACOES (nao sao itens de cobranca)'
    }

    if (-not $Orcamento -or $Orcamento.Keys.Count -eq 0) {
        [void] $L.Add('')
        [void] $L.Add('  Nenhum item. A analise nao encontrou motivo para servico.')
    } else {
        foreach ($grupo in $Orcamento.Keys) {
            Add-RxSub $L $rotulos[$grupo]
            foreach ($item in $Orcamento[$grupo]) {
                if ($grupo -eq 'OBSERVACAO') {
                    # Recuo pendente: a continuacao entra sob o texto, nao sob
                    # o marcador - assim da para ver onde um item acaba.
                    $linhas = @(Format-RxParagrafo $item -Recuo 6)
                    if ($linhas.Count -gt 0) { $linhas[0] = '    - ' + $linhas[0].TrimStart() }
                    $L.AddRange([string[]] $linhas)
                } else {
                    $L.AddRange([string[]] (Format-RxItemOrcamento $item))
                }
            }
        }
        [void] $L.Add('')
        [void] $L.Add('  ' + ('-' * ($script:Largura - 4)))
        [void] $L.Add(("    {0,-56}  R$ __________" -f 'TOTAL'))
        [void] $L.Add('')
        [void] $L.Add('    Prazo combinado : ____________________________________')
        [void] $L.Add('    Cliente ciente de que:')
        [void] $L.Add('      [ ] os dados serao apagados do disco na formatacao')
        [void] $L.Add(("      [ ] o backup listado na secao {0} foi conferido por ele" -f $secaoBackup))
        if ($hw.Count -gt 0) {
            [void] $L.Add('      [ ] existe PECA com defeito e o problema volta se ela nao for trocada')
        }
        if ($lm.Count -gt 0) {
            [void] $L.Add('      [ ] a maquina tem limite de hardware e nao vai ficar rapida sem upgrade')
        }
        [void] $L.Add('')
        [void] $L.Add('    Assinatura do cliente : ______________________________')
    }

    # ------------------------------------------------------------------
    Add-RxTitulo $L 'ANEXO TECNICO - retrato completo (para o tecnico)'

    Add-RxSub $L 'Sistema'
    [void] $L.Add(($c.Sistema | Format-List | Out-String).TrimEnd())

    Add-RxSub $L 'Processador e video'
    [void] $L.Add(($c.Processador | Format-List | Out-String).TrimEnd())
    [void] $L.Add((@($c.Video) | Format-Table -AutoSize | Out-String).TrimEnd())

    Add-RxSub $L 'Memoria'
    [void] $L.Add(("  instalada: {0} GB | livre: {1} GB | uso: {2}% | slots: {3}/{4}" -f `
        $c.Memoria.InstaladaGB, $c.Memoria.LivreGB, $c.Memoria.UsoPct, $c.Memoria.SlotsUsados, $c.Memoria.SlotsTotais))
    if ($Memoria) {
        [void] $L.Add('  (detalhe dos pentes, telas azuis e teste: ver a secao DIAGNOSTICO DE MEMORIA)')
    } else {
        [void] $L.Add((@($c.Memoria.Pentes) | Format-Table -AutoSize | Out-String).TrimEnd())
    }

    Add-RxSub $L 'Particoes'
    [void] $L.Add((@($c.Volumes) | Format-Table -AutoSize | Out-String).TrimEnd())

    Add-RxSub $L 'Discos fisicos e SMART'
    foreach ($d in @($c.Discos)) {
        [void] $L.Add(("  Disco {0}: {1}" -f $d.Numero, $d.Nome))
        [void] $L.Add(("    midia {0} | barramento {1} | {2} GB | saude {3} | falha prevista: {4}" -f `
            $d.Midia, $d.Barramento, $d.TamanhoGB, $d.Saude, $d.FalhaPrevista))
        [void] $L.Add(("    realocados {0} | pendentes {1} | incorrigiveis {2} | CRC {3}" -f `
            $d.SetoresRealocados, $d.SetoresPendentes, $d.SetoresIncorrigiveis, $d.ErrosCabo))
        [void] $L.Add(("    horas ligado {0} | temperatura {1} C | desgaste {2}%" -f `
            $d.HorasLigado, $d.TemperaturaC, $d.DesgastePct))
        if (-not $d.SmartLido) {
            [void] $L.Add('    (tabela SMART crua indisponivel neste disco - comum em NVMe e USB)')
        }
    }

    Add-RxSub $L 'Temperatura e energia'
    [void] $L.Add(("  zona termica: {0} C" -f $c.TemperaturaPlacaC))
    [void] $L.Add(("  bateria     : {0}" -f ($c.Bateria | Format-List | Out-String).Trim()))
    [void] $L.Add(("  plano       : {0}" -f $c.PlanoEnergia))

    Add-RxSub $L 'Rede'
    [void] $L.Add((@($c.Rede) | Format-List | Out-String).TrimEnd())

    Add-RxSub $L 'Dispositivos com erro'
    if (@($c.DispositivosComErro).Count -eq 0) {
        [void] $L.Add('  nenhum')
    } else {
        [void] $L.Add((@($c.DispositivosComErro) | Format-Table -AutoSize | Out-String).TrimEnd())
    }

    Add-RxSub $L 'Quedas, telas azuis e erros de disco (30 dias)'
    [void] $L.Add(("  tempo medido de inicializacao: {0} s" -f $c.BootSegundos))
    [void] $L.Add(("  eventos de queda/BSOD: {0} | eventos de disco: {1} | WHEA: {2}" -f `
        @($c.EventosQueda).Count, @($c.EventosDisco).Count, @($c.EventosHardware).Count))
    foreach ($e in (@($c.EventosQueda) + @($c.EventosDisco) + @($c.EventosHardware) | Sort-Object Quando -Descending | Select-Object -First 25)) {
        [void] $L.Add(("    {0}  id {1,-5} {2}" -f $e.Quando, $e.Id, $e.Mensagem))
    }

    Add-RxSub $L 'Seguranca e licenca'
    [void] $L.Add(("  ativacao do Windows: {0}" -f $c.Ativacao))
    [void] $L.Add(("  atualizacoes pendentes: {0}" -f $c.AtualizacoesPendentes))
    [void] $L.Add(("  reinicio pendente: {0} | volume marcado como sujo: {1}" -f $c.ReinicioPendente, $c.DiscoSujo))
    if (@($c.Antivirus).Count -gt 0) {
        [void] $L.Add((@($c.Antivirus) | Format-Table -AutoSize | Out-String).TrimEnd())
    }
    if (@($c.AmeacasDefender).Count -gt 0) {
        [void] $L.Add('  ameacas detectadas:')
        [void] $L.Add((@($c.AmeacasDefender) | Format-Table -AutoSize -Wrap | Out-String).TrimEnd())
    }

    Add-RxSub $L 'O que sobe com o Windows'
    [void] $L.Add((@($c.Inicializacao) | Format-Table Nome, Onde, Usuario -AutoSize | Out-String).TrimEnd())

    Add-RxSub $L ("Programas instalados ({0})" -f @($c.Programas).Count)
    [void] $L.Add((@($c.Programas) | Format-Table Nome, Versao -AutoSize | Out-String).TrimEnd())

    Add-RxSub $L 'Processos que mais consomem memoria agora'
    [void] $L.Add((@($c.ProcessosPesados) | Format-Table -AutoSize | Out-String).TrimEnd())

    [void] $L.Add('')
    [void] $L.Add(('=' * $script:Largura))
    [void] $L.Add('  Analise somente de leitura. Nada foi alterado nesta maquina.')
    [void] $L.Add(("  Coletado por {0} em {1}" -f $c.Coletor, $c.Quando))
    [void] $L.Add(('=' * $script:Largura))

    return ($L -join "`r`n")
}

function Show-RxResumo {
    [CmdletBinding()]
    param([array] $Achados, $Veredito, $Backup)

    Write-Host ''
    Write-Host ('=' * 70) -ForegroundColor DarkGray
    Write-Host "  $($Veredito.Titulo)" -ForegroundColor $Veredito.Cor
    Write-Host ('=' * 70) -ForegroundColor DarkGray

    $ordem = @{ 'CRITICO' = 0; 'ATENCAO' = 1; 'INFO' = 2 }
    foreach ($a in ($Achados | Sort-Object { $ordem[$_.Gravidade] }, Tipo)) {
        $cor = switch ($a.Gravidade) {
            'CRITICO' { 'Red' }
            'ATENCAO' { 'Yellow' }
            default   { 'DarkGray' }
        }
        Write-Host ("  [{0,-8}] {1,-8} {2}" -f $a.Tipo, $a.Gravidade, $a.Titulo) -ForegroundColor $cor
        Write-Host ("             formatar resolve? {0}  |  {1}" -f $a.Formatar, $a.Evidencia) -ForegroundColor DarkGray
    }

    if ($Backup) {
        Write-Host ''
        if ($Backup.TotalEhParcial) {
            Write-Host ("  Backup a fazer: NO MINIMO {0} GB em {1} arquivos" -f $Backup.TotalGB, $Backup.TotalArquivos) -ForegroundColor Cyan
            Write-Host ("  INCOMPLETO: {0} perfil(is) de usuario nao pode(m) ser lido(s) - rode como administrador" -f @($Backup.PerfisNaoLidos).Count) -ForegroundColor Red
            foreach ($p in @($Backup.PerfisNaoLidos)) {
                Write-Host ("    - {0}" -f $p.Usuario) -ForegroundColor DarkGray
            }
        } else {
            Write-Host ("  Backup a fazer: {0} GB em {1} arquivos" -f $Backup.TotalGB, $Backup.TotalArquivos) -ForegroundColor Cyan
        }
        if ($Backup.ArquivosSoNaNuvem -gt 0) {
            Write-Host ("  ATENCAO: {0} arquivo(s) estao so na nuvem - baixe antes de formatar" -f $Backup.ArquivosSoNaNuvem) -ForegroundColor Red
        }
    }
    Write-Host ''
}

Export-ModuleMember -Function New-RxLaudo, Show-RxResumo, Format-RxParagrafo, Format-RxItemOrcamento
