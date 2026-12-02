<#
    RaioX.Certificados
    Leitura de certificados: os apresentados por servidores TLS e os instalados
    no repositorio local do Windows (incluindo ICP-Brasil: e-CNPJ, e-CPF, NF-e).

    Nenhuma funcao aqui altera estado. Nao instala, nao remove, nao exporta
    chave privada: apenas le metadado publico.
#>

# Sem Set-StrictMode: as propriedades de X509Certificate2 variam conforme o tipo
# de chave (RSA, ECC, CNG), e o acesso a uma propriedade ausente precisa
# retornar nulo em vez de interromper a coleta.

# Provedores de chave usados por token e cartao. Presenca indica midia A3.
$script:ProvedoresA3 = @(
    'Smart Card', 'SmartCard', 'eToken', 'SafeNet', 'SafeSign', 'Watchdata',
    'AET', 'Gemalto', 'Athena', 'Charismathics', 'Oberthur', 'Token'
)

function Get-DiasParaVencer {
    <#
    .SYNOPSIS
        Dias inteiros ate a data informada. Negativo quando ja passou.
    #>
    param([Parameter(Mandatory = $true)][datetime]$Data)
    return [int][Math]::Floor(($Data - (Get-Date)).TotalDays)
}

function Test-CadeiaCertificado {
    <#
    .SYNOPSIS
        Monta a cadeia de confianca e devolve os problemas encontrados.
    .DESCRIPTION
        A checagem de revogacao fica desligada: a consulta OCSP/CRL depende da
        rede do cliente e trava por dezenas de segundos atras de proxy, o que
        atrasaria toda a coleta sem melhorar o diagnostico de vencimento.
    #>
    param([Parameter(Mandatory = $true)]$Certificado)

    try {
        $cadeia = New-Object System.Security.Cryptography.X509Certificates.X509Chain
        $cadeia.ChainPolicy.RevocationMode = [System.Security.Cryptography.X509Certificates.X509RevocationMode]::NoCheck
        $valida = $cadeia.Build($Certificado)

        $problemas = @()
        foreach ($estado in $cadeia.ChainStatus) {
            $texto = [string]$estado.StatusInformation
            if ($texto) { $problemas += $texto.Trim() }
        }

        return [pscustomobject]@{
            Confiavel = $valida
            Problemas = @($problemas | Where-Object { $_ })
            Elementos = @($cadeia.ChainElements | ForEach-Object { $_.Certificate.Subject })
        }
    } catch {
        return [pscustomobject]@{ Confiavel = $false; Problemas = @('nao foi possivel montar a cadeia'); Elementos = @() }
    }
}

function Get-CertificadoTls {
    <#
    .SYNOPSIS
        Conecta em um host TLS e devolve o certificado apresentado, mesmo que
        ele nao seja valido.
    .DESCRIPTION
        A validacao e desligada de proposito no handshake: um certificado
        vencido ou com nome errado precisa ser LIDO para virar diagnostico. A
        conformidade e avaliada depois, sobre o certificado ja em maos.
    .OUTPUTS
        Objeto com Sucesso, Erro, Certificado, Cadeia e Protocolo.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Alvo,
        [int]$Porta = 443,
        [int]$TimeoutMs = 6000
    )

    $cliente = $null
    $ssl = $null
    try {
        $cliente = New-Object System.Net.Sockets.TcpClient
        $async = $cliente.BeginConnect($Alvo, $Porta, $null, $null)
        if (-not $async.AsyncWaitHandle.WaitOne($TimeoutMs, $false)) {
            $cliente.Close()
            return [pscustomobject]@{ Sucesso = $false; Erro = 'sem resposta na porta'; Certificado = $null; Cadeia = $null; Protocolo = $null }
        }
        $cliente.EndConnect($async)

        $fluxo = $cliente.GetStream()
        $fluxo.ReadTimeout = $TimeoutMs
        $fluxo.WriteTimeout = $TimeoutMs

        $aceitaTudo = [System.Net.Security.RemoteCertificateValidationCallback] { param($a, $b, $c, $d) return $true }
        $ssl = New-Object System.Net.Security.SslStream($fluxo, $false, $aceitaTudo)

        # Tls13 nao existe no enum das versoes antigas do .NET Framework; o
        # conjunto e montado a partir do que a maquina realmente oferece.
        $protocolos = [System.Security.Authentication.SslProtocols]::Tls12
        foreach ($nome in @('Tls11', 'Tls', 'Tls13')) {
            try { $protocolos = $protocolos -bor [System.Security.Authentication.SslProtocols]::$nome } catch { }
        }

        $ssl.AuthenticateAsClient($Alvo, $null, $protocolos, $false)

        $certificado = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($ssl.RemoteCertificate)

        return [pscustomobject]@{
            Sucesso     = $true
            Erro        = $null
            Certificado = $certificado
            Cadeia      = (Test-CadeiaCertificado -Certificado $certificado)
            Protocolo   = [string]$ssl.SslProtocol
        }
    } catch {
        return [pscustomobject]@{
            Sucesso     = $false
            Erro        = $_.Exception.Message
            Certificado = $null
            Cadeia      = $null
            Protocolo   = $null
        }
    } finally {
        if ($ssl) { try { $ssl.Dispose() } catch { } }
        if ($cliente) { try { $cliente.Close() } catch { } }
    }
}

function Get-NomesDoCertificado {
    <#
    .SYNOPSIS
        Devolve os nomes cobertos pelo certificado: o CN mais os SAN.
    .DESCRIPTION
        O Windows formata a extensao SAN no idioma do sistema. Por isso a
        leitura pega o que vem depois do sinal de igual, em vez de procurar o
        rotulo "DNS Name", que em portugues sai como "Nome DNS".
    #>
    param([Parameter(Mandatory = $true)]$Certificado)

    $nomes = @()

    $cn = $Certificado.GetNameInfo([System.Security.Cryptography.X509Certificates.X509NameType]::SimpleName, $false)
    if ($cn) { $nomes += $cn.Trim().ToLower() }

    foreach ($ext in $Certificado.Extensions) {
        if ($ext.Oid.Value -ne '2.5.29.17') { continue }
        foreach ($pedaco in ($ext.Format($false) -split ',')) {
            if ($pedaco -match '=\s*([A-Za-z0-9\*\._\-]+)\s*$') {
                $nomes += $matches[1].Trim().ToLower()
            }
        }
    }

    return @($nomes | Sort-Object -Unique)
}

function Test-NomeCoberto {
    <#
    .SYNOPSIS
        Verifica se o host consultado esta entre os nomes do certificado,
        respeitando curinga de um unico nivel.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$NomeHost,
        [Parameter(Mandatory = $true)][string[]]$Nomes
    )

    $alvo = $NomeHost.Trim().TrimEnd('.').ToLower()
    foreach ($nome in $Nomes) {
        if ($nome -eq $alvo) { return $true }
        if ($nome.StartsWith('*.')) {
            $sufixo = $nome.Substring(1)          # ".exemplo.com.br"
            if ($alvo.EndsWith($sufixo)) {
                # Curinga cobre um nivel so: *.a.com vale para x.a.com, nao para y.x.a.com
                $resto = $alvo.Substring(0, $alvo.Length - $sufixo.Length)
                if ($resto -and $resto -notmatch '\.') { return $true }
            }
        }
    }
    return $false
}

function Get-TamanhoChave {
    <#
    .SYNOPSIS
        Tamanho da chave publica em bits, ou zero quando nao for legivel.
    #>
    param([Parameter(Mandatory = $true)]$Certificado)

    try {
        $tamanho = [int]$Certificado.PublicKey.Key.KeySize
        if ($tamanho -gt 0) { return $tamanho }
    } catch { }
    try { return ([int]$Certificado.GetPublicKey().Length * 8) } catch { }
    return 0
}

function Test-IcpBrasil {
    <#
    .SYNOPSIS
        Identifica certificado da cadeia ICP-Brasil.
    .DESCRIPTION
        O criterio primario e o arco de OID 2.16.76.1, reservado ao ICP-Brasil e
        presente nas politicas e nos campos de titular. O texto do emissor entra
        apenas como segunda evidencia, porque varia de autoridade para
        autoridade.
    #>
    param([Parameter(Mandatory = $true)]$Certificado)

    foreach ($ext in $Certificado.Extensions) {
        if ($ext.Oid.Value -like '2.16.76.1*') { return $true }
        if ($ext.Oid.Value -eq '2.5.29.32') {
            try {
                if ($ext.Format($false) -match '2\.16\.76\.1') { return $true }
            } catch { }
        }
    }
    if ([string]$Certificado.Issuer -match 'ICP-?Brasil|AC\s+(Certisign|Serasa|Valid|Soluti|Safeweb|Digital|Link|Imprensa|SERPRO|Caixa|Prodemge|Boa\s?Vista|Fenacon|Instituto)') { return $true }
    return $false
}

function Format-Cnpj {
    param([Parameter(Mandatory = $true)][string]$Digitos)
    if ($Digitos.Length -ne 14) { return $Digitos }
    return '{0}.{1}.{2}/{3}-{4}' -f $Digitos.Substring(0, 2), $Digitos.Substring(2, 3), $Digitos.Substring(5, 3), $Digitos.Substring(8, 4), $Digitos.Substring(12, 2)
}

function Format-Cpf {
    param([Parameter(Mandatory = $true)][string]$Digitos)
    if ($Digitos.Length -ne 11) { return $Digitos }
    return '{0}.{1}.{2}-{3}' -f $Digitos.Substring(0, 3), $Digitos.Substring(3, 3), $Digitos.Substring(6, 3), $Digitos.Substring(9, 2)
}

function Get-TipoCertificadoIcp {
    <#
    .SYNOPSIS
        Classifica o certificado ICP-Brasil pelo formato do titular.
    .DESCRIPTION
        O padrao ICP-Brasil grava o titular como "NOME:DOCUMENTO". Catorze
        digitos indicam CNPJ (certificado de empresa, o mesmo usado como e-CNPJ
        e na emissao de NF-e); onze digitos indicam CPF.

        Nao se afirma aqui PARA QUE o certificado e usado: o mesmo e-CNPJ atende
        varias finalidades e o certificado nao registra essa escolha.
    #>
    param([Parameter(Mandatory = $true)]$Certificado)

    $cn = ''
    if ([string]$Certificado.Subject -match 'CN=([^,]+)') { $cn = $matches[1].Trim() }

    if ($cn -match ':(\d{14})$') {
        return [pscustomobject]@{
            Tipo      = 'e-CNPJ (empresa)'
            Documento = (Format-Cnpj $matches[1])
            Titular   = ($cn -replace ':\d+$', '')
        }
    }
    if ($cn -match ':(\d{11})$') {
        return [pscustomobject]@{
            Tipo      = 'e-CPF (pessoa fisica)'
            Documento = (Format-Cpf $matches[1])
            Titular   = ($cn -replace ':\d+$', '')
        }
    }
    return [pscustomobject]@{ Tipo = 'ICP-Brasil (outra finalidade)'; Documento = ''; Titular = $cn }
}

function Get-MidiaCertificado {
    <#
    .SYNOPSIS
        Deduz se a chave esta em arquivo (A1) ou em token/cartao (A3).
    .DESCRIPTION
        Le o nome do provedor de chave. Chave CNG que nao expoe o provedor
        devolve "indeterminada" em vez de um palpite: dizer A1 para um A3 muda
        toda a orientacao de renovacao dada ao cliente.
    #>
    param([Parameter(Mandatory = $true)]$Certificado)

    if (-not $Certificado.HasPrivateKey) { return 'sem chave privada nesta maquina' }

    $provedor = ''
    try { $provedor = [string]$Certificado.PrivateKey.CspKeyContainerInfo.ProviderName } catch { }

    if (-not $provedor) {
        try {
            $chave = [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($Certificado)
            if ($chave -and $chave.Key) { $provedor = [string]$chave.Key.Provider.Provider }
        } catch { }
    }

    if (-not $provedor) { return 'indeterminada' }

    foreach ($marca in $script:ProvedoresA3) {
        if ($provedor -like "*$marca*") { return "A3 (token ou cartao: $provedor)" }
    }
    return "A1 (arquivo nesta maquina: $provedor)"
}

function Get-CertificadosLocais {
    <#
    .SYNOPSIS
        Le os certificados instalados nas lojas pessoais do usuario e da maquina.
    .DESCRIPTION
        Somente leitura do repositorio. Certificado A3 so aparece com o token
        conectado; o relatorio precisa dizer isso para que ausencia nao seja
        confundida com falta de certificado.
    #>
    param(
        [string[]]$Lojas = @('Cert:\CurrentUser\My', 'Cert:\LocalMachine\My')
    )

    $resultado = @()
    foreach ($loja in $Lojas) {
        $itens = @()
        try {
            $itens = @(Get-ChildItem -Path $loja -ErrorAction Stop)
        } catch {
            continue   # a loja da maquina exige elevacao; ausencia nao e erro de coleta
        }

        foreach ($cert in $itens) {
            $ehIcp = Test-IcpBrasil -Certificado $cert
            $classificacao = $null
            if ($ehIcp) { $classificacao = Get-TipoCertificadoIcp -Certificado $cert }

            $cn = ''
            if ([string]$cert.Subject -match 'CN=([^,]+)') { $cn = $matches[1].Trim() }

            $emissor = [string]$cert.Issuer
            if ($emissor -match 'CN=([^,]+)') { $emissor = $matches[1].Trim() }

            $resultado += [pscustomobject]@{
                Loja           = $loja
                Assunto        = $cn
                Emissor        = $emissor
                IcpBrasil      = $ehIcp
                Tipo           = $(if ($classificacao) { $classificacao.Tipo } else { 'certificado comum' })
                Documento      = $(if ($classificacao) { $classificacao.Documento } else { '' })
                Titular        = $(if ($classificacao) { $classificacao.Titular } else { $cn })
                Midia          = (Get-MidiaCertificado -Certificado $cert)
                ValidoDe       = $cert.NotBefore
                ValidoAte      = $cert.NotAfter
                DiasParaVencer = (Get-DiasParaVencer -Data $cert.NotAfter)
                Impressao      = $cert.Thumbprint
            }
        }
    }
    return $resultado
}

Export-ModuleMember -Function Get-CertificadoTls, Test-CadeiaCertificado, Get-NomesDoCertificado,
    Test-NomeCoberto, Get-DiasParaVencer, Get-TamanhoChave, Test-IcpBrasil, Get-TipoCertificadoIcp,
    Format-Cnpj, Format-Cpf, Get-MidiaCertificado, Get-CertificadosLocais
