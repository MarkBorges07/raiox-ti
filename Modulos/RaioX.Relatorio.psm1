<#
    RaioX.Relatorio
    Motor de relatorio compartilhado da suite Raio-X de TI.

    Todo produto da suite (e-mail, backup, vencimentos, AD, LGPD...) apenas
    coleta dados e devolve uma lista de verificacoes. A apresentacao, a
    pontuacao e o HTML ficam aqui, em um lugar so.

    Contrato: cada produto monta objetos com New-Verificacao e chama
    New-RelatorioHtml. Nada alem disso.
#>

function New-Verificacao {
    <#
    .SYNOPSIS
        Cria um item de verificacao, unidade basica de qualquer relatorio da suite.
    .PARAMETER Status
        OK, ALERTA, CRITICO ou INFO. Itens INFO nao entram na pontuacao.
    .PARAMETER Peso
        Peso relativo na nota final. Use 0 para itens meramente informativos.
    .PARAMETER Nota
        Quanto do peso foi conquistado, de 0 a 1.
    .PARAMETER Bruto
        Evidencia tecnica: registros consultados, saida de comando, valores lidos.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Id,
        [Parameter(Mandatory = $true)][string]$Titulo,
        [Parameter(Mandatory = $true)][ValidateSet('OK', 'ALERTA', 'CRITICO', 'INFO')][string]$Status,
        [int]$Peso = 0,
        [ValidateRange(0, 1)][double]$Nota = 0,
        [string]$Resumo,
        [string[]]$Detalhes = @(),
        [string]$Recomendacao,
        [string[]]$Bruto = @()
    )

    return [pscustomobject]@{
        Id           = $Id
        Titulo       = $Titulo
        Status       = $Status
        Peso         = $Peso
        Nota         = $Nota
        Resumo       = $Resumo
        Detalhes     = $Detalhes
        Recomendacao = $Recomendacao
        Bruto        = $Bruto
    }
}

function Get-PontuacaoPonderada {
    <#
    .SYNOPSIS
        Media ponderada das verificacoes que tem peso, normalizada de 0 a 100.
    #>
    param([Parameter(Mandatory = $true)][object[]]$Verificacoes)

    $pesoTotal = 0
    $pontos = 0.0
    foreach ($v in $Verificacoes) {
        if ($v.Peso -gt 0) {
            $pesoTotal += $v.Peso
            $pontos += ($v.Peso * $v.Nota)
        }
    }
    if ($pesoTotal -eq 0) { return 0 }
    return [int][Math]::Round(($pontos / $pesoTotal) * 100)
}

function Get-Classificacao {
    <#
    .SYNOPSIS
        Traduz a pontuacao em uma frase para o cabecalho do relatorio.
    #>
    param([Parameter(Mandatory = $true)][int]$Pontuacao)

    if ($Pontuacao -ge 85) { return 'Bom - configuracao saudavel' }
    if ($Pontuacao -ge 60) { return 'Regular - precisa de ajustes' }
    return 'Critico - corrigir com urgencia'
}

function Write-ResumoConsole {
    <#
    .SYNOPSIS
        Imprime no console o resumo colorido das verificacoes e a nota final.
    #>
    param(
        [Parameter(Mandatory = $true)][object[]]$Verificacoes,
        [Parameter(Mandatory = $true)][int]$Pontuacao,
        [Parameter(Mandatory = $true)][string]$Classificacao
    )

    Write-Host ''
    foreach ($v in $Verificacoes) {
        $cor = 'Gray'
        switch ($v.Status) {
            'OK'      { $cor = 'Green' }
            'ALERTA'  { $cor = 'Yellow' }
            'CRITICO' { $cor = 'Red' }
            'INFO'    { $cor = 'Cyan' }
        }
        Write-Host ("  {0,-9} {1,-30} {2}" -f $v.Status, $v.Titulo, $v.Resumo) -ForegroundColor $cor
    }

    $corNota = 'Red'
    if ($Pontuacao -ge 85) { $corNota = 'Green' } elseif ($Pontuacao -ge 60) { $corNota = 'Yellow' }
    Write-Host ''
    Write-Host "  Pontuacao: $Pontuacao/100 - $Classificacao" -ForegroundColor $corNota
    Write-Host ''
}

function ConvertTo-HtmlSeguro {
    <#
    .SYNOPSIS
        Escapa texto para insercao segura no HTML.
    .DESCRIPTION
        Dado coletado de servidor de terceiro pode conter < > & e quebrar o
        relatorio, ou pior, injetar marcacao. Tudo passa por aqui.
    #>
    param([string]$Texto)

    if ([string]::IsNullOrEmpty($Texto)) { return '' }
    return [System.Net.WebUtility]::HtmlEncode($Texto)
}

function Get-ModeloHtml {
    # Mantido em funcao separada para nao poluir a leitura de New-RelatorioHtml.
    return @'
<!DOCTYPE html>
<html lang="pt-BR">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{{TITULO}} - {{ALVO}}</title>
<style>
  :root {
    --tinta: #16202c;
    --tinta-suave: #5a6b7d;
    --linha: #dfe5ec;
    --fundo: #f5f7fa;
    --ok: #1f9d55;
    --alerta: #c98a00;
    --critico: #d13b3b;
    --info: #4a6fa5;
  }
  * { box-sizing: border-box; }
  body {
    margin: 0; padding: 32px 20px;
    font-family: "Segoe UI", Roboto, Helvetica, Arial, sans-serif;
    background: var(--fundo); color: var(--tinta); line-height: 1.55;
  }
  .folha { max-width: 900px; margin: 0 auto; }
  header.capa {
    background: #fff; border: 1px solid var(--linha); border-radius: 10px;
    padding: 28px 32px; margin-bottom: 20px;
  }
  header.capa h1 { margin: 0 0 4px; font-size: 24px; }
  header.capa .alvo { font-size: 15px; color: var(--tinta-suave); margin: 0 0 20px; }
  .placar { display: flex; align-items: center; gap: 20px; flex-wrap: wrap; }
  .nota {
    width: 92px; height: 92px; border-radius: 50%;
    display: flex; flex-direction: column; align-items: center; justify-content: center;
    color: #fff; flex-shrink: 0;
  }
  .nota strong { font-size: 30px; line-height: 1; }
  .nota span { font-size: 10px; letter-spacing: .5px; text-transform: uppercase; }
  .nota.ok { background: var(--ok); }
  .nota.alerta { background: var(--alerta); }
  .nota.critico { background: var(--critico); }
  .placar-texto h2 { margin: 0 0 4px; font-size: 17px; }
  .placar-texto p { margin: 0; color: var(--tinta-suave); font-size: 14px; }
  .cartao {
    background: #fff; border: 1px solid var(--linha); border-left: 4px solid var(--info);
    border-radius: 8px; padding: 18px 22px; margin-bottom: 14px;
    page-break-inside: avoid;
  }
  .cartao.ok { border-left-color: var(--ok); }
  .cartao.alerta { border-left-color: var(--alerta); }
  .cartao.critico { border-left-color: var(--critico); }
  .cartao.info { border-left-color: var(--info); }
  .cartao header { display: flex; justify-content: space-between; align-items: center; gap: 12px; }
  .cartao h3 { margin: 0; font-size: 16px; }
  .selo {
    font-size: 11px; font-weight: 600; text-transform: uppercase; letter-spacing: .4px;
    padding: 3px 10px; border-radius: 20px; color: #fff; white-space: nowrap;
  }
  .cartao.ok .selo { background: var(--ok); }
  .cartao.alerta .selo { background: var(--alerta); }
  .cartao.critico .selo { background: var(--critico); }
  .cartao.info .selo { background: var(--info); }
  .resumo { margin: 10px 0 8px; font-weight: 600; font-size: 14px; }
  .detalhes { margin: 0 0 10px; padding-left: 20px; font-size: 14px; }
  .detalhes li { margin-bottom: 5px; }
  .recomendacao {
    margin: 10px 0 0; padding: 10px 14px; background: #fdf7e6;
    border-radius: 6px; font-size: 14px;
  }
  details { margin-top: 12px; }
  summary { cursor: pointer; font-size: 13px; color: var(--tinta-suave); }
  pre {
    background: #f0f3f7; border: 1px solid var(--linha); border-radius: 6px;
    padding: 12px; overflow-x: auto; font-size: 12px;
    font-family: Consolas, "Courier New", monospace; margin: 8px 0 0;
    white-space: pre-wrap; word-break: break-all;
  }
  .plano {
    background: #fff; border: 1px solid var(--linha); border-radius: 10px;
    padding: 22px 28px; margin-top: 22px;
  }
  .plano h2 { margin: 0 0 12px; font-size: 17px; }
  .plano ol { margin: 0; padding-left: 22px; font-size: 14px; }
  .plano li { margin-bottom: 8px; }
  footer.rodape {
    margin-top: 26px; padding-top: 16px; border-top: 1px solid var(--linha);
    font-size: 12px; color: var(--tinta-suave); text-align: center;
  }
  @media print {
    body { background: #fff; padding: 0; }
    .cartao, header.capa, .plano { border: 1px solid #ccc; }
    details { display: none; }
  }
</style>
</head>
<body>
<div class="folha">

  <header class="capa">
    <h1>{{TITULO}}</h1>
    <p class="alvo">{{EMPRESA}} &middot; {{ALVO}} &middot; {{DATA}}</p>
    <div class="placar">
      <div class="nota {{CLASSE_NOTA}}">
        <strong>{{PONTUACAO}}</strong>
        <span>de 100</span>
      </div>
      <div class="placar-texto">
        <h2>{{CLASSIFICACAO}}</h2>
        <p>{{CONTAGEM}}</p>
      </div>
    </div>
  </header>

  {{CARTOES}}

  <div class="plano">
    <h2>Plano de acao sugerido</h2>
    <ol>
      {{ACOES}}
    </ol>
  </div>

  <footer class="rodape">
    {{RODAPE}}
  </footer>

</div>
</body>
</html>
'@
}

function New-RelatorioHtml {
    <#
    .SYNOPSIS
        Monta o HTML autocontido do relatorio a partir das verificacoes.
    .PARAMETER Titulo
        Titulo do produto. Ex.: "Diagnostico de entregabilidade de e-mail".
    .PARAMETER Alvo
        O que foi auditado: dominio, servidor, rede.
    .PARAMETER Rodape
        Nota de rodape. Padrao explicita que a analise nao alterou nada.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Titulo,
        [Parameter(Mandatory = $true)][string]$Alvo,
        [string]$Empresa,
        [Parameter(Mandatory = $true)][object[]]$Verificacoes,
        [Parameter(Mandatory = $true)][int]$Pontuacao,
        [string]$Classificacao,
        [string]$Rodape = 'Analise feita apenas com consultas de leitura. Nenhuma alteracao foi realizada em servidores, contas ou dispositivos.'
    )

    if (-not $Empresa) { $Empresa = $Alvo }
    if (-not $Classificacao) { $Classificacao = Get-Classificacao -Pontuacao $Pontuacao }

    $mapaStatus = @{
        'OK'      = @{ Rotulo = 'Conforme';    Classe = 'ok' }
        'ALERTA'  = @{ Rotulo = 'Atencao';     Classe = 'alerta' }
        'CRITICO' = @{ Rotulo = 'Critico';     Classe = 'critico' }
        'INFO'    = @{ Rotulo = 'Informativo'; Classe = 'info' }
    }

    $cartoes = New-Object System.Text.StringBuilder
    foreach ($v in $Verificacoes) {
        $meta = $mapaStatus[$v.Status]
        [void]$cartoes.AppendLine("<section class=""cartao $($meta.Classe)"">")
        [void]$cartoes.AppendLine("  <header><h3>$(ConvertTo-HtmlSeguro $v.Titulo)</h3><span class=""selo"">$($meta.Rotulo)</span></header>")
        [void]$cartoes.AppendLine("  <p class=""resumo"">$(ConvertTo-HtmlSeguro $v.Resumo)</p>")

        if ($v.Detalhes.Count -gt 0) {
            [void]$cartoes.AppendLine('  <ul class="detalhes">')
            foreach ($d in $v.Detalhes) {
                [void]$cartoes.AppendLine("    <li>$(ConvertTo-HtmlSeguro $d)</li>")
            }
            [void]$cartoes.AppendLine('  </ul>')
        }

        if ($v.Recomendacao) {
            [void]$cartoes.AppendLine("  <p class=""recomendacao""><strong>O que fazer:</strong> $(ConvertTo-HtmlSeguro $v.Recomendacao)</p>")
        }

        if ($v.Bruto.Count -gt 0) {
            [void]$cartoes.AppendLine('  <details><summary>Evidencia tecnica</summary><pre>')
            foreach ($b in $v.Bruto) {
                [void]$cartoes.AppendLine((ConvertTo-HtmlSeguro $b))
            }
            [void]$cartoes.AppendLine('  </pre></details>')
        }

        [void]$cartoes.AppendLine('</section>')
    }

    $criticos = @($Verificacoes | Where-Object { $_.Status -eq 'CRITICO' })
    $alertas  = @($Verificacoes | Where-Object { $_.Status -eq 'ALERTA' })

    $acoes = New-Object System.Text.StringBuilder
    $comRecomendacao = @(($criticos + $alertas) | Where-Object { $_.Recomendacao })
    if ($comRecomendacao.Count -eq 0) {
        [void]$acoes.AppendLine('<li>Nenhuma acao corretiva necessaria. Manter o monitoramento periodico.</li>')
    } else {
        foreach ($v in $comRecomendacao) {
            [void]$acoes.AppendLine("<li><strong>$(ConvertTo-HtmlSeguro $v.Titulo):</strong> $(ConvertTo-HtmlSeguro $v.Recomendacao)</li>")
        }
    }

    $classePontuacao = 'critico'
    if ($Pontuacao -ge 85) { $classePontuacao = 'ok' }
    elseif ($Pontuacao -ge 60) { $classePontuacao = 'alerta' }

    $contagem = "$($criticos.Count) item(ns) critico(s) e $($alertas.Count) ponto(s) de atencao."

    $html = Get-ModeloHtml
    $html = $html.Replace('{{TITULO}}', (ConvertTo-HtmlSeguro $Titulo))
    $html = $html.Replace('{{ALVO}}', (ConvertTo-HtmlSeguro $Alvo))
    $html = $html.Replace('{{EMPRESA}}', (ConvertTo-HtmlSeguro $Empresa))
    $html = $html.Replace('{{DATA}}', (Get-Date).ToString('dd/MM/yyyy HH:mm'))
    $html = $html.Replace('{{PONTUACAO}}', [string]$Pontuacao)
    $html = $html.Replace('{{CLASSE_NOTA}}', $classePontuacao)
    $html = $html.Replace('{{CLASSIFICACAO}}', (ConvertTo-HtmlSeguro $Classificacao))
    $html = $html.Replace('{{CONTAGEM}}', (ConvertTo-HtmlSeguro $contagem))
    $html = $html.Replace('{{CARTOES}}', $cartoes.ToString())
    $html = $html.Replace('{{ACOES}}', $acoes.ToString())
    $html = $html.Replace('{{RODAPE}}', (ConvertTo-HtmlSeguro $Rodape))

    return $html
}

function Save-RelatorioHtml {
    <#
    .SYNOPSIS
        Grava o HTML em disco, criando a pasta se necessario, e devolve o caminho.
    .PARAMETER PastaPadrao
        Usada quando Caminho nao e informado. O arquivo recebe nome do alvo e carimbo de data.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Html,
        [string]$Caminho,
        [string]$PastaPadrao,
        [string]$Alvo = 'relatorio'
    )

    if (-not $Caminho) {
        if (-not $PastaPadrao) { $PastaPadrao = Join-Path (Get-Location).Path 'relatorios' }
        if (-not (Test-Path $PastaPadrao)) {
            New-Item -ItemType Directory -Path $PastaPadrao -Force | Out-Null
        }
        $seguro = ($Alvo -replace '[\\/:*?"<>|]', '-')
        $carimbo = (Get-Date).ToString('yyyy-MM-dd-HHmm')
        $Caminho = Join-Path $PastaPadrao "$seguro-$carimbo.html"
    } else {
        $pai = Split-Path -Parent $Caminho
        if ($pai -and -not (Test-Path $pai)) {
            New-Item -ItemType Directory -Path $pai -Force | Out-Null
        }
    }

    $Html | Out-File -FilePath $Caminho -Encoding utf8
    return $Caminho
}

Export-ModuleMember -Function New-Verificacao, Get-PontuacaoPonderada, Get-Classificacao,
    Write-ResumoConsole, ConvertTo-HtmlSeguro, New-RelatorioHtml, Save-RelatorioHtml
