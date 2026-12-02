<#
.SYNOPSIS
    Raio-X de TI :: Diagnostico de entregabilidade de e-mail.

.DESCRIPTION
    Verifica MX, SPF (com contagem de lookups DNS), DKIM (varredura de seletores),
    DMARC, MTA-STS, TLS-RPT, BIMI, reputacao em listas DNSBL e portas de submissao.
    Gera relatorio HTML autocontido, pronto para imprimir em PDF e entregar ao cliente.

    Somente leitura: consultas publicas de DNS e testes de conexao TCP.
    Nao acessa caixa postal, nao autentica em servidor, nao altera nada.

.PARAMETER Dominio
    Dominio a auditar. Ex.: contoso.com.br

.PARAMETER Empresa
    Nome do cliente, exibido no cabecalho do relatorio.

.PARAMETER SaidaHtml
    Caminho do arquivo HTML. Padrao: ..\Relatorios\<dominio>-<data>.html

.PARAMETER SeletoresDkim
    Seletores DKIM extras, alem da lista embutida.

.PARAMETER PularBlacklist
    Nao consulta DNSBL.

.PARAMETER PularPortas
    Nao testa conectividade TCP.

.PARAMETER AbrirRelatorio
    Abre o HTML no navegador ao final.

.EXAMPLE
    .\Invoke-EmailDiagnostico.ps1 -Dominio contoso.com.br -Empresa "Contoso" -AbrirRelatorio

.EXAMPLE
    'a.com.br','b.com.br' | ForEach-Object { .\Invoke-EmailDiagnostico.ps1 -Dominio $_ } |
        Select-Object Dominio, Pontuacao, Criticos, Alertas | Format-Table
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$Dominio,

    [string]$Empresa,
    [string]$SaidaHtml,
    [string[]]$SeletoresDkim,
    [switch]$PularBlacklist,
    [switch]$PularPortas,
    [switch]$AbrirRelatorio
)

$ErrorActionPreference = 'Stop'

$raizSuite = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $raizSuite 'Modulos\RaioX.Dns.psm1') -Force
Import-Module (Join-Path $raizSuite 'Modulos\RaioX.Relatorio.psm1') -Force

$Dominio = $Dominio.Trim().TrimEnd('.').ToLower()
if (-not $Empresa) { $Empresa = $Dominio }

# Seletores DKIM mais comuns entre provedores brasileiros e internacionais.
$SeletoresPadrao = @(
    'default', 'dkim', 'mail', 'email', 'smtp', 'key1', 'k1', 's1', 's2',
    'selector1', 'selector2',              # Microsoft 365
    'google',                              # Google Workspace
    'locaweb', 'lwmail',                   # Locaweb
    'zoho', 'titan', 'hostgator', 'uol',
    'mandrill', 'sendgrid', 'mailgun', 'sparkpost', 'amazonses',
    'pm', 'protonmail', 'zmail', 'cm', 'dkim1', 'dkim2'
)

$ZonasDnsbl = @(
    @{ Nome = 'Spamhaus ZEN';  Zona = 'zen.spamhaus.org' },
    @{ Nome = 'SpamCop';       Zona = 'bl.spamcop.net' },
    @{ Nome = 'Barracuda';     Zona = 'b.barracudacentral.org' },
    @{ Nome = 'SORBS';         Zona = 'dnsbl.sorbs.net' },
    @{ Nome = 'UCEPROTECT L1'; Zona = 'dnsbl-1.uceprotect.net' }
)

function Write-Etapa {
    param([string]$Texto)
    Write-Host "  -> $Texto" -ForegroundColor DarkGray
}

#region Verificacoes ---------------------------------------------------------

function Test-RegistrosMx {
    param([string]$Dominio)
    Write-Etapa 'Consultando MX'

    $mx = @(Resolve-RegistroComFallback -Nome $Dominio -Tipo 'MX' | Sort-Object Preference)

    if ($mx.Count -eq 0) {
        return New-Verificacao -Id 'mx' -Titulo 'Registros MX' -Status 'CRITICO' -Peso 15 -Nota 0 `
            -Resumo 'Nenhum registro MX encontrado.' `
            -Detalhes @('Sem MX o dominio nao recebe e-mail algum. Toda mensagem enviada para o dominio e devolvida ao remetente.') `
            -Recomendacao 'Cadastre os registros MX do seu provedor de e-mail na zona DNS do dominio.'
    }

    # RFC 7505 "null MX": prioridade 0 com alvo "." declara que o dominio nao
    # recebe e-mail. E decisao deliberada, nao defeito - e o alvo vazio nao pode
    # ir para o resolvedor, que rejeita string vazia e derruba o diagnostico.
    $mxReais = @($mx | Where-Object { $_.NameExchange -and $_.NameExchange.TrimEnd('.') })

    if ($mxReais.Count -eq 0) {
        return New-Verificacao -Id 'mx' -Titulo 'Registros MX' -Status 'INFO' -Peso 0 -Nota 0 `
            -Resumo 'O dominio declara que nao recebe e-mail.' `
            -Detalhes @('O dominio publica um MX nulo (RFC 7505), que e a forma padronizada de declarar que ele nao recebe mensagem alguma. Costuma ser intencional, em dominio usado so para site ou so para envio.') `
            -Recomendacao 'Se este dominio tambem nao envia e-mail, publique SPF "v=spf1 -all" e DMARC "p=reject" para impedir que terceiros o usem para aplicar golpe em nome da empresa.' `
            -Bruto @('MX nulo (RFC 7505): prioridade 0, alvo "."')
    }

    $bruto = @()
    foreach ($r in $mxReais) {
        $alvo = $r.NameExchange.TrimEnd('.')
        $enderecos = @(Resolve-RegistroComFallback -Nome $alvo -Tipo 'A' |
                       Where-Object { $_.IPAddress } | ForEach-Object { $_.IPAddress })
        $textoIp = '(nao resolve)'
        if ($enderecos.Count -gt 0) { $textoIp = ($enderecos -join ', ') }
        $bruto += ("prioridade {0,-4} {1}  ->  {2}" -f $r.Preference, $alvo, $textoIp)
    }

    $detalhes = @()
    $status = 'OK'
    $nota = 1.0
    $recomendacao = $null

    if (@($bruto | Where-Object { $_ -match '\(nao resolve\)' }).Count -gt 0) {
        $status = 'CRITICO'
        $nota = 0.3
        $detalhes += 'Existe MX apontando para um host que nao resolve em IP. Mensagens direcionadas a ele falham.'
        $recomendacao = 'Corrija ou remova o MX cujo host nao resolve.'
    }

    $unicos = @($mxReais | Select-Object -ExpandProperty NameExchange -Unique)
    if ($unicos.Count -eq 1) {
        if ($status -eq 'OK') {
            $status = 'ALERTA'
            $nota = 0.7
            $recomendacao = 'Garanta ao menos dois servidores MX, para tolerar indisponibilidade do primario.'
        }
        $detalhes += 'Existe apenas um servidor MX. Sem secundario, uma indisponibilidade faz o remetente segurar ou devolver a mensagem.'
    } else {
        $detalhes += "Foram encontrados $($unicos.Count) servidores MX, com redundancia adequada."
    }

    return New-Verificacao -Id 'mx' -Titulo 'Registros MX' -Status $status -Peso 15 -Nota $nota `
        -Resumo "$($unicos.Count) servidor(es) MX publicado(s)." `
        -Detalhes $detalhes -Bruto $bruto -Recomendacao $recomendacao
}

function Get-RegistroSpf {
    param([string]$Dominio)
    foreach ($r in (Resolve-RegistroComFallback -Nome $Dominio -Tipo 'TXT')) {
        $texto = Get-TextoTxt $r
        if ($texto -match '^\s*v=spf1\b') { return $texto.Trim() }
    }
    return $null
}

function Measure-LookupsSpf {
    <# Conta lookups DNS consumidos pelo SPF. O limite do RFC 7208 e 10. #>
    param([string]$Dominio)

    $total = 0
    $visitados = @{}
    $fila = New-Object System.Collections.Queue
    $fila.Enqueue($Dominio)

    while ($fila.Count -gt 0 -and $total -le 40) {
        $atual = $fila.Dequeue()
        if ($visitados.ContainsKey($atual)) { continue }
        $visitados[$atual] = $true

        $spf = Get-RegistroSpf -Dominio $atual
        if (-not $spf) { continue }

        foreach ($token in ($spf -split '\s+')) {
            if ($token -match '^[+\-~?]?include:(.+)$') {
                $total++
                $fila.Enqueue($Matches[1].TrimEnd('.').ToLower())
            } elseif ($token -match '^redirect=(.+)$') {
                $total++
                $fila.Enqueue($Matches[1].TrimEnd('.').ToLower())
            } elseif ($token -match '^[+\-~?]?(a|mx|ptr|exists)([:/].*)?$') {
                $total++
            }
        }
    }
    return $total
}

function Test-Spf {
    param([string]$Dominio)
    Write-Etapa 'Consultando SPF'

    $spf = Get-RegistroSpf -Dominio $Dominio

    if (-not $spf) {
        return New-Verificacao -Id 'spf' -Titulo 'SPF' -Status 'CRITICO' -Peso 25 -Nota 0 `
            -Resumo 'Dominio sem registro SPF.' `
            -Detalhes @(
                'Sem SPF, nenhum servidor de destino consegue confirmar quem esta autorizado a enviar em nome do dominio.',
                'Mensagens legitimas caem em spam com frequencia e qualquer pessoa pode falsificar o remetente.'
            ) `
            -Recomendacao 'Publique um registro TXT no dominio raiz autorizando apenas os servidores que enviam por voce, terminando em -all.'
    }

    $todosSpf = @()
    foreach ($r in (Resolve-RegistroComFallback -Nome $Dominio -Tipo 'TXT')) {
        $t = Get-TextoTxt $r
        if ($t -match '^\s*v=spf1\b') { $todosSpf += $t.Trim() }
    }

    $detalhes = @()
    $status = 'OK'
    $nota = 1.0
    $recomendacao = $null

    # Mais de um SPF invalida a avaliacao inteira (PermError).
    if ($todosSpf.Count -gt 1) {
        $status = 'CRITICO'
        $nota = 0.1
        $detalhes += "Existem $($todosSpf.Count) registros SPF publicados. O RFC permite apenas um; com dois ou mais o resultado vira PermError e a validacao e descartada."
        $recomendacao = 'Consolide tudo em um unico registro SPF e apague os demais.'
    }

    if ($spf -match '(^|\s)\-all\s*$') {
        $detalhes += 'Politica final -all (hard fail): quem nao estiver autorizado tem a mensagem rejeitada. E a configuracao recomendada.'
    } elseif ($spf -match '(^|\s)~all\s*$') {
        if ($status -eq 'OK') { $status = 'ALERTA'; $nota = 0.7 }
        $detalhes += 'Politica final ~all (soft fail): remetente nao autorizado ainda e aceito, geralmente marcado como suspeito. Serve como transicao, nao como configuracao definitiva.'
        $recomendacao = 'Apos confirmar que todos os sistemas legitimos estao no SPF, troque ~all por -all.'
    } elseif ($spf -match '(^|\s)\?all\s*$') {
        $status = 'CRITICO'
        $nota = 0.2
        $detalhes += 'Politica final ?all (neutro): o SPF nao afirma nada. Na pratica equivale a nao ter SPF.'
        $recomendacao = 'Troque ?all por -all.'
    } elseif ($spf -match '(^|\s)\+all\s*$') {
        $status = 'CRITICO'
        $nota = 0
        $detalhes += 'Politica final +all: o dominio autoriza QUALQUER servidor do mundo a enviar em seu nome. E o pior cenario possivel e convite aberto a falsificacao.'
        $recomendacao = 'Remova +all imediatamente e substitua por -all.'
    } else {
        if ($status -eq 'OK') { $status = 'ALERTA'; $nota = 0.6 }
        $detalhes += 'O registro nao termina com um mecanismo all explicito, deixando o comportamento a criterio de cada servidor receptor.'
        $recomendacao = 'Finalize o registro com -all.'
    }

    $lookups = Measure-LookupsSpf -Dominio $Dominio
    if ($lookups -gt 10) {
        $status = 'CRITICO'
        $nota = [Math]::Min($nota, 0.2)
        $detalhes += "O SPF consome $lookups consultas DNS, acima do limite de 10 do RFC 7208. Receptores retornam PermError e ignoram o SPF por completo."
        $recomendacao = 'Reduza a quantidade de include, ou use achatamento (SPF flattening) para caber no limite de 10 lookups.'
    } elseif ($lookups -ge 8) {
        if ($status -eq 'OK') { $status = 'ALERTA'; $nota = 0.75 }
        $detalhes += "O SPF consome $lookups de 10 consultas DNS permitidas. Margem apertada: incluir mais um servico pode estourar o limite."
    } else {
        $detalhes += "O SPF consome $lookups de 10 consultas DNS permitidas."
    }

    if ($spf -match '\bptr\b') {
        $detalhes += 'O registro usa o mecanismo ptr, formalmente desaconselhado pelo RFC por ser lento e pouco confiavel.'
    }

    return New-Verificacao -Id 'spf' -Titulo 'SPF' -Status $status -Peso 25 -Nota $nota `
        -Resumo "Registro SPF publicado, consumindo $lookups de 10 lookups." `
        -Detalhes $detalhes -Bruto $todosSpf -Recomendacao $recomendacao
}

function Test-Dkim {
    param([string]$Dominio, [string[]]$Extras)
    Write-Etapa 'Varrendo seletores DKIM'

    $seletores = @($SeletoresPadrao)
    if ($Extras) { $seletores += $Extras }
    $seletores = @($seletores | Select-Object -Unique)

    $encontrados = @()
    foreach ($s in $seletores) {
        $nome = "$s._domainkey.$Dominio"

        $txt = Resolve-Registro -Nome $nome -Tipo 'TXT'
        if ($txt.Count -eq 0) {
            # Provedores grandes publicam DKIM como CNAME apontando para a zona deles.
            $cname = Resolve-Registro -Nome $nome -Tipo 'CNAME'
            if ($cname.Count -gt 0) {
                $encontrados += [pscustomobject]@{ Seletor = $s; Tipo = 'CNAME'; Valor = $cname[0].NameHost }
            }
            continue
        }
        foreach ($r in $txt) {
            $texto = Get-TextoTxt $r
            if ($texto -match 'v=DKIM1' -or $texto -match 'p=') {
                $encontrados += [pscustomobject]@{ Seletor = $s; Tipo = 'TXT'; Valor = $texto }
            }
        }
    }

    if ($encontrados.Count -eq 0) {
        return New-Verificacao -Id 'dkim' -Titulo 'DKIM' -Status 'ALERTA' -Peso 25 -Nota 0.2 `
            -Resumo 'Nenhum seletor DKIM conhecido respondeu.' `
            -Detalhes @(
                "Foram testados $($seletores.Count) seletores comuns e nenhum retornou chave publica.",
                'Isso NAO prova ausencia de DKIM: o seletor pode ter nome personalizado, visivel apenas no cabecalho de uma mensagem real enviada pelo dominio.',
                'Se realmente nao houver DKIM, Gmail e Outlook tendem a classificar as mensagens como spam, e o DMARC nunca alcanca alinhamento pleno.'
            ) `
            -Recomendacao 'Confirme no painel do provedor se o DKIM esta ativo. Para certeza, abra o cabecalho de um e-mail enviado pelo dominio, procure DKIM-Signature e rode novamente com -SeletoresDkim <seletor>.'
    }

    $bruto = @()
    $detalhes = @()
    $status = 'OK'
    $nota = 1.0

    foreach ($e in $encontrados) {
        $valor = $e.Valor
        if ($valor.Length -gt 120) { $valor = $valor.Substring(0, 120) + '...' }
        $bruto += "$($e.Seletor)._domainkey  [$($e.Tipo)]  $valor"

        if ($e.Tipo -ne 'TXT') { continue }

        if ($e.Valor -match 'p=\s*(;|$)') {
            $status = 'CRITICO'
            $nota = 0.1
            $detalhes += "O seletor '$($e.Seletor)' existe mas esta com a chave publica vazia (p=), o que indica chave revogada. Assinaturas feitas com ele falham."
        } elseif ($e.Valor -match 'p=([A-Za-z0-9+/=]+)') {
            if ($Matches[1].Length -lt 220) {
                if ($status -eq 'OK') { $status = 'ALERTA'; $nota = 0.7 }
                $detalhes += "O seletor '$($e.Seletor)' aparenta usar chave de 1024 bits. Provedores vem migrando para 2048 bits."
            }
        }

        if ($e.Valor -match 't=y') {
            if ($status -eq 'OK') { $status = 'ALERTA'; $nota = 0.75 }
            $detalhes += "O seletor '$($e.Seletor)' esta em modo de teste (t=y). Receptores ignoram falhas de assinatura nesse modo."
        }
    }

    $detalhes += "Seletores ativos localizados: $(($encontrados | Select-Object -ExpandProperty Seletor) -join ', ')."

    $recomendacao = $null
    if ($status -ne 'OK') { $recomendacao = 'Revise junto ao provedor de e-mail os seletores sinalizados acima.' }

    return New-Verificacao -Id 'dkim' -Titulo 'DKIM' -Status $status -Peso 25 -Nota $nota `
        -Resumo "$($encontrados.Count) seletor(es) DKIM ativo(s)." `
        -Detalhes $detalhes -Bruto $bruto -Recomendacao $recomendacao
}

function Test-Dmarc {
    param([string]$Dominio)
    Write-Etapa 'Consultando DMARC'

    $registro = $null
    foreach ($r in (Resolve-RegistroComFallback -Nome "_dmarc.$Dominio" -Tipo 'TXT')) {
        $t = Get-TextoTxt $r
        if ($t -match 'v=DMARC1') { $registro = $t.Trim(); break }
    }

    if (-not $registro) {
        return New-Verificacao -Id 'dmarc' -Titulo 'DMARC' -Status 'CRITICO' -Peso 25 -Nota 0 `
            -Resumo 'Dominio sem registro DMARC.' `
            -Detalhes @(
                'Sem DMARC o dominio nao instrui os receptores sobre o que fazer com mensagens que falham SPF e DKIM.',
                'Tambem nao ha relatorios, o que deixa a equipe cega quanto a tentativas de falsificacao.',
                'Desde 2024 Gmail e Yahoo exigem DMARC de quem envia volume relevante.'
            ) `
            -Recomendacao 'Publique _dmarc.<dominio> comecando por p=none com rua, e evolua para quarantine e depois reject.'
    }

    $politica = 'none'
    if ($registro -match 'p\s*=\s*(none|quarantine|reject)') { $politica = $Matches[1] }

    $pct = 100
    if ($registro -match 'pct\s*=\s*(\d+)') { $pct = [int]$Matches[1] }

    $temRua = ($registro -match 'rua\s*=')
    $temRuf = ($registro -match 'ruf\s*=')

    $detalhes = @()
    $status = 'OK'
    $nota = 1.0
    $recomendacao = $null

    switch ($politica) {
        'reject' {
            $detalhes += 'Politica p=reject: mensagens que falham a validacao sao rejeitadas. E o estagio final e mais protegido.'
        }
        'quarantine' {
            $status = 'ALERTA'
            $nota = 0.7
            $detalhes += 'Politica p=quarantine: mensagens reprovadas vao para a pasta de spam do destinatario, mas ainda sao entregues.'
            $recomendacao = 'Apos algumas semanas sem falso positivo nos relatorios, evolua para p=reject.'
        }
        'none' {
            $status = 'ALERTA'
            $nota = 0.4
            $detalhes += 'Politica p=none: modo apenas monitoramento. O DMARC coleta relatorios mas nao bloqueia nenhuma falsificacao.'
            $recomendacao = 'Analise os relatorios rua, confirme que os envios legitimos passam, e evolua para p=quarantine e depois p=reject.'
        }
    }

    if ($pct -lt 100) {
        $status = 'ALERTA'
        $nota = [Math]::Min($nota, 0.5)
        $detalhes += "O parametro pct=$pct aplica a politica a apenas $pct por cento das mensagens. O restante passa sem tratamento."
    }

    if ($temRua) {
        $detalhes += 'Relatorios agregados (rua) configurados. Essa e a fonte mais rica de diagnostico, com envio diario pelos grandes provedores.'
    } else {
        $status = 'ALERTA'
        $nota = [Math]::Min($nota, 0.6)
        $detalhes += 'Sem endereco rua configurado: nenhum relatorio agregado e recebido e nao ha visibilidade sobre quem envia usando o dominio.'
        $recomendacao = 'Acrescente rua=mailto:dmarc@<dominio> ao registro.'
    }

    if ($temRuf) {
        $detalhes += 'Relatorios forenses (ruf) configurados. Poucos provedores enviam esse tipo, por questoes de privacidade.'
    }

    if ($registro -match 'sp\s*=\s*(none|quarantine|reject)') {
        $detalhes += "Politica para subdominios definida separadamente como sp=$($Matches[1])."
    }

    return New-Verificacao -Id 'dmarc' -Titulo 'DMARC' -Status $status -Peso 25 -Nota $nota `
        -Resumo "DMARC publicado com politica p=$politica." `
        -Detalhes $detalhes -Bruto @($registro) -Recomendacao $recomendacao
}

function Test-RegistrosComplementares {
    param([string]$Dominio)
    Write-Etapa 'Consultando MTA-STS, TLS-RPT e BIMI'

    $detalhes = @()
    $bruto = @()
    $achados = 0

    $mtasts = @(Resolve-RegistroComFallback -Nome "_mta-sts.$Dominio" -Tipo 'TXT')
    if ($mtasts.Count -gt 0) {
        $achados++
        $bruto += "_mta-sts  $(Get-TextoTxt $mtasts[0])"
        $detalhes += 'MTA-STS publicado, o que forca o uso de TLS na entrega e protege contra interceptacao.'
    } else {
        $detalhes += 'MTA-STS ausente. Nao e obrigatorio, mas eleva a seguranca do transporte.'
    }

    $tlsrpt = @(Resolve-RegistroComFallback -Nome "_smtp._tls.$Dominio" -Tipo 'TXT')
    if ($tlsrpt.Count -gt 0) {
        $achados++
        $bruto += "_smtp._tls  $(Get-TextoTxt $tlsrpt[0])"
        $detalhes += 'TLS-RPT publicado, com recebimento de relatorios de falha de TLS.'
    }

    $bimi = @(Resolve-RegistroComFallback -Nome "default._bimi.$Dominio" -Tipo 'TXT')
    if ($bimi.Count -gt 0) {
        $achados++
        $bruto += "default._bimi  $(Get-TextoTxt $bimi[0])"
        $detalhes += 'BIMI publicado, permitindo exibir o logotipo da marca na caixa de entrada.'
    } else {
        $detalhes += 'BIMI ausente. Exige DMARC em p=quarantine ou p=reject e exibe o logotipo da empresa ao lado da mensagem.'
    }

    return New-Verificacao -Id 'extras' -Titulo 'Registros complementares' -Status 'INFO' -Peso 0 -Nota 0 `
        -Resumo "$achados de 3 registros complementares publicados." `
        -Detalhes $detalhes -Bruto $bruto
}

function Test-Reputacao {
    param([string]$Dominio)
    Write-Etapa 'Consultando listas de bloqueio'

    $ips = @()
    $mx = @(Resolve-RegistroComFallback -Nome $Dominio -Tipo 'MX' | Sort-Object Preference |
            Where-Object { $_.NameExchange -and $_.NameExchange.TrimEnd('.') })   # ignora null MX (RFC 7505)
    foreach ($r in $mx) {
        foreach ($a in (Resolve-RegistroComFallback -Nome $r.NameExchange.TrimEnd('.') -Tipo 'A')) {
            if ($a.IPAddress) { $ips += $a.IPAddress }
        }
    }
    $ips = @($ips | Select-Object -Unique | Where-Object { $_ -match '^\d+\.\d+\.\d+\.\d+$' })

    if ($ips.Count -eq 0) {
        return New-Verificacao -Id 'blacklist' -Titulo 'Listas de bloqueio (DNSBL)' -Status 'INFO' -Peso 0 -Nota 0 `
            -Resumo 'Nao foi possivel resolver IPs dos servidores MX para consulta.' `
            -Detalhes @('A verificacao de reputacao depende de resolver os MX em enderecos IP.')
    }

    $resolvedor = Get-ResolvedorPublico
    $bruto = @()
    $listados = @()

    foreach ($ip in $ips) {
        $partes = $ip -split '\.'
        $invertido = "$($partes[3]).$($partes[2]).$($partes[1]).$($partes[0])"

        foreach ($zona in $ZonasDnsbl) {
            $r = @(Resolve-Registro -Nome "$invertido.$($zona.Zona)" -Tipo 'A' -Servidor $resolvedor)
            if ($r.Count -eq 0) {
                $bruto += "$ip @ $($zona.Nome): limpo"
                continue
            }

            $codigo = @($r | Where-Object { $_.IPAddress } | Select-Object -First 1).IPAddress
            # 127.255.255.x sinaliza recusa da propria lista a consultas vindas de
            # resolvedor publico, e nao listagem real do IP consultado.
            if ($codigo -like '127.255.255.*') {
                $bruto += "$ip @ $($zona.Nome): consulta recusada pelo resolvedor publico"
                continue
            }

            $listados += "$ip em $($zona.Nome)"
            $bruto += "$ip @ $($zona.Nome): LISTADO ($codigo)"
        }
    }

    if ($listados.Count -gt 0) {
        return New-Verificacao -Id 'blacklist' -Titulo 'Listas de bloqueio (DNSBL)' -Status 'CRITICO' -Peso 15 -Nota 0 `
            -Resumo "$($listados.Count) ocorrencia(s) de listagem encontrada(s)." `
            -Detalhes (@('Um servidor listado em DNSBL tem mensagens rejeitadas ou enviadas direto para spam por boa parte dos provedores.') + $listados) `
            -Bruto $bruto `
            -Recomendacao 'Solicite a remocao no site da lista correspondente e investigue a origem do envio abusivo antes de pedir a exclusao.'
    }

    return New-Verificacao -Id 'blacklist' -Titulo 'Listas de bloqueio (DNSBL)' -Status 'OK' -Peso 15 -Nota 1.0 `
        -Resumo "Nenhuma listagem encontrada para $($ips.Count) IP(s) verificado(s)." `
        -Detalhes @('Os servidores de entrada do dominio estao limpos nas listas consultadas no momento da analise.') `
        -Bruto $bruto
}

function Test-Portas {
    param([string]$Dominio)
    Write-Etapa 'Testando portas de e-mail a partir desta rede'

    $alvos = @()
    $mx = @(Resolve-RegistroComFallback -Nome $Dominio -Tipo 'MX' | Sort-Object Preference)
    if ($mx.Count -gt 0) {
        $alvos += @{ Alvo = $mx[0].NameExchange.TrimEnd('.'); Porta = 25; Rotulo = 'SMTP entrada' }
    }
    foreach ($h in @("smtp.$Dominio", "mail.$Dominio")) {
        $alvos += @{ Alvo = $h; Porta = 587; Rotulo = 'SMTP submissao STARTTLS' }
        $alvos += @{ Alvo = $h; Porta = 465; Rotulo = 'SMTP submissao SSL' }
        $alvos += @{ Alvo = $h; Porta = 993; Rotulo = 'IMAP sobre SSL' }
    }

    $bruto = @()
    $bloqueadas = 0
    $testadas = 0

    foreach ($item in $alvos) {
        if (@(Resolve-RegistroComFallback -Nome $item.Alvo -Tipo 'A').Count -eq 0) {
            $bruto += "$($item.Alvo):$($item.Porta) - host nao existe no DNS"
            continue
        }
        $testadas++
        if (Test-PortaTcp -Alvo $item.Alvo -Porta $item.Porta) {
            $bruto += "$($item.Alvo):$($item.Porta) [$($item.Rotulo)] - acessivel"
        } else {
            $bloqueadas++
            $bruto += "$($item.Alvo):$($item.Porta) [$($item.Rotulo)] - BLOQUEADA ou sem resposta"
        }
    }

    if ($testadas -eq 0) {
        return New-Verificacao -Id 'portas' -Titulo 'Portas de e-mail' -Status 'INFO' -Peso 0 -Nota 0 `
            -Resumo 'Nenhum host de submissao padrao encontrado para testar.' `
            -Detalhes @('O dominio nao publica smtp.<dominio> nem mail.<dominio>. O provedor pode usar outro nome de servidor.') `
            -Bruto $bruto
    }

    $detalhes = @('Teste feito a partir da rede onde este script rodou. Porta bloqueada aqui indica restricao do firewall local, nao problema do provedor.')
    if ($bloqueadas -gt 0) {
        $detalhes += 'Bloqueio na porta 587 ou 465 impede o cliente de e-mail de ENVIAR mensagens, ainda que o recebimento funcione normalmente.'
        $detalhes += 'Bloqueio da porta 25 saindo da rede corporativa e pratica comum e desejavel, para conter maquinas infectadas.'
    }

    return New-Verificacao -Id 'portas' -Titulo 'Portas de e-mail' -Status 'INFO' -Peso 0 -Nota 0 `
        -Resumo "$bloqueadas de $testadas porta(s) sem resposta a partir desta rede." `
        -Detalhes $detalhes -Bruto $bruto
}

#endregion

#region Execucao -------------------------------------------------------------

Write-Host ''
Write-Host "Raio-X de TI :: Diagnostico de e-mail - $Dominio" -ForegroundColor Cyan
Write-Host ('-' * 62) -ForegroundColor DarkGray

$verificacoes = @()
$verificacoes += Test-RegistrosMx -Dominio $Dominio
$verificacoes += Test-Spf -Dominio $Dominio
$verificacoes += Test-Dkim -Dominio $Dominio -Extras $SeletoresDkim
$verificacoes += Test-Dmarc -Dominio $Dominio
$verificacoes += Test-RegistrosComplementares -Dominio $Dominio
if (-not $PularBlacklist) { $verificacoes += Test-Reputacao -Dominio $Dominio }
if (-not $PularPortas)    { $verificacoes += Test-Portas -Dominio $Dominio }

$pontuacao = Get-PontuacaoPonderada -Verificacoes $verificacoes
$classificacao = Get-Classificacao -Pontuacao $pontuacao

Write-ResumoConsole -Verificacoes $verificacoes -Pontuacao $pontuacao -Classificacao $classificacao

$html = New-RelatorioHtml -Titulo 'Diagnostico de entregabilidade de e-mail' `
    -Alvo $Dominio -Empresa $Empresa -Verificacoes $verificacoes `
    -Pontuacao $pontuacao -Classificacao $classificacao

$caminho = Save-RelatorioHtml -Html $html -Caminho $SaidaHtml `
    -PastaPadrao (Join-Path $raizSuite 'Relatorios') -Alvo $Dominio

Write-Host "  Relatorio: $caminho" -ForegroundColor Cyan
Write-Host ''

if ($AbrirRelatorio) { Start-Process $caminho }

[pscustomobject]@{
    Produto       = 'E-mail'
    Dominio       = $Dominio
    Empresa       = $Empresa
    Pontuacao     = $pontuacao
    Classificacao = $classificacao
    Criticos      = @($verificacoes | Where-Object { $_.Status -eq 'CRITICO' }).Count
    Alertas       = @($verificacoes | Where-Object { $_.Status -eq 'ALERTA' }).Count
    Verificacoes  = $verificacoes
    Relatorio     = $caminho
}

#endregion
