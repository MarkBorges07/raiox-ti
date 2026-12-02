<#
    RaioX.Dns
    Consultas DNS tolerantes a falha, compartilhadas pelos produtos da suite.
    Nenhuma funcao aqui altera estado: apenas leitura.
#>

# Sem Set-StrictMode: os objetos devolvidos por Resolve-DnsName variam de tipo
# conforme o registro, e o acesso a propriedade ausente precisa retornar nulo
# em vez de lancar excecao.

# Resolvedor publico usado como segunda opiniao quando o DNS local nao responde.
$script:ResolvedorPublico = '8.8.8.8'

function Set-ResolvedorPublico {
    <#
    .SYNOPSIS
        Troca o resolvedor usado como fallback (padrao 8.8.8.8).
    #>
    param([Parameter(Mandatory = $true)][string]$Endereco)
    $script:ResolvedorPublico = $Endereco
}

function Get-ResolvedorPublico {
    return $script:ResolvedorPublico
}

function Resolve-Registro {
    <#
    .SYNOPSIS
        Consulta DNS que devolve array vazio em vez de lancar excecao.
    .PARAMETER Nome
        Nome a consultar.
    .PARAMETER Tipo
        Tipo do registro: A, MX, TXT, CNAME, NS, SOA.
    .PARAMETER Servidor
        Servidor DNS especifico. Omitido usa o resolvedor do sistema.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Nome,
        [Parameter(Mandatory = $true)][string]$Tipo,
        [string]$Servidor
    )

    $parametros = @{ Name = $Nome; Type = $Tipo; ErrorAction = 'Stop' }
    if ($Servidor) { $parametros['Server'] = $Servidor }

    try {
        $resultado = Resolve-DnsName @parametros
        # Filtra SOA/registros de autoridade que vem junto quando nao ha resposta.
        return @($resultado | Where-Object { $_.QueryType -eq $Tipo -or $_.Type -eq $Tipo })
    } catch {
        return @()
    }
}

function Resolve-RegistroComFallback {
    <#
    .SYNOPSIS
        Tenta o DNS local; se vier vazio, repete no resolvedor publico.
    .DESCRIPTION
        Necessario em redes cujo DNS interno filtra ou nao resolve zonas externas.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Nome,
        [Parameter(Mandatory = $true)][string]$Tipo
    )

    $r = Resolve-Registro -Nome $Nome -Tipo $Tipo
    if ($r.Count -eq 0) {
        $r = Resolve-Registro -Nome $Nome -Tipo $Tipo -Servidor $script:ResolvedorPublico
    }
    return $r
}

function Get-TextoTxt {
    <#
    .SYNOPSIS
        Concatena os fragmentos de um registro TXT.
    .DESCRIPTION
        O DNS quebra TXT em pedacos de ate 255 caracteres. Sem juntar,
        registros longos (SPF grande, chave DKIM) aparecem cortados.
    #>
    param($Registro)

    if ($null -eq $Registro) { return '' }
    if ($Registro.PSObject.Properties.Name -contains 'Strings') {
        return ($Registro.Strings -join '')
    }
    if ($Registro.PSObject.Properties.Name -contains 'Text') {
        return [string]$Registro.Text
    }
    return ''
}

function Test-PortaTcp {
    <#
    .SYNOPSIS
        Testa uma porta TCP e devolve apenas verdadeiro ou falso.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Alvo,
        [Parameter(Mandatory = $true)][int]$Porta,
        [int]$TimeoutMs = 3000
    )

    try {
        $cliente = New-Object System.Net.Sockets.TcpClient
        $async = $cliente.BeginConnect($Alvo, $Porta, $null, $null)
        $conectou = $async.AsyncWaitHandle.WaitOne($TimeoutMs, $false)
        if ($conectou -and $cliente.Connected) {
            $cliente.EndConnect($async)
            $cliente.Close()
            return $true
        }
        $cliente.Close()
        return $false
    } catch {
        return $false
    }
}

Export-ModuleMember -Function Set-ResolvedorPublico, Get-ResolvedorPublico,
    Resolve-Registro, Resolve-RegistroComFallback, Get-TextoTxt, Test-PortaTcp
