<#
.SYNOPSIS
    Raio-X de TI :: Diagnostico de vencimentos.

.DESCRIPTION
    Verifica o que tem prazo para vencer e para a operacao quando vence:
    certificado SSL dos sites, registro do dominio e certificados digitais
    ICP-Brasil instalados na maquina (e-CNPJ, e-CPF, NF-e).

    Somente leitura: consulta publica de DNS e RDAP, handshake TLS e leitura do
    repositorio de certificados do Windows. Nao instala, nao renova, nao altera
    nada e nao exporta chave privada.

    A parte remota (SSL e dominio) usa apenas dado publico e roda antes do
    primeiro contato comercial, sem acesso e sem autorizacao previa.

.PARAMETER Dominio
    Dominio a auditar. Ex.: contoso.com.br

.PARAMETER Empresa
    Nome do cliente, exibido no cabecalho do relatorio.

.PARAMETER Hosts
    Hosts HTTPS extras a testar, alem de <dominio> e www.<dominio>.
    Ex.: nfe.contoso.com.br, portal.contoso.com.br

.PARAMETER IncluirCertificadosLocais
    Le tambem os certificados instalados NESTA maquina. Use somente quando o
    script estiver rodando no equipamento do cliente: rodando na sua propria
    maquina, isso colocaria os seus certificados no relatorio dele.

.PARAMETER DiasAlerta
    Prazo em que o certificado passa a exigir atencao. Padrao: 45 dias.

.PARAMETER DiasCritico
    Prazo em que o certificado vira urgencia. Padrao: 15 dias.

.PARAMETER SaidaHtml
    Caminho do arquivo HTML. Padrao: ..\Relatorios\<dominio>-vencimentos-<data>.html

.PARAMETER PularDominio
    Nao consulta o registro do dominio via RDAP.

.PARAMETER AbrirRelatorio
    Abre o HTML no navegador ao final.

.EXAMPLE
    .\Invoke-VencimentosDiagnostico.ps1 -Dominio contoso.com.br -Empresa "Contoso" -AbrirRelatorio

.EXAMPLE
    .\Invoke-VencimentosDiagnostico.ps1 -Dominio contoso.com.br -Hosts nfe.contoso.com.br -IncluirCertificadosLocais

.EXAMPLE
    'a.com.br','b.com.br' | ForEach-Object { .\Invoke-VencimentosDiagnostico.ps1 -Dominio $_ } |
        Select-Object Dominio, Pontuacao, Criticos, Alertas | Format-Table
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$Dominio,

    [string]$Empresa,
    [string[]]$Hosts,
    [switch]$IncluirCertificadosLocais,
    [int]$DiasAlerta = 45,
    [int]$DiasCritico = 15,
    [string]$SaidaHtml,
    [switch]$PularDominio,
    [switch]$AbrirRelatorio
)

$ErrorActionPreference = 'Stop'

$raizSuite = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $raizSuite 'Modulos\RaioX.Dns.psm1') -Force
Import-Module (Join-Path $raizSuite 'Modulos\RaioX.Relatorio.psm1') -Force
Import-Module (Join-Path $raizSuite 'Modulos\RaioX.Certificados.psm1') -Force
Import-Module (Join-Path $raizSuite 'Modulos\RaioX.Rdap.psm1') -Force

$Dominio = $Dominio.Trim().TrimEnd('.').ToLower()
if (-not $Empresa) { $Empresa = $Dominio }

# O registro de dominio tem prazo mais folgado de proposito: perder o dominio
# derruba site e e-mail ao mesmo tempo, e a recuperacao depois do vencimento e
# burocratica e lenta.
$DiasAlertaDominio  = $DiasAlerta * 2
$DiasCriticoDominio = $DiasCritico * 2

function Write-Etapa {
    param([string]$Texto)
    Write-Host "  -> $Texto" -ForegroundColor DarkGray
}

function Get-SituacaoPrazo {
    <#
    .SYNOPSIS
        Traduz dias restantes em status e nota, regra unica para todo o produto.
    #>
    param(
        [Parameter(Mandatory = $true)][int]$Dias,
        [int]$Alerta = $DiasAlerta,
        [int]$Critico = $DiasCritico
    )

    if ($Dias -lt 0)        { return [pscustomobject]@{ Status = 'CRITICO'; Nota = 0.0 } }
    if ($Dias -le $Critico) { return [pscustomobject]@{ Status = 'CRITICO'; Nota = 0.2 } }
    if ($Dias -le $Alerta)  { return [pscustomobject]@{ Status = 'ALERTA';  Nota = 0.6 } }
    return [pscustomobject]@{ Status = 'OK'; Nota = 1.0 }
}

function Format-Prazo {
    <#
    .SYNOPSIS
        Frase de prazo em linguagem de dono de empresa, nao de tecnico.
    #>
    param([Parameter(Mandatory = $true)][int]$Dias)

    if ($Dias -lt 0)  { return "venceu ha $([Math]::Abs($Dias)) dia(s)" }
    if ($Dias -eq 0)  { return 'vence hoje' }
    if ($Dias -eq 1)  { return 'vence amanha' }
    return "vence em $Dias dias"
}

#region Verificacoes ---------------------------------------------------------

function Test-CertificadoSite {
    <#
    .SYNOPSIS
        Le o certificado HTTPS de um host e avalia prazo, cadeia, nome e chave.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Alvo,
        [int]$Peso = 20
    )
    Write-Etapa "Lendo certificado HTTPS de $Alvo"

    $id = 'ssl-' + ($Alvo -replace '[^a-z0-9]', '-')
    $titulo = "Certificado do site $Alvo"

    $leitura = Get-CertificadoTls -Alvo $Alvo -Porta 443
    if (-not $leitura.Sucesso) {
        # Sem handshake nao ha certificado para julgar. Dizer que "esta tudo bem"
        # ou que "esta vencido" seria inventar: o item vira informativo sem peso.
        return New-Verificacao -Id $id -Titulo $titulo -Status 'INFO' -Peso 0 -Nota 0 `
            -Resumo "Nao foi possivel ler o certificado de $Alvo." `
            -Detalhes @(
                'O host nao aceitou conexao segura na porta 443 a partir desta rede.',
                'Pode ser site sem HTTPS, servico publicado em outra porta, ou bloqueio do firewall desta rede. A verificacao nao conclui nada sobre a validade do certificado.'
            ) `
            -Bruto @("$Alvo : $($leitura.Erro)")
    }

    $cert = $leitura.Certificado
    $dias = Get-DiasParaVencer -Data $cert.NotAfter
    $validadeTotal = [int][Math]::Round(($cert.NotAfter - $cert.NotBefore).TotalDays)

    # Certificado de validade curta (Let's Encrypt e similares, 90 dias) e
    # emitido por processo automatico que renova sozinho a cerca de 30 dias do
    # fim. Cobrar renovacao aos 45 dias, como se fosse certificado anual, seria
    # alarme falso em relatorio assinado. Com prazo curto, o que o cliente
    # precisa saber e outra coisa: se a renovacao automatica parou de rodar.
    $renovacaoAutomatica = ($validadeTotal -gt 0 -and $validadeTotal -le 100)
    $alertaHost = $DiasAlerta
    $criticoHost = $DiasCritico
    if ($renovacaoAutomatica) {
        $alertaHost = 12
        $criticoHost = 5
    }

    $situacao = Get-SituacaoPrazo -Dias $dias -Alerta $alertaHost -Critico $criticoHost
    $status = $situacao.Status
    $nota = $situacao.Nota

    $nomes = Get-NomesDoCertificado -Certificado $cert
    $cobre = Test-NomeCoberto -NomeHost $Alvo -Nomes $nomes
    $bits = Get-TamanhoChave -Certificado $cert
    $algoritmo = [string]$cert.SignatureAlgorithm.FriendlyName

    $emissor = [string]$cert.Issuer
    if ($emissor -match 'O=([^,]+)') { $emissor = $matches[1].Trim() }
    elseif ($emissor -match 'CN=([^,]+)') { $emissor = $matches[1].Trim() }

    $detalhes = @()
    if ($dias -lt 0) {
        $detalhes += 'Com o certificado vencido, o navegador exibe pagina vermelha de aviso antes do site. A maioria dos visitantes desiste ali, e quem compra online perde a venda.'
    } elseif ($status -ne 'OK') {
        $detalhes += 'Certificado vencido bloqueia o site com aviso de seguranca no navegador. A renovacao precisa acontecer antes da data, nao no dia.'
    } else {
        $detalhes += "Validade confortavel: $(Format-Prazo $dias)."
    }

    # Abandono antigo nao e renovacao automatica falhando: e certificado
    # esquecido. Chamar os dois pelo mesmo nome tiraria a credibilidade do
    # relatorio na frente de quem conhece o ambiente.
    $renovacaoQuebrada = ($renovacaoAutomatica -and $dias -gt -30)

    if ($renovacaoAutomatica) {
        if ($status -eq 'OK') {
            $detalhes += "Certificado de $validadeTotal dias, do tipo que se renova sozinho cerca de 30 dias antes do vencimento. O prazo curto aqui e normal e nao exige acao."
        } elseif ($renovacaoQuebrada) {
            $detalhes += "Certificado de $validadeTotal dias, do tipo que deveria se renovar sozinho antes do vencimento. Estar neste prazo indica que a renovacao automatica parou de funcionar no servidor, e o site sai do ar se ninguem intervier."
        } else {
            $detalhes += "Certificado de $validadeTotal dias, vencido ha muito tempo. O endereco aparenta estar abandonado ou apontando para um servico que ninguem mantem."
        }
    }

    if (-not $cobre) {
        $status = 'CRITICO'
        $nota = [Math]::Min($nota, 0.2)
        $detalhes += "O certificado nao cobre o endereco $Alvo. O navegador acusa site inseguro mesmo com o certificado dentro do prazo."
    }

    if (-not $leitura.Cadeia.Confiavel) {
        if ($status -eq 'OK') { $status = 'ALERTA' }
        $nota = [Math]::Min($nota, 0.5)
        $detalhes += 'A cadeia de confianca do certificado esta incompleta ou nao e reconhecida. Parte dos visitantes ve aviso de seguranca; e um erro comum de instalacao no servidor.'
    }

    if ($bits -gt 0 -and $bits -lt 2048) {
        if ($status -eq 'OK') { $status = 'ALERTA' }
        $nota = [Math]::Min($nota, 0.5)
        $detalhes += "A chave do certificado tem $bits bits, abaixo do minimo de 2048 aceito hoje."
    }

    if ($algoritmo -match 'sha1|md5') {
        if ($status -eq 'OK') { $status = 'ALERTA' }
        $nota = [Math]::Min($nota, 0.5)
        $detalhes += "O certificado foi assinado com $algoritmo, algoritmo considerado obsoleto e recusado pelos navegadores atuais."
    }

    $recomendacao = $null
    if ($status -ne 'OK') {
        if ($dias -lt 0) {
            $recomendacao = "Substitua o certificado de $Alvo, vencido desde $($cert.NotAfter.ToString('dd/MM/yyyy')), e deixe a renovacao automatica ativa no servidor."
        } elseif ($renovacaoQuebrada -and $dias -le $alertaHost) {
            $recomendacao = "Verifique o processo de renovacao automatica do certificado de $Alvo no servidor: ele deveria ter renovado e nao renovou."
        } elseif ($dias -le $alertaHost) {
            $recomendacao = "Renove o certificado de $Alvo antes de $($cert.NotAfter.ToString('dd/MM/yyyy')) e confirme a renovacao automatica junto ao provedor de hospedagem."
        } else {
            $recomendacao = "Corrija a instalacao do certificado de $Alvo no servidor: cadeia completa e nome do site conferindo com o certificado."
        }
    }

    $bruto = @(
        "host       : $Alvo",
        "assunto    : $($cert.Subject)",
        "emissor    : $($cert.Issuer)",
        "valido de  : $($cert.NotBefore.ToString('dd/MM/yyyy HH:mm'))",
        "valido ate : $($cert.NotAfter.ToString('dd/MM/yyyy HH:mm'))  ($dias dia(s))",
        "validade   : $validadeTotal dia(s) no total$(if ($renovacaoAutomatica) { ' - emissao automatica' })",
        "nomes      : $($nomes -join ', ')",
        "chave      : $bits bits / $algoritmo",
        "protocolo  : $($leitura.Protocolo)",
        "cadeia     : confiavel=$($leitura.Cadeia.Confiavel) $($leitura.Cadeia.Problemas -join '; ')",
        "serie      : $($cert.SerialNumber)"
    )

    return New-Verificacao -Id $id -Titulo $titulo -Status $status -Peso $Peso -Nota $nota `
        -Resumo "Emitido por $emissor, $(Format-Prazo $dias) (em $($cert.NotAfter.ToString('dd/MM/yyyy')))." `
        -Detalhes $detalhes -Recomendacao $recomendacao -Bruto $bruto
}

function Test-RegistroDominioVencimento {
    <#
    .SYNOPSIS
        Consulta o vencimento do registro do dominio no RDAP do registrador.
    #>
    param([Parameter(Mandatory = $true)][string]$Dominio)
    Write-Etapa 'Consultando o registro do dominio'

    $registro = Get-RegistroDominio -Dominio $Dominio

    if (-not $registro.Sucesso -or -not $registro.Expiracao) {
        $motivo = if ($registro.Erro) { $registro.Erro } else { 'sem resposta do registrador' }
        return New-Verificacao -Id 'dominio' -Titulo 'Registro do dominio' -Status 'ALERTA' -Peso 0 -Nota 0 `
            -Resumo 'Nao foi possivel confirmar a data de vencimento do dominio.' `
            -Detalhes @(
                'A consulta publica ao registrador nao respondeu ou nao publica a data. Isso nao significa que o dominio esteja irregular: significa que a data precisa ser conferida no painel do registrador.',
                'Vale conferir manualmente, porque dominio vencido derruba site e e-mail ao mesmo tempo.'
            ) `
            -Recomendacao "Confirme a data de vencimento de $($registro.Dominio) no painel do registrador e ative a renovacao automatica." `
            -Bruto @("consulta: $($registro.Fonte)", "resultado: $motivo")
    }

    $dias = Get-DiasParaVencer -Data $registro.Expiracao
    $situacao = Get-SituacaoPrazo -Dias $dias -Alerta $DiasAlertaDominio -Critico $DiasCriticoDominio
    $status = $situacao.Status
    $nota = $situacao.Nota

    $detalhes = @()
    if ($dias -lt 0) {
        $detalhes += 'O dominio esta vencido. Site fora do ar e e-mail parado sao consequencia direta, e o endereco pode ser registrado por terceiro depois do periodo de carencia.'
    } elseif ($status -ne 'OK') {
        $detalhes += 'Vencer o dominio derruba site e e-mail no mesmo instante. A recuperacao depois do prazo e burocratica e nem sempre e possivel.'
        $detalhes += 'A causa mais comum nao e falta de dinheiro: e o aviso de renovacao chegar em um e-mail de ex-funcionario ou de quem montou o site anos atras.'
    } else {
        $detalhes += "Registro em dia: $(Format-Prazo $dias)."
    }

    if ($registro.Situacao.Count -gt 0) {
        $detalhes += "Situacao informada pelo registrador: $($registro.Situacao -join ', ')."
    }

    $recomendacao = $null
    if ($status -ne 'OK') {
        $recomendacao = "Renove o dominio $($registro.Dominio) e ative a renovacao automatica, com o aviso indo para um e-mail que a empresa controla hoje."
    }

    $bruto = @(
        "dominio    : $($registro.Dominio)",
        "consulta   : $($registro.Fonte)",
        "registrado : $(if ($registro.Registro) { $registro.Registro.ToString('dd/MM/yyyy') } else { 'nao informado' })",
        "alterado   : $(if ($registro.Alteracao) { $registro.Alteracao.ToString('dd/MM/yyyy') } else { 'nao informado' })",
        "expira     : $($registro.Expiracao.ToString('dd/MM/yyyy'))  ($dias dia(s))",
        "situacao   : $($registro.Situacao -join ', ')",
        "servidores : $($registro.Servidores -join ', ')"
    )

    return New-Verificacao -Id 'dominio' -Titulo 'Registro do dominio' -Status $status -Peso 25 -Nota $nota `
        -Resumo "$($registro.Dominio) $(Format-Prazo $dias) (em $($registro.Expiracao.ToString('dd/MM/yyyy')))." `
        -Detalhes $detalhes -Recomendacao $recomendacao -Bruto $bruto
}

function Test-CertificadosIcpBrasil {
    <#
    .SYNOPSIS
        Avalia os certificados ICP-Brasil instalados nesta maquina.
    #>
    param([Parameter(Mandatory = $true)][object[]]$Locais)

    $icp = @($Locais | Where-Object { $_.IcpBrasil })

    if ($icp.Count -eq 0) {
        return New-Verificacao -Id 'icp-brasil' -Titulo 'Certificado digital (e-CNPJ, e-CPF, NF-e)' -Status 'INFO' -Peso 0 -Nota 0 `
            -Resumo 'Nenhum certificado ICP-Brasil encontrado nesta maquina.' `
            -Detalhes @(
                'A leitura cobre o repositorio de certificados desta maquina e do usuario que executou a analise.',
                'Certificado A3 em token ou cartao so aparece com a midia conectada, e certificado instalado em outro computador nao aparece aqui. Ausencia nesta lista nao prova que a empresa nao tenha certificado.'
            ) `
            -Bruto @("certificados lidos no repositorio: $($Locais.Count)")
    }

    $piorNota = 1.0
    $status = 'OK'
    $detalhes = @()
    $bruto = @()
    $criticos = @()

    foreach ($cert in ($icp | Sort-Object DiasParaVencer)) {
        $situacao = Get-SituacaoPrazo -Dias $cert.DiasParaVencer
        if ($situacao.Nota -lt $piorNota) { $piorNota = $situacao.Nota }
        if ($situacao.Status -eq 'CRITICO') { $status = 'CRITICO' }
        elseif ($situacao.Status -eq 'ALERTA' -and $status -eq 'OK') { $status = 'ALERTA' }

        $identificacao = $cert.Titular
        if ($cert.Documento) { $identificacao += " ($($cert.Documento))" }

        if ($situacao.Status -ne 'OK') {
            $criticos += "$($cert.Tipo) de $identificacao $(Format-Prazo $cert.DiasParaVencer)"
        }

        $bruto += "$($cert.Tipo) | $identificacao | midia: $($cert.Midia) | ate $($cert.ValidoAte.ToString('dd/MM/yyyy')) ($($cert.DiasParaVencer) dia(s)) | emissor: $($cert.Emissor) | $($cert.Loja)"
    }

    if ($status -eq 'OK') {
        $detalhes += 'Todos os certificados digitais encontrados estao dentro do prazo confortavel.'
    } else {
        $detalhes += 'Certificado digital vencido para a emissao de nota fiscal: a empresa nao fatura ate renovar. Nao existe prorrogacao nem jeitinho no dia seguinte.'
        $detalhes += 'A renovacao exige agendamento de validacao com a autoridade certificadora, o que costuma levar dias. Comecar na semana do vencimento e arriscado.'
        foreach ($item in $criticos) { $detalhes += $item }
    }

    $detalhes += 'A leitura foi feita nesta maquina. Certificado A3 aparece apenas com o token conectado, e certificado instalado em outro computador nao entra nesta lista.'

    $recomendacao = $null
    if ($status -ne 'OK') {
        if (@($icp | Where-Object { $_.DiasParaVencer -lt 0 }).Count -gt 0) {
            $recomendacao = 'Renove imediatamente o certificado digital vencido junto a autoridade certificadora: enquanto ele nao for substituido, a emissao de nota fiscal fica parada.'
        } else {
            $recomendacao = 'Agende a renovacao do certificado digital com a autoridade certificadora com pelo menos 30 dias de antecedencia e guarde a data no calendario da empresa.'
        }
    }

    return New-Verificacao -Id 'icp-brasil' -Titulo 'Certificado digital (e-CNPJ, e-CPF, NF-e)' -Status $status -Peso 25 -Nota $piorNota `
        -Resumo "$($icp.Count) certificado(s) ICP-Brasil encontrado(s) nesta maquina." `
        -Detalhes $detalhes -Recomendacao $recomendacao -Bruto $bruto
}

function Test-CertificadosServidor {
    <#
    .SYNOPSIS
        Aponta certificados nao ICP-Brasil instalados que ja venceram ou estao
        proximos do prazo.
    .DESCRIPTION
        Considera apenas certificados com chave privada nesta maquina: sao os que
        de fato servem algum servico local (site interno, RDS, sistema). Os
        demais sao copias publicas e nao param nada ao vencer.

        Certificados cujo titular e um GUID ficam de fora: sao identidades que o
        proprio Windows emite e renova para conta corporativa e login sem senha.
        Listar isso como pendencia enche o relatorio de item que o cliente nao
        pode resolver e que nao quebra nada ao vencer.
    #>
    param([Parameter(Mandatory = $true)][object[]]$Locais)

    $padraoGuid = '^\{?[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\}?$'

    $candidatos = @($Locais | Where-Object {
        -not $_.IcpBrasil -and
        $_.Midia -ne 'sem chave privada nesta maquina' -and
        $_.Assunto -notmatch $padraoGuid -and
        $_.DiasParaVencer -le $DiasAlerta
    } | Sort-Object DiasParaVencer)

    if ($candidatos.Count -eq 0) {
        return New-Verificacao -Id 'certificados-servico' -Titulo 'Certificados de servicos internos' -Status 'OK' -Peso 10 -Nota 1.0 `
            -Resumo 'Nenhum certificado de servico interno vencido ou proximo do prazo.' `
            -Detalhes @('Foram avaliados os certificados com chave privada instalados nesta maquina, que sao os usados por servicos locais.')
    }

    $vencidos = @($candidatos | Where-Object { $_.DiasParaVencer -lt 0 })
    $status = 'ALERTA'
    $nota = 0.6
    if ($vencidos.Count -gt 0) {
        $status = 'CRITICO'
        $nota = 0.2
    }

    $bruto = @()
    foreach ($cert in $candidatos) {
        $bruto += "$($cert.Assunto) | ate $($cert.ValidoAte.ToString('dd/MM/yyyy')) ($($cert.DiasParaVencer) dia(s)) | emissor: $($cert.Emissor) | $($cert.Loja)"
    }

    return New-Verificacao -Id 'certificados-servico' -Titulo 'Certificados de servicos internos' -Status $status -Peso 10 -Nota $nota `
        -Resumo "$($candidatos.Count) certificado(s) de servico vencido(s) ou proximo(s) do prazo, sendo $($vencidos.Count) ja vencido(s)." `
        -Detalhes @(
            'Sao certificados usados por servicos desta maquina, como sistema interno, acesso remoto ou site na rede local.',
            'Quando vencem, o sintoma que chega ao usuario e aviso de seguranca no navegador ou recusa de conexao do sistema, sem mensagem que explique a causa.'
        ) `
        -Recomendacao 'Renove os certificados listados na evidencia tecnica e registre a data de vencimento no controle da empresa.' `
        -Bruto $bruto
}

#endregion

#region Execucao -------------------------------------------------------------

Write-Host ''
Write-Host "Raio-X de TI :: Diagnostico de vencimentos - $Dominio" -ForegroundColor Cyan
Write-Host ('-' * 62) -ForegroundColor DarkGray

$verificacoes = @()

if (-not $PularDominio) {
    $verificacoes += Test-RegistroDominioVencimento -Dominio $Dominio
}

# Testa apenas hosts que existem no DNS, para nao encher o relatorio de itens
# "nao respondeu" que dizem respeito a nomes que nunca existiram.
$candidatos = @($Dominio, "www.$Dominio")
if ($Hosts) { $candidatos += $Hosts }
$candidatos = @($candidatos | ForEach-Object { $_.Trim().TrimEnd('.').ToLower() } | Sort-Object -Unique)

$alvos = @()
foreach ($alvo in $candidatos) {
    if (@(Resolve-RegistroComFallback -Nome $alvo -Tipo 'A').Count -gt 0) {
        $alvos += $alvo
    } else {
        Write-Etapa "$alvo nao existe no DNS - ignorado"
    }
}

$primeiro = $true
foreach ($alvo in $alvos) {
    $peso = if ($primeiro) { 20 } else { 10 }
    $verificacoes += Test-CertificadoSite -Alvo $alvo -Peso $peso
    $primeiro = $false
}

if ($alvos.Count -eq 0) {
    $verificacoes += New-Verificacao -Id 'ssl' -Titulo 'Certificado de site' -Status 'INFO' -Peso 0 -Nota 0 `
        -Resumo 'Nenhum endereco de site encontrado no DNS para testar.' `
        -Detalhes @('O dominio nao publica endereco proprio nem www. Se houver site em outro endereco, informe-o pelo parametro -Hosts.')
}

if ($IncluirCertificadosLocais) {
    Write-Etapa 'Lendo certificados instalados nesta maquina'
    $locais = @(Get-CertificadosLocais)
    $verificacoes += Test-CertificadosIcpBrasil -Locais $locais
    $verificacoes += Test-CertificadosServidor -Locais $locais
} else {
    $verificacoes += New-Verificacao -Id 'icp-brasil' -Titulo 'Certificado digital (e-CNPJ, e-CPF, NF-e)' -Status 'INFO' -Peso 0 -Nota 0 `
        -Resumo 'Certificados instalados nao foram lidos nesta execucao.' `
        -Detalhes @(
            'A analise cobriu somente o que e publico: certificado dos sites e registro do dominio.',
            'A leitura dos certificados digitais da empresa exige rodar a analise no computador onde eles estao instalados. E o item que costuma trazer a maior surpresa, porque certificado vencido interrompe a emissao de nota fiscal.'
        ) `
        -Recomendacao 'Rode a analise tambem no computador que emite nota fiscal, para incluir o e-CNPJ e o certificado da NF-e.'
}

$pontuacao = Get-PontuacaoPonderada -Verificacoes $verificacoes
$classificacao = Get-Classificacao -Pontuacao $pontuacao

Write-ResumoConsole -Verificacoes $verificacoes -Pontuacao $pontuacao -Classificacao $classificacao

$html = New-RelatorioHtml -Titulo 'Diagnostico de vencimentos' `
    -Alvo $Dominio -Empresa $Empresa -Verificacoes $verificacoes `
    -Pontuacao $pontuacao -Classificacao $classificacao

$caminho = Save-RelatorioHtml -Html $html -Caminho $SaidaHtml `
    -PastaPadrao (Join-Path $raizSuite 'Relatorios') -Alvo "$Dominio-vencimentos"

Write-Host "  Relatorio: $caminho" -ForegroundColor Cyan
Write-Host ''

if ($AbrirRelatorio) { Start-Process $caminho }

[pscustomobject]@{
    Produto       = 'Vencimentos'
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
