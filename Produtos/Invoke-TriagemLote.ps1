<#
.SYNOPSIS
    Raio-X de TI :: Triagem comercial em lote.

.DESCRIPTION
    Roda o diagnostico de e-mail em uma lista de dominios e devolve a lista
    ORDENADA POR TEMPERATURA COMERCIAL - ou seja, por quao facil e vender o
    conserto, nao por quao ruim esta a nota tecnica.

    A diferenca importa. Uma empresa com nota 40 cujo unico problema e DKIM
    ausente e um prospect ruim: o problema e invisivel para o dono. Uma empresa
    com nota 60 que esta em lista de bloqueio e um prospect quente: o e-mail
    dela esta sendo RECUSADO agora, o dono ja sabe que tem algo errado, e a
    conversa comeca com ele concordando.

    Para cada dominio a saida traz um GANCHO: a frase de abertura, em
    linguagem de dono de empresa, baseada no achado real do relatorio.

    Somente leitura: usa apenas consultas publicas de DNS, exatamente como o
    Invoke-EmailDiagnostico. Nao precisa de acesso, credencial nem autorizacao
    do alvo - por isso pode ser rodado ANTES do primeiro contato.

.PARAMETER Dominios
    Lista de dominios. Aceita entrada por pipeline.

.PARAMETER Arquivo
    Caminho de um .txt com um dominio por linha. Linhas vazias e comecadas por
    # sao ignoradas. Aceita tambem "dominio;Nome da Empresa" separado por ; ou
    por virgula, para o nome sair certo no relatorio.

.PARAMETER Saida
    Caminho do CSV consolidado. Padrao: ..\Relatorios\triagem-<data>.csv

.PARAMETER PularBlacklist
    Nao consulta DNSBL. Nao recomendado: blacklist e o sinal comercial mais
    forte que existe nesta triagem.

.PARAMETER MinimoTemperatura
    Descarta da saida quem ficar abaixo desta temperatura. Padrao 1, que ja
    remove os dominios sem nenhum problema vendavel.

.EXAMPLE
    .\Invoke-TriagemLote.ps1 -Arquivo .\Comercial\prospects.txt

.EXAMPLE
    'empresaa.com.br','empresab.com.br' | .\Invoke-TriagemLote.ps1

.NOTES
    Regra 3 da suite - nunca inventar diagnostico - vale aqui tambem.
    DKIM NAO entra na temperatura: a varredura de seletores nao prova ausencia,
    entao nao pode virar argumento de venda. Ele aparece na coluna Observacao
    apenas como contexto para a conversa tecnica posterior.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline = $true, Position = 0)]
    [string[]]$Dominios,

    [string]$Arquivo,
    [string]$Saida,
    [switch]$PularBlacklist,
    [int]$MinimoTemperatura = 1
)

begin {
    $ErrorActionPreference = 'Stop'

    $raizSuite = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $raizSuite 'Modulos\RaioX.Dns.psm1') -Force
    $scriptEmail = Join-Path $PSScriptRoot 'Invoke-EmailDiagnostico.ps1'
    if (-not (Test-Path $scriptEmail)) {
        throw "Nao encontrei o Invoke-EmailDiagnostico.ps1 em $PSScriptRoot"
    }

    $alvos = New-Object System.Collections.Generic.List[object]

    function Add-Alvo {
        param([string]$Linha)

        $linhaLimpa = $Linha.Trim()
        if (-not $linhaLimpa)            { return }
        if ($linhaLimpa.StartsWith('#')) { return }

        # Aceita "dominio", "dominio;Empresa" ou "dominio,Empresa".
        $partes  = $linhaLimpa -split '[;,]', 2
        $dominio = $partes[0].Trim().TrimEnd('.').ToLower()
        if (-not $dominio) { return }

        # Tolera colagem de URL ou de e-mail.
        $dominio = $dominio -replace '^https?://', ''
        $dominio = $dominio -replace '^www\.', ''
        $dominio = ($dominio -split '/')[0]
        if ($dominio -like '*@*') { $dominio = ($dominio -split '@')[-1] }

        $empresa = $dominio
        if ($partes.Count -eq 2 -and $partes[1].Trim()) { $empresa = $partes[1].Trim() }

        if ($alvos.Dominio -contains $dominio) { return }
        $alvos.Add([pscustomobject]@{ Dominio = $dominio; Empresa = $empresa })
    }
}

process {
    if ($Dominios) { foreach ($d in $Dominios) { Add-Alvo -Linha $d } }
}

end {
    if ($Arquivo) {
        if (-not (Test-Path $Arquivo)) { throw "Arquivo nao encontrado: $Arquivo" }
        foreach ($linha in (Get-Content -Path $Arquivo)) { Add-Alvo -Linha $linha }
    }

    if ($alvos.Count -eq 0) {
        throw 'Nenhum dominio informado. Use -Arquivo ou passe os dominios por pipeline.'
    }

    Write-Host ''
    Write-Host "  Triagem comercial :: $($alvos.Count) dominio(s)" -ForegroundColor Cyan
    Write-Host '  Somente leitura - apenas DNS publico.' -ForegroundColor DarkGray
    Write-Host ''

    # Le $porId do escopo do laco, preenchido a cada dominio.
    function Get-Status([string]$Id) {
        if ($porId.ContainsKey($Id)) { return $porId[$Id].Status }
        return 'AUSENTE'
    }

    # Consulta com repeticao. Em lote grande o resolvedor comeca a limitar, e
    # uma resposta vazia transitoria faria um prospect bom ser rotulado como
    # "dominio morto" - erro silencioso e caro. Duas tentativas antes de
    # concluir ausencia.
    function Test-ExisteRegistro {
        param([string]$Nome, [string]$Tipo, [int]$Tentativas = 2)

        for ($t = 1; $t -le $Tentativas; $t++) {
            $r = @(Resolve-RegistroComFallback -Nome $Nome -Tipo $Tipo)
            if ($Tipo -eq 'MX') {
                $r = @($r | Where-Object { $_.NameExchange -and $_.NameExchange.TrimEnd('.') })
            }
            if ($r.Count -gt 0) { return $true }
            if ($t -lt $Tentativas) { Start-Sleep -Milliseconds 400 }
        }
        return $false
    }

    $resultados = New-Object System.Collections.Generic.List[object]
    $i = 0

    foreach ($alvo in $alvos) {
        $i++
        Write-Progress -Activity 'Triagem comercial' -Status $alvo.Dominio `
            -PercentComplete (($i / $alvos.Count) * 100)

        try {
            # Nao usar $args aqui: e variavel automatica do PowerShell.
            $parametros = @{
                Dominio     = $alvo.Dominio
                Empresa     = $alvo.Empresa
                PularPortas = $true          # porta nao vira argumento de venda
                ErrorAction = 'Stop'
            }
            if ($PularBlacklist) { $parametros['PularBlacklist'] = $true }

            $r = & $scriptEmail @parametros | Select-Object -Last 1
        }
        catch {
            Write-Host ("  [erro] {0}: {1}" -f $alvo.Dominio, $_.Exception.Message) -ForegroundColor Red
            $resultados.Add([pscustomobject]@{
                Dominio     = $alvo.Dominio
                Empresa     = $alvo.Empresa
                Temperatura = -1
                Faixa       = 'ERRO'
                Nota        = $null
                Gancho      = "Falhou: $($_.Exception.Message)"
                Achados     = ''
                Observacao  = ''
                Relatorio   = ''
            })
            continue
        }

        $porId = @{}
        foreach ($v in $r.Verificacoes) { $porId[$v.Id] = $v }

        $temperatura = 0
        $achados     = New-Object System.Collections.Generic.List[string]
        $ganchos     = New-Object System.Collections.Generic.List[object]

        # --- Qualificacao previa: a empresa existe? usa e-mail no dominio? ----
        # Sem isto a triagem confunde tres situacoes muito diferentes:
        #   dominio morto | dominio sem e-mail | e-mail quebrado
        # Só a terceira e prospect de entregabilidade. Vender conserto de
        # e-mail para quem nao tem e-mail no dominio e chegar errado na
        # primeira ligacao - e a primeira ligacao e a unica que voce tem.
        $temMx   = Test-ExisteRegistro -Nome $alvo.Dominio -Tipo 'MX'
        $temSite = $temMx -or
                   (Test-ExisteRegistro -Nome $alvo.Dominio -Tipo 'A') -or
                   (Test-ExisteRegistro -Nome "www.$($alvo.Dominio)" -Tipo 'A')

        if (-not $temSite -and -not $temMx) {
            $resultados.Add([pscustomobject]@{
                Dominio     = $r.Dominio
                Empresa     = $r.Empresa
                Temperatura = -2
                Faixa       = 'DESCARTAR'
                Nota        = $r.Pontuacao
                Gancho      = ''
                Achados     = 'DOMINIO NAO RESOLVE'
                Observacao  = 'Sem site e sem e-mail. Empresa fechada, dominio expirado ou endereco errado na fonte.'
                Relatorio   = $r.Relatorio
            })
            continue
        }

        if (-not $temMx) {
            # Tem site, nao tem MX: a empresa usa Gmail/Hotmail, nao e-mail no
            # dominio proprio. NAO ha entregabilidade para consertar. O que
            # existe de verdade e o risco de falsificacao do dominio - ticket
            # menor, conversa diferente, e honesta.
            $resultados.Add([pscustomobject]@{
                Dominio     = $r.Dominio
                Empresa     = $r.Empresa
                Temperatura = 25
                Faixa       = 'MARCA'
                Nota        = $r.Pontuacao
                Gancho      = 'O dominio de voces nao recebe e-mail - imagino que usem Gmail ou similar no dia a dia. O ponto e outro: justamente por estar sem configuracao, hoje qualquer pessoa consegue enviar e-mail que chega para os seus clientes parecendo que veio de voces, com boleto anexo. Da para bloquear isso.'
                Achados     = 'SEM E-MAIL NO DOMINIO (risco de falsificacao)'
                Observacao  = 'NAO ofereca entregabilidade nem "e-mail caindo em spam" - seria diagnostico errado. So protecao de marca.'
                Relatorio   = $r.Relatorio
            })
            continue
        }

        # --- Sinal 1: lista de bloqueio. O mais forte que existe. -------------
        # O e-mail esta sendo recusado AGORA. O dono ja sentiu a dor.
        if ((Get-Status 'blacklist') -eq 'CRITICO') {
            $temperatura += 100
            $achados.Add('EM LISTA DE BLOQUEIO')
            $ganchos.Add([pscustomobject]@{ Peso = 100; Texto =
                'O dominio de voces esta em lista de bloqueio de spam. Na pratica, parte dos e-mails que voces mandam esta sendo recusada antes de chegar no destinatario - e o remetente nem sempre recebe aviso disso.' })
        }

        # --- Sinal 2: MX quebrado. Recebimento em risco. ----------------------
        # Aqui o MX existe (ja filtrado acima) mas aponta para host que nao
        # resolve. Isso e defeito real, e nao ausencia de e-mail.
        if ((Get-Status 'mx') -eq 'CRITICO') {
            $temperatura += 60
            $achados.Add('MX QUEBRADO')
            $ganchos.Add([pscustomobject]@{ Peso = 60; Texto =
                'A configuracao de recebimento de e-mail do dominio de voces esta com problema. Dependendo de quem esta mandando, a mensagem simplesmente nao chega.' })
        }

        # --- Sinal 3: sem DMARC. O argumento do golpe do boleto. --------------
        # Em PME brasileira este e o que mais converte, porque a fraude de
        # boleto por e-mail falsificado e conhecida de todo dono.
        $stDmarc = Get-Status 'dmarc'
        if ($stDmarc -eq 'CRITICO') {
            $temperatura += 40
            $achados.Add('SEM DMARC')
            $ganchos.Add([pscustomobject]@{ Peso = 55; Texto =
                'Hoje qualquer pessoa na internet consegue enviar um e-mail que chega como se fosse do endereco de voces - inclusive para os seus clientes, com um boleto no anexo. Nao existe nada configurado no dominio para impedir isso.' })
        }
        elseif ($stDmarc -eq 'ALERTA') {
            $temperatura += 20
            $achados.Add('DMARC SEM APLICACAO')
            $ganchos.Add([pscustomobject]@{ Peso = 25; Texto =
                'Voces tem uma protecao contra falsificacao de remetente configurada pela metade: ela avisa, mas nao bloqueia. Quem tentar se passar por voces ainda consegue.' })
        }

        # --- Sinal 4: SPF. Caixa de spam + falsificacao. ----------------------
        $stSpf = Get-Status 'spf'
        if ($stSpf -eq 'CRITICO') {
            $temperatura += 45
            $achados.Add('SEM SPF/SPF QUEBRADO')
            $ganchos.Add([pscustomobject]@{ Peso = 45; Texto =
                'O dominio de voces nao tem a autorizacao de envio configurada. O efeito pratico e duplo: e-mail de voces cai em spam, e qualquer um pode enviar mensagem se passando por voces.' })
        }
        elseif ($stSpf -eq 'ALERTA') {
            $temperatura += 20
            $achados.Add('SPF FRACO')
            $ganchos.Add([pscustomobject]@{ Peso = 20; Texto =
                'A autorizacao de envio do dominio de voces esta configurada, mas de um jeito que os provedores tratam como fraca - o que joga parte dos e-mails para a caixa de spam.' })
        }

        # --- DKIM: contexto, NUNCA argumento de venda. ------------------------
        # Regra 3: a varredura de seletores nao prova ausencia. Nao pontua.
        $obs = ''
        if ((Get-Status 'dkim') -in @('CRITICO', 'ALERTA')) {
            $obs = 'DKIM nao localizado na varredura (inconclusivo - nao usar como abertura)'
        }

        $faixa = 'FRIO'
        if     ($temperatura -ge 100) { $faixa = 'QUENTE' }
        elseif ($temperatura -ge 40)  { $faixa = 'MORNO'  }
        if     ($temperatura -eq 0)   { $faixa = 'NAO PROSPECTAR' }

        $ganchoTexto = ''
        if ($ganchos.Count -gt 0) {
            $ganchoTexto = ($ganchos | Sort-Object -Property Peso -Descending |
                            Select-Object -First 1).Texto
        }

        $resultados.Add([pscustomobject]@{
            Dominio     = $r.Dominio
            Empresa     = $r.Empresa
            Temperatura = $temperatura
            Faixa       = $faixa
            Nota        = $r.Pontuacao
            Gancho      = $ganchoTexto
            Achados     = ($achados -join ' | ')
            Observacao  = $obs
            Relatorio   = $r.Relatorio
        })
    }

    Write-Progress -Activity 'Triagem comercial' -Completed

    # DESCARTAR e ERRO continuam no CSV de proposito. Linha que some sem
    # explicacao vira prospect perdido em silencio - o CSV precisa fechar
    # com o mesmo numero de dominios que entrou.
    $ordenado = $resultados |
        Where-Object { $_.Temperatura -ge $MinimoTemperatura -or $_.Faixa -in @('ERRO', 'DESCARTAR') } |
        Sort-Object -Property Temperatura -Descending

    if (-not $Saida) {
        $carimbo = Get-Date -Format 'yyyy-MM-dd-HHmm'
        $pasta   = Join-Path $raizSuite 'Relatorios'
        if (-not (Test-Path $pasta)) { New-Item -ItemType Directory -Path $pasta -Force | Out-Null }
        $Saida = Join-Path $pasta "triagem-$carimbo.csv"
    }
    $ordenado | Export-Csv -Path $Saida -NoTypeInformation -Encoding UTF8

    $q  = @($ordenado   | Where-Object { $_.Faixa -eq 'QUENTE'    }).Count
    $m  = @($ordenado   | Where-Object { $_.Faixa -eq 'MORNO'     }).Count
    $f  = @($ordenado   | Where-Object { $_.Faixa -eq 'FRIO'      }).Count
    $mc = @($ordenado   | Where-Object { $_.Faixa -eq 'MARCA'     }).Count
    $dc = @($resultados | Where-Object { $_.Faixa -eq 'DESCARTAR' }).Count
    $descartados = $resultados.Count - $ordenado.Count

    Write-Host ''
    Write-Host '  ---------------------------------------------------------------'
    Write-Host ("  QUENTE {0}   MORNO {1}   FRIO {2}   MARCA {3}" -f $q, $m, $f, $mc)
    Write-Host ("  descartados {0}   (dominio que nao resolve: {1})" -f $descartados, $dc)
    Write-Host '  ---------------------------------------------------------------'
    Write-Host ''
    Write-Host '  Comece de cima. Fale com no maximo 5 por dia.' -ForegroundColor Yellow
    Write-Host ("  Planilha: {0}" -f $Saida) -ForegroundColor Cyan
    Write-Host ''

    $ordenado | Select-Object Faixa, Temperatura, Dominio, Nota, Achados | Format-Table -AutoSize

    $ordenado
}
