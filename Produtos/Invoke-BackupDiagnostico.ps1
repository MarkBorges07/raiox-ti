<#
.SYNOPSIS
    Raio-X de TI :: Diagnostico de backup.

.DESCRIPTION
    Responde a pergunta que o dono da empresa realmente faz: "se eu perder tudo
    agora, o que volta?"

    A diferenca deste produto para um relatorio de software de backup e que ele
    nao aceita "o job terminou com sucesso" como resposta. Ele procura as
    rotinas existentes, e entao TENTA RESTAURAR: extrai uma amostra de verdade,
    confere byte a byte contra o arquivo original, le o pacote inteiro para
    achar corrupcao e compara a lista de arquivos guardados com a lista do que
    deveria estar protegido.

    Somente leitura sobre o backup do cliente. A unica escrita acontece em uma
    pasta temporaria, criada e apagada pelo proprio teste.

    IMPORTANTE: diferente dos diagnosticos de e-mail e vencimentos, este roda
    DENTRO da maquina do cliente. Exige o termo de autorizacao assinado antes.

.PARAMETER Empresa
    Nome do cliente, exibido no cabecalho do relatorio.

.PARAMETER Destino
    Pasta ou pacote .zip de backup a auditar. Omitido, o produto procura
    sozinho em todas as unidades.

.PARAMETER Origem
    Pasta original que deveria estar protegida. Habilita a verificacao de
    cobertura, que e a unica capaz de pegar backup que roda e nao guarda tudo.

.PARAMETER DiasAlerta
    Idade em que o ultimo backup passa a preocupar. Padrao: 2 dias.

.PARAMETER DiasCritico
    Idade em que o ultimo backup vira urgencia. Padrao: 7 dias.

.PARAMETER Amostras
    Quantos arquivos restaurar no teste. Padrao: 5.

.PARAMETER PularRestauracao
    Nao executa o teste de restauracao. Use apenas quando o cliente proibir
    qualquer escrita, mesmo em pasta temporaria - o relatorio registra que a
    prova principal nao foi feita.

.PARAMETER SaidaHtml
    Caminho do arquivo HTML. Padrao: ..\Relatorios\<empresa>-backup-<data>.html

.PARAMETER AbrirRelatorio
    Abre o HTML no navegador ao final.

.EXAMPLE
    .\Invoke-BackupDiagnostico.ps1 -Empresa "Contoso" -AbrirRelatorio

.EXAMPLE
    .\Invoke-BackupDiagnostico.ps1 -Empresa "Contoso" -Destino D:\Backups -Origem C:\Dados

.EXAMPLE
    .\Invoke-BackupDiagnostico.ps1 -Empresa "Contoso" -Destino \\nas\backup\servidor.zip -Amostras 10
#>
[CmdletBinding()]
param(
    [string]$Empresa,
    [string]$Destino,
    [string]$Origem,
    [int]$DiasAlerta = 2,
    [int]$DiasCritico = 7,
    [int]$Amostras = 5,
    [switch]$PularRestauracao,
    [string]$SaidaHtml,
    [switch]$AbrirRelatorio
)

$ErrorActionPreference = 'Stop'

$raizSuite = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $raizSuite 'Modulos\RaioX.Relatorio.psm1') -Force
Import-Module (Join-Path $raizSuite 'Modulos\RaioX.Backup.psm1') -Force

if (-not $Empresa) { $Empresa = $env:COMPUTERNAME }

function Write-Etapa {
    param([string]$Texto)
    Write-Host "  -> $Texto" -ForegroundColor DarkGray
}

function Format-Tamanho {
    param([double]$Bytes)
    if ($Bytes -ge 1TB) { return [string][math]::Round($Bytes / 1TB, 2) + ' TB' }
    if ($Bytes -ge 1GB) { return [string][math]::Round($Bytes / 1GB, 2) + ' GB' }
    if ($Bytes -ge 1MB) { return [string][math]::Round($Bytes / 1MB, 1) + ' MB' }
    return [string][math]::Round($Bytes / 1KB, 1) + ' KB'
}

Write-Host ''
Write-Host "  Raio-X de TI - Diagnostico de backup" -ForegroundColor Cyan
Write-Host "  $Empresa" -ForegroundColor Cyan
Write-Host ''

$verificacoes = @()
$elevado = Test-Administrador
if (-not $elevado) {
    Write-Host '  AVISO: sem privilegio administrativo. Windows Server Backup e copias de sombra nao serao lidos.' -ForegroundColor Yellow
    Write-Host ''
}

# ---------------------------------------------------------------- coleta

Write-Etapa 'Procurando rotinas de backup...'
$wsb       = Get-BackupWindowsServer
$tarefas   = @(Get-BackupTarefaAgendada)
$softwares = Get-BackupSoftwareInstalado
$sombras   = Get-CopiaSombra

Write-Etapa 'Procurando destinos de backup nos discos...'
$destinos = @()
if ($Destino) {
    if (Test-Path -LiteralPath $Destino) {
        $itens = @()
        if (Test-Path -LiteralPath $Destino -PathType Container) {
            $itens = @(Get-ChildItem -LiteralPath $Destino -File -Recurse -Force -ErrorAction SilentlyContinue)
        } else {
            $itens = @(Get-Item -LiteralPath $Destino)
        }
        if ($itens.Count -gt 0) {
            $destinos = @([pscustomobject]@{
                Caminho        = $Destino
                Arquivos       = $itens.Count
                Containers     = @($itens | Where-Object { $_.Extension -match '\.(zip|7z|vbk|tib|bkf|bak)$' }).Count
                TamanhoBytes   = ($itens | Measure-Object Length -Sum).Sum
                MaisRecente    = ($itens | Sort-Object LastWriteTime -Descending)[0].LastWriteTime
                ArquivoRecente = ($itens | Sort-Object LastWriteTime -Descending)[0].FullName
                Midia          = (Get-DiscoFisicoDoCaminho -Caminho $Destino)
            })
        }
    } else {
        Write-Host "  AVISO: o destino informado nao existe: $Destino" -ForegroundColor Yellow
    }
} else {
    $destinos = @(Get-DestinoProvavel)
}

$temRotina = ($wsb.Versoes.Count -gt 0) -or ($tarefas.Count -gt 0) -or
             ($softwares.Instalados.Count -gt 0) -or ($destinos.Count -gt 0)

# ------------------------------------------------- 1. existe rotina de backup

$evidencias = @()
if ($wsb.Versoes.Count -gt 0)          { $evidencias += 'Windows Server Backup com ' + $wsb.Versoes.Count + ' versao(oes) registrada(s).' }
if ($tarefas.Count -gt 0)              { $evidencias += 'Tarefa agendada de backup: ' + (($tarefas | ForEach-Object { $_.Nome }) -join ', ') + '.' }
if ($softwares.Instalados.Count -gt 0) { $evidencias += 'Software de backup instalado: ' + (($softwares.Instalados | ForEach-Object { $_.Nome }) -join ', ') + '.' }
if ($destinos.Count -gt 0)             { $evidencias += 'Pasta de destino com arquivos: ' + $destinos[0].Caminho + '.' }

$bruto = @()
if ($wsb.Limitacao) { $bruto += 'Windows Server Backup: ' + $wsb.Limitacao }
foreach ($t in $tarefas) {
    $bruto += 'Tarefa "' + $t.Nome + '" [' + $t.Estado + '] ultima execucao ' + $t.UltimaExecucao + ' resultado ' + $t.UltimoResultado
    $bruto += '   comando: ' + $t.Comando
}
foreach ($d in $destinos) {
    $bruto += 'Destino ' + $d.Caminho + ' - ' + $d.Arquivos + ' arquivo(s), ' + (Format-Tamanho $d.TamanhoBytes) + ', mais recente ' + $d.MaisRecente
}

if ($temRotina) {
    $verificacoes += New-Verificacao -Id 'existe' -Titulo 'Existe rotina de backup' -Status 'OK' `
        -Peso 30 -Nota 1.0 `
        -Resumo 'Foi encontrada pelo menos uma rotina de backup em funcionamento nesta maquina.' `
        -Detalhes $evidencias `
        -Bruto $bruto
} else {
    $limite = if (-not $elevado) { ' A analise rodou sem privilegio administrativo, entao rotinas configuradas no Windows Server Backup podem nao ter sido vistas.' } else { '' }
    $verificacoes += New-Verificacao -Id 'existe' -Titulo 'Existe rotina de backup' -Status 'CRITICO' `
        -Peso 30 -Nota 0.0 `
        -Resumo 'Nao foi encontrada nenhuma rotina de backup nesta maquina.' `
        -Detalhes @(
            'Sem backup, qualquer falha de disco, roubo do equipamento ou ataque de ransomware significa perda definitiva dos dados.',
            'Recuperacao de dados em laboratorio, quando possivel, custa alguns milhares de reais e leva semanas.' + $limite
        ) `
        -Recomendacao 'Implantar rotina de backup automatica, com copia em disco separado e uma copia fora da empresa.' `
        -Bruto $bruto
}

# ------------------------------------------------------- 2. quando rodou

$datas = @()
if ($wsb.UltimaData) { $datas += $wsb.UltimaData }
foreach ($t in $tarefas) { if ($t.UltimaExecucao) { $datas += $t.UltimaExecucao } }
foreach ($d in $destinos) { if ($d.MaisRecente) { $datas += $d.MaisRecente } }

if ($datas.Count -gt 0) {
    $ultima = ($datas | Sort-Object)[-1]
    $idade = [int]((Get-Date) - $ultima).TotalDays
    $horas = [int]((Get-Date) - $ultima).TotalHours

    $texto = if ($idade -lt 1) { "$horas hora(s) atras" } else { "$idade dia(s) atras" }

    if ($idade -ge $DiasCritico) {
        $st = 'CRITICO'; $nota = 0.0
        $resumo = "O backup mais recente e de $texto. Tudo o que foi criado ou alterado desde entao nao esta protegido."
        $rec = 'Verificar por que a rotina parou e restabelecer a execucao diaria.'
    } elseif ($idade -ge $DiasAlerta) {
        $st = 'ALERTA'; $nota = 0.5
        $resumo = "O backup mais recente e de $texto, acima da frequencia diaria recomendada."
        $rec = 'Ajustar o agendamento para execucao diaria.'
    } else {
        $st = 'OK'; $nota = 1.0
        $resumo = "O backup mais recente e de $texto."
        $rec = $null
    }

    $verificacoes += New-Verificacao -Id 'recencia' -Titulo 'Quando o backup rodou' -Status $st `
        -Peso 25 -Nota $nota `
        -Resumo $resumo `
        -Detalhes @(
            'A idade do backup define quanto trabalho se perde num desastre: um backup de ontem custa um dia de retrabalho; um de duas semanas atras custa duas semanas.',
            'Data e hora da copia mais recente encontrada: ' + $ultima.ToString('dd/MM/yyyy HH:mm') + '.'
        ) `
        -Recomendacao $rec `
        -Bruto @($datas | Sort-Object -Descending | Select-Object -First 10 | ForEach-Object { $_.ToString('dd/MM/yyyy HH:mm') })
} else {
    $verificacoes += New-Verificacao -Id 'recencia' -Titulo 'Quando o backup rodou' -Status 'ALERTA' `
        -Peso 0 -Nota 0 `
        -Resumo 'Nao foi possivel determinar a data do ultimo backup.' `
        -Detalhes @('Nenhuma rotina encontrada registrou data de execucao legivel nesta maquina.') `
        -Recomendacao 'Confirmar manualmente qual e a rotina de backup em uso e quando ela rodou pela ultima vez.'
}

# ----------------------------------------- 3. o backup esta em outra midia

if ($destinos.Count -gt 0) {
    $sistema = Get-DiscoFisicoDoCaminho -Caminho $env:SystemDrive
    $emOutraMidia = @()
    $mesmaMidia = @()
    foreach ($d in $destinos) {
        $m = $d.Midia
        if ($m.Tipo -eq 'rede' -or $m.Tipo -eq 'removivel' -or $m.Tipo -eq 'nuvem') { $emOutraMidia += $d; continue }
        if ($null -ne $m.DiscoFisico -and $null -ne $sistema.DiscoFisico -and $m.DiscoFisico -ne $sistema.DiscoFisico) {
            $emOutraMidia += $d
        } else {
            $mesmaMidia += $d
        }
    }

    $detalhe = @()
    foreach ($d in $destinos) {
        $m = $d.Midia
        $onde = if ($m.Tipo -eq 'nuvem') { 'nuvem, via ' + $m.Servico }
                elseif ($m.Tipo -eq 'rede') { 'servidor de rede ' + $m.Servidor }
                elseif ($m.Tipo -eq 'removivel') { 'disco removivel ' + $m.Letra + ':' }
                elseif ($null -ne $m.DiscoFisico) { 'disco fisico ' + $m.DiscoFisico + ' (unidade ' + $m.Letra + ':)' }
                else { 'local nao identificado' }
        $detalhe += $d.Caminho + ' -> ' + $onde
    }

    if ($emOutraMidia.Count -gt 0) {
        $verificacoes += New-Verificacao -Id 'midia' -Titulo 'Backup em disco separado' -Status 'OK' `
            -Peso 20 -Nota 1.0 `
            -Resumo 'O backup esta gravado em midia diferente da do sistema.' `
            -Detalhes ($detalhe + 'Se o disco do sistema falhar, a copia continua acessivel.') `
            -Bruto $detalhe
    } else {
        $verificacoes += New-Verificacao -Id 'midia' -Titulo 'Backup em disco separado' -Status 'CRITICO' `
            -Peso 20 -Nota 0.0 `
            -Resumo 'O backup esta no MESMO disco fisico do sistema.' `
            -Detalhes ($detalhe + @(
                'Duas letras de unidade (C: e D:) podem ser particoes do mesmo disco - e e o caso aqui.',
                'Quando esse disco falhar, o sistema e o backup se perdem juntos, que e exatamente o cenario contra o qual o backup existe.'
            )) `
            -Recomendacao 'Gravar a copia em outro disco fisico, disco externo ou servidor de rede.' `
            -Bruto $detalhe
    }

    # ------------------------------------------- 4. copia fora da empresa
    $emNuvem = @($destinos | Where-Object { $_.Midia.Tipo -eq 'nuvem' })
    $foraDoPredio = @($destinos | Where-Object { $_.Midia.Tipo -eq 'rede' -or $_.Midia.Tipo -eq 'removivel' })

    if ($emNuvem.Count -gt 0) {
        $servicos = (($emNuvem | ForEach-Object { $_.Midia.Servico } | Sort-Object -Unique) -join ', ')
        $verificacoes += New-Verificacao -Id 'externa' -Titulo 'Copia fora da empresa' -Status 'OK' `
            -Peso 20 -Nota 1.0 `
            -Resumo "Ha copia sincronizada para a nuvem ($servicos)." `
            -Detalhes @(
                'Copia em nuvem sobrevive a incendio, alagamento e furto, que atingem de uma vez todos os equipamentos da sala.',
                'Vale confirmar que a sincronizacao esta em dia e que a conta tem espaco: pasta sincronizada que parou de subir continua parecendo backup, e nao e.'
            ) `
            -Bruto @($emNuvem | ForEach-Object { $_.Caminho + ' -> ' + $_.Midia.Servico })
    } elseif ($foraDoPredio.Count -gt 0) {
        $verificacoes += New-Verificacao -Id 'externa' -Titulo 'Copia fora da empresa' -Status 'OK' `
            -Peso 20 -Nota 1.0 `
            -Resumo 'Ha copia em midia removivel ou em servidor de rede.' `
            -Detalhes @('Confirmar que essa copia sai fisicamente do predio: incendio, alagamento e furto atingem todos os equipamentos da sala ao mesmo tempo.') `
            -Bruto @($foraDoPredio | ForEach-Object { $_.Caminho })
    } else {
        $verificacoes += New-Verificacao -Id 'externa' -Titulo 'Copia fora da empresa' -Status 'ALERTA' `
            -Peso 20 -Nota 0.2 `
            -Resumo 'Todas as copias encontradas estao dentro desta mesma maquina.' `
            -Detalhes @(
                'Incendio, alagamento, furto e ransomware atingem tudo que esta no mesmo lugar, ao mesmo tempo.',
                'A pratica consagrada e a regra 3-2-1: tres copias, em duas midias diferentes, sendo uma fora do local.'
            ) `
            -Recomendacao 'Adicionar copia em nuvem ou em disco externo que seja levado para fora da empresa.' `
            -Bruto @($destinos | ForEach-Object { $_.Caminho })
    }

    # --------------------------------------- 5. backup exposto a ransomware
    $exposicao = Test-BackupExpostoARansomware -Caminho $destinos[0].Caminho
    if ($exposicao.AcessoTodos) {
        $verificacoes += New-Verificacao -Id 'ransomware' -Titulo 'Backup exposto na rede' -Status 'CRITICO' `
            -Peso 20 -Nota 0.0 `
            -Resumo 'A pasta de backup esta compartilhada na rede com permissao de escrita para todos.' `
            -Detalhes @(
                'Ransomware moderno procura e criptografa o backup ANTES dos arquivos de producao, justamente para impedir a recuperacao.',
                'Um backup recente, integro e testado nao vale nada se o invasor pode apaga-lo junto.'
            ) `
            -Recomendacao 'Restringir a permissao do compartilhamento a uma conta especifica de backup, ou remover o compartilhamento.' `
            -Bruto $exposicao.Detalhes
    } elseif ($exposicao.EmCompartilhamento) {
        $verificacoes += New-Verificacao -Id 'ransomware' -Titulo 'Backup exposto na rede' -Status 'ALERTA' `
            -Peso 20 -Nota 0.6 `
            -Resumo 'A pasta de backup esta dentro de um compartilhamento de rede, com permissao restrita.' `
            -Detalhes @('Vale confirmar que somente a conta de backup escreve nessa pasta.') `
            -Bruto $exposicao.Detalhes
    } else {
        $verificacoes += New-Verificacao -Id 'ransomware' -Titulo 'Backup exposto na rede' -Status 'OK' `
            -Peso 20 -Nota 1.0 `
            -Resumo 'A pasta de backup nao esta compartilhada na rede.' `
            -Detalhes @('Reduz a chance de o backup ser criptografado junto com os dados num ataque de ransomware.')
    }

    # ------------------------------------------- 6. espaco livre no destino
    $midiaPrincipal = $destinos[0].Midia
    if ($midiaPrincipal.Letra) {
        try {
            $disco = Get-CimInstance Win32_LogicalDisk -Filter ("DeviceID='" + $midiaPrincipal.Letra + ":'") -ErrorAction Stop
            $livrePct = [math]::Round(100.0 * $disco.FreeSpace / $disco.Size, 1)
            $livreTxt = Format-Tamanho $disco.FreeSpace

            if ($livrePct -lt 5) { $st = 'CRITICO'; $nota = 0.0; $rec = 'Liberar espaco ou ampliar o disco de backup imediatamente.' }
            elseif ($livrePct -lt 15) { $st = 'ALERTA'; $nota = 0.5; $rec = 'Planejar ampliacao do disco de backup.' }
            else { $st = 'OK'; $nota = 1.0; $rec = $null }

            $verificacoes += New-Verificacao -Id 'espaco' -Titulo 'Espaco livre no destino' -Status $st `
                -Peso 10 -Nota $nota `
                -Resumo "Restam $livreTxt livres ($livrePct%) na unidade de backup." `
                -Detalhes @('Quando o destino enche, a rotina passa a falhar - em geral sem que ninguem perceba, porque o ultimo arquivo continua la.') `
                -Recomendacao $rec `
                -Bruto @('Unidade ' + $midiaPrincipal.Letra + ': ' + $livreTxt + ' livres de ' + (Format-Tamanho $disco.Size))
        } catch {}
    }

    # ------------------------------------------------------- 7. retencao
    $versoes = $destinos[0].Containers
    if ($versoes -eq 0) { $versoes = $destinos[0].Arquivos }
    if ($versoes -ge 3) {
        $verificacoes += New-Verificacao -Id 'retencao' -Titulo 'Versoes disponiveis' -Status 'OK' `
            -Peso 10 -Nota 1.0 `
            -Resumo "Ha $versoes copia(s) guardada(s) no destino." `
            -Detalhes @('Manter varias versoes permite voltar a um ponto anterior quando o problema so e percebido dias depois - o caso do arquivo corrompido que foi copiado por cima do backup bom.')
    } else {
        $verificacoes += New-Verificacao -Id 'retencao' -Titulo 'Versoes disponiveis' -Status 'ALERTA' `
            -Peso 10 -Nota 0.3 `
            -Resumo "Ha apenas $versoes copia(s) no destino." `
            -Detalhes @(
                'Com uma copia unica, se o problema for percebido depois que ela ja foi sobrescrita, nao ha para onde voltar.',
                'Ransomware costuma agir em silencio por dias antes de se revelar.'
            ) `
            -Recomendacao 'Manter no minimo 7 versoes diarias e uma mensal.'
    }
}

# ------------------------------------------- 8. A PROVA: restauracao real

$alvoTeste = $null
if ($destinos.Count -gt 0) {
    $d = $destinos[0]
    $alvoTeste = if ($d.ArquivoRecente -and (Get-TipoContainer -Caminho $d.ArquivoRecente).Verificavel) { $d.ArquivoRecente } else { $d.Caminho }
}

if ($PularRestauracao) {
    $verificacoes += New-Verificacao -Id 'restauracao' -Titulo 'Prova de restauracao' -Status 'ALERTA' `
        -Peso 0 -Nota 0 `
        -Resumo 'O teste de restauracao foi desativado nesta execucao, a pedido.' `
        -Detalhes @('Sem esse teste, este relatorio afirma que existe backup, mas nao que ele volta.') `
        -Recomendacao 'Agendar uma janela para executar o teste de restauracao.'
} elseif (-not $alvoTeste) {
    $verificacoes += New-Verificacao -Id 'restauracao' -Titulo 'Prova de restauracao' -Status 'CRITICO' `
        -Peso 30 -Nota 0.0 `
        -Resumo 'Nao havia backup algum para tentar restaurar.' `
        -Detalhes @('A verificacao mais importante deste diagnostico nao pode ser feita porque nenhuma copia foi encontrada.') `
        -Recomendacao 'Implantar rotina de backup e repetir este diagnostico.'
} else {
    Write-Etapa "Tentando restaurar amostra de: $alvoTeste"
    $teste = Test-RestauracaoAmostra -Caminho $alvoTeste -Amostras $Amostras -OrigemComparacao $Origem

    if (-not $teste.Executado) {
        $verificacoes += New-Verificacao -Id 'restauracao' -Titulo 'Prova de restauracao' -Status 'ALERTA' `
            -Peso 30 -Nota 0.3 `
            -Resumo 'Nao foi possivel provar que este backup restaura.' `
            -Detalhes @(
                [string]$teste.Limitacao,
                'O produto nao afirma que o backup esta bom nem que esta ruim: afirma que nao pode ser verificado por fora do software que o gerou.'
            ) `
            -Recomendacao 'Executar uma restauracao de teste pelo proprio software de backup, com acompanhamento, e registrar o resultado.' `
            -Bruto @('Alvo: ' + $alvoTeste)
    } elseif ($teste.Sucesso) {
        $det = @(
            'Foram restaurados ' + $teste.Testados + ' arquivo(s) para uma pasta temporaria e conferidos um a um.',
            'Todos abriram com o tamanho correto e com a assinatura digital do conteudo (SHA256) intacta.'
        )
        if ($teste.Comparados -gt 0) {
            $det += 'Dos arquivos testados, ' + $teste.Iguais + ' de ' + $teste.Comparados + ' sao identicos, byte a byte, ao arquivo original que esta em producao.'
        }
        $det += 'A pasta temporaria foi apagada ao final. Nada foi alterado no backup.'

        $verificacoes += New-Verificacao -Id 'restauracao' -Titulo 'Prova de restauracao' -Status 'OK' `
            -Peso 30 -Nota 1.0 `
            -Resumo 'O backup foi aberto e uma amostra foi restaurada com sucesso.' `
            -Detalhes $det `
            -Bruto $teste.Detalhes
    } else {
        $verificacoes += New-Verificacao -Id 'restauracao' -Titulo 'Prova de restauracao' -Status 'CRITICO' `
            -Peso 30 -Nota 0.0 `
            -Resumo 'A tentativa de restaurar arquivos deste backup FALHOU.' `
            -Detalhes @(
                'De ' + $teste.Testados + ' arquivo(s) testados, ' + $teste.Falhas + ' nao puderam ser restaurados e ' + $teste.Divergentes + ' voltaram diferentes do que deveriam.',
                'Este e o pior cenario possivel: a rotina roda, o arquivo de backup existe e aparenta estar tudo certo, mas o dado nao volta.',
                'Um backup que nao restaura nao e backup.'
            ) `
            -Recomendacao 'Tratar como se nao houvesse backup: implantar nova rotina com verificacao automatica e testar a restauracao antes de confiar nela.' `
            -Bruto $teste.Detalhes
    }

    # ---------------------------------------- 9. integridade do pacote inteiro
    $integridade = Test-IntegridadeContainer -Caminho $alvoTeste
    if ($integridade.Executado) {
        if ($integridade.Sucesso) {
            $det = @(
                'Foram lidas todas as ' + $integridade.Entradas + ' entradas do pacote, ' + (Format-Tamanho $integridade.BytesLidos) + ' no total, em ' + $integridade.Segundos + ' segundos.'
            )
            if ($integridade.CrcConferido) {
                $det += 'O conteudo de cada arquivo foi conferido contra a assinatura de verificacao gravada no proprio pacote.'
            } else {
                $det += [string]$integridade.Limitacao
            }
            $det += 'A amostra sozinha nao provaria isso: um defeito pode estar justamente nos arquivos que ela nao sorteou.'

            $verificacoes += New-Verificacao -Id 'integridade' -Titulo 'Integridade do pacote inteiro' -Status 'OK' `
                -Peso 20 -Nota 1.0 `
                -Resumo 'O pacote de backup foi lido do inicio ao fim sem nenhum defeito.' `
                -Detalhes $det
        } else {
            $verificacoes += New-Verificacao -Id 'integridade' -Titulo 'Integridade do pacote inteiro' -Status 'CRITICO' `
                -Peso 20 -Nota 0.0 `
                -Resumo 'O pacote de backup contem arquivos danificados.' `
                -Detalhes @(
                    $integridade.Corrompidas.ToString() + ' de ' + $integridade.Entradas + ' arquivos nao puderam ser lidos corretamente.',
                    'Corrupcao silenciosa costuma vir de disco em fim de vida, cabo ou memoria com defeito, ou copia interrompida.',
                    'O restante do pacote pode estar bom, mas nada garante que os arquivos danificados nao sejam justamente os importantes.'
                ) `
                -Recomendacao 'Gerar um backup novo em outra midia e verificar a saude do disco que guarda a copia atual.' `
                -Bruto $integridade.Detalhes
        }
    }
}

# ------------------------------------ 10. o backup guarda tudo o que deveria

if ($Origem -and $alvoTeste) {
    Write-Etapa "Conferindo se o backup cobre $Origem ..."
    $cob = Test-CoberturaBackup -Origem $Origem -Backup $alvoTeste
    if (-not $cob.Executado) {
        $verificacoes += New-Verificacao -Id 'cobertura' -Titulo 'O backup guarda tudo' -Status 'ALERTA' `
            -Peso 0 -Nota 0 `
            -Resumo 'Nao foi possivel comparar o conteudo do backup com a pasta de origem.' `
            -Detalhes @([string]$cob.Limitacao)
    } elseif ($cob.Sucesso) {
        $verificacoes += New-Verificacao -Id 'cobertura' -Titulo 'O backup guarda tudo' -Status 'OK' `
            -Peso 25 -Nota 1.0 `
            -Resumo "O backup contem $($cob.PercentualCoberto)% dos arquivos que estao na pasta protegida." `
            -Detalhes @(
                'Comparados ' + $cob.ArquivosOrigem + ' arquivo(s) da origem com ' + $cob.ArquivosBackup + ' guardado(s) no backup.',
                'A diferenca restante costuma ser arquivo criado depois da ultima execucao.'
            )
    } else {
        $verificacoes += New-Verificacao -Id 'cobertura' -Titulo 'O backup guarda tudo' -Status 'CRITICO' `
            -Peso 25 -Nota 0.0 `
            -Resumo "O backup guarda apenas $($cob.PercentualCoberto)% dos arquivos da pasta protegida." `
            -Detalhes @(
                $cob.FaltandoNoBackup.ToString() + ' de ' + $cob.ArquivosOrigem + ' arquivo(s) da origem NAO estao no backup.',
                'Esta e a falha mais perigosa que existe em backup: a rotina roda, termina com sucesso, o arquivo de backup e gerado - e parte dos dados simplesmente nao entra.',
                'Nenhuma verificacao de integridade pega isso, porque o que esta guardado esta perfeito. So a comparacao com a origem revela o que ficou de fora.'
            ) `
            -Recomendacao 'Revisar o que a rotina de backup inclui. Verificar especialmente pastas ocultas, arquivos em uso e caminhos longos, que sao silenciosamente ignorados por varias ferramentas.' `
            -Bruto (@('Exemplos de arquivos que estao na origem e nao no backup:') + $cob.Exemplos)
    }
}

# --------------------------------------------- 11. copias de sombra (VSS)

if ($sombras.Limitacao) {
    $verificacoes += New-Verificacao -Id 'sombra' -Titulo 'Copias de sombra do Windows' -Status 'INFO' `
        -Peso 0 -Nota 0 `
        -Resumo 'Nao foi possivel verificar as copias de sombra.' `
        -Detalhes @([string]$sombras.Limitacao)
} elseif ($sombras.Copias.Count -gt 0) {
    $verificacoes += New-Verificacao -Id 'sombra' -Titulo 'Copias de sombra do Windows' -Status 'INFO' `
        -Peso 0 -Nota 0 `
        -Resumo "Existem $($sombras.Copias.Count) copia(s) de sombra nesta maquina." `
        -Detalhes @(
            'Copia de sombra resolve o caso mais comum de perda: o arquivo que alguem salvou por cima ou apagou sem querer, recuperado pela aba "Versoes anteriores".',
            'Nao substitui backup: ela mora no mesmo disco e se perde junto com ele.'
        ) `
        -Bruto @($sombras.Copias | ForEach-Object { 'Volume ' + $_.Volume + ' criada em ' + $_.Criada })
} else {
    $verificacoes += New-Verificacao -Id 'sombra' -Titulo 'Copias de sombra do Windows' -Status 'INFO' `
        -Peso 0 -Nota 0 `
        -Resumo 'Nao ha copias de sombra configuradas.' `
        -Detalhes @('Habilitar copias de sombra e barato e resolve sozinho o pedido mais frequente do usuario: "apaguei o arquivo sem querer".') `
        -Recomendacao 'Habilitar Protecao do Sistema nos volumes de dados, como camada complementar ao backup.'
}

# ------------------------------------------------------------ relatorio

$pontuacao = Get-PontuacaoPonderada -Verificacoes $verificacoes
$classificacao = Get-Classificacao -Pontuacao $pontuacao
Write-ResumoConsole -Verificacoes $verificacoes -Pontuacao $pontuacao -Classificacao $classificacao

$alvoRelatorio = if ($destinos.Count -gt 0) { $destinos[0].Caminho } else { $env:COMPUTERNAME }

$html = New-RelatorioHtml -Titulo 'Diagnostico de backup' -Alvo $alvoRelatorio -Empresa $Empresa `
    -Verificacoes $verificacoes -Pontuacao $pontuacao -Classificacao $classificacao `
    -Rodape 'Analise feita com leitura do backup existente. A amostra restaurada foi gravada em pasta temporaria e apagada ao final. Nenhuma configuracao, arquivo de backup ou dado de producao foi alterado.'

$caminho = Save-RelatorioHtml -Html $html -Caminho $SaidaHtml `
    -PastaPadrao (Join-Path $raizSuite 'Relatorios') -Alvo ($Empresa + '-backup')

Write-Host "  Relatorio: $caminho" -ForegroundColor Green
Write-Host ''

if ($AbrirRelatorio) { Start-Process $caminho }

return [pscustomobject]@{
    Produto    = 'Backup'
    Empresa    = $Empresa
    Alvo       = $alvoRelatorio
    Pontuacao  = $pontuacao
    Criticos   = @($verificacoes | Where-Object { $_.Status -eq 'CRITICO' }).Count
    Alertas    = @($verificacoes | Where-Object { $_.Status -eq 'ALERTA' }).Count
    Relatorio  = $caminho
}
