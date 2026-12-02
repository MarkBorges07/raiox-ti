<#
    RaioX.Rdap
    Consulta publica de registro de dominio pelo protocolo RDAP, sucessor do
    WHOIS. Usado para descobrir quando o dominio expira.

    Somente leitura, e sobre dado publico: nao exige autorizacao do titular,
    o que torna esta consulta utilizavel antes do primeiro contato comercial.

    RDAP em vez de WHOIS porque a resposta e JSON com campo de data definido,
    enquanto o WHOIS devolve texto livre que muda de formato a cada registro.
#>

# Servidores por sufixo. O registro.br atende as extensoes brasileiras; para o
# resto, rdap.org redireciona ao servidor autoritativo da extensao.
$script:ServidoresRdap = @(
    @{ Sufixo = '.br';   Url = 'https://rdap.registro.br/domain/{0}' },
    @{ Sufixo = '';      Url = 'https://rdap.org/domain/{0}' }
)

function Get-UrlRdap {
    <#
    .SYNOPSIS
        Escolhe a URL RDAP adequada ao sufixo do dominio.
    #>
    param([Parameter(Mandatory = $true)][string]$Dominio)

    foreach ($servidor in $script:ServidoresRdap) {
        if (-not $servidor.Sufixo) { return ($servidor.Url -f $Dominio) }
        if ($Dominio.ToLower().EndsWith($servidor.Sufixo)) { return ($servidor.Url -f $Dominio) }
    }
    return ('https://rdap.org/domain/{0}' -f $Dominio)
}

function Get-DominioBase {
    <#
    .SYNOPSIS
        Reduz um host ao dominio registravel.
    .DESCRIPTION
        Sufixos brasileiros costumam ter dois niveis (com.br, ind.br, adv.br) e
        o registro esta no terceiro rotulo. Consultar RDAP de "www.x.com.br"
        devolve erro; e preciso perguntar por "x.com.br".
    #>
    param([Parameter(Mandatory = $true)][string]$Nome)

    $partes = @($Nome.Trim().TrimEnd('.').ToLower() -split '\.')
    if ($partes.Count -le 2) { return ($partes -join '.') }

    $doisNiveis = @('com.br', 'net.br', 'org.br', 'ind.br', 'adv.br', 'eng.br', 'esp.br',
        'med.br', 'odo.br', 'vet.br', 'agr.br', 'art.br', 'inf.br', 'srv.br', 'tur.br',
        'blog.br', 'eco.br', 'app.br', 'gov.br', 'edu.br', 'co.uk', 'com.ar', 'com.py',
        'com.uy', 'com.au', 'co.jp')

    $ultimosDois = ($partes[-2..-1] -join '.')
    if ($doisNiveis -contains $ultimosDois -and $partes.Count -ge 3) {
        return ($partes[-3..-1] -join '.')
    }
    return $ultimosDois
}

function Get-RegistroDominio {
    <#
    .SYNOPSIS
        Consulta o RDAP e devolve datas e situacao do registro do dominio.
    .DESCRIPTION
        Falha de consulta devolve Sucesso = falso com o motivo. Nenhuma data e
        estimada: sem resposta do registro, o produto reporta a limitacao em vez
        de inventar um prazo.
    .OUTPUTS
        Objeto com Sucesso, Erro, Dominio, Expiracao, Registro, Alteracao,
        Situacao, Servidores e Fonte.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Dominio,
        [int]$TimeoutSeg = 15
    )

    $alvo = Get-DominioBase -Nome $Dominio
    $url = Get-UrlRdap -Dominio $alvo

    $vazio = [pscustomobject]@{
        Sucesso    = $false
        Erro       = $null
        Dominio    = $alvo
        Expiracao  = $null
        Registro   = $null
        Alteracao  = $null
        Situacao   = @()
        Servidores = @()
        Fonte      = $url
    }

    # Registro RDAP so responde em TLS 1.2; o padrao do PowerShell 5.1 ainda
    # e TLS 1.0 e a chamada falharia com erro generico de conexao.
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

    # Uma retentativa: servidores RDAP publicos aplicam limite de taxa e recusam
    # consultas em sequencia, o que aparece como falha em auditoria de varios
    # dominios seguidos. Uma pausa curta resolve a maioria desses casos.
    $resposta = $null
    for ($tentativa = 1; $tentativa -le 2; $tentativa++) {
        try {
            $resposta = Invoke-RestMethod -Uri $url -TimeoutSec $TimeoutSeg `
                -Headers @{ Accept = 'application/rdap+json' } -ErrorAction Stop
            $vazio.Erro = $null
            break
        } catch {
            $vazio.Erro = $_.Exception.Message
            if ($tentativa -lt 2) { Start-Sleep -Seconds 3 }
        }
    }

    if ($null -eq $resposta) { return $vazio }

    $datas = @{}
    foreach ($evento in @($resposta.events)) {
        $rotulo = [string]$evento.eventAction
        $quando = $null
        try { $quando = [datetime]::Parse($evento.eventDate).ToLocalTime() } catch { continue }
        $datas[$rotulo] = $quando
    }

    $vazio.Sucesso = $true
    $vazio.Expiracao = $datas['expiration']
    $vazio.Registro = $datas['registration']
    $vazio.Alteracao = $datas['last changed']
    $vazio.Situacao = @($resposta.status)
    $vazio.Servidores = @($resposta.nameservers | ForEach-Object { [string]$_.ldhName })

    if (-not $vazio.Expiracao) {
        $vazio.Erro = 'o registro respondeu, mas nao publica a data de expiracao'
    }

    return $vazio
}

Export-ModuleMember -Function Get-UrlRdap, Get-DominioBase, Get-RegistroDominio
