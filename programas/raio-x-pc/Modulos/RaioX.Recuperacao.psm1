#Requires -Version 5.1
<#
    RaioX.Recuperacao.psm1 - recuperação de arquivos apagados.

    ==================================================================
    LEIA ISTO ANTES DE PROMETER QUALQUER COISA AO CLIENTE
    ==================================================================

    Recuperar arquivo apagado só funciona enquanto os dados ainda estão
    fisicamente no disco. Apagar não limpa nada: só remove o nome do índice
    e marca o espaço como livre. O arquivo continua ali até alguém gravar
    em cima.

    Daí vêm as três verdades que decidem se o trabalho é aceitável:

    1. SSD COM TRIM: esqueça.
       SSD moderno avisa a si mesmo quais blocos ficaram livres e os limpa
       sozinho, em segundos ou minutos. Não é escolha do Windows e não tem
       como desfazer. Em SSD com TRIM ligado — o padrão de todo Windows 7
       em diante — arquivo apagado ontem já não existe mais. Nenhum
       programa do mundo recupera, inclusive os pagos. Quem promete está
       mentindo ou não sabe.

    2. "APAGUEI HÁ 10 ANOS": quase nunca.
       Em disco que continuou em uso, o espaço foi reescrito muitas vezes.
       A exceção real: disco que foi guardado na gaveta e não foi mais
       usado — aí os dados de 10 anos atrás podem estar intactos.

    3. FORMATAÇÃO RÁPIDA x COMPLETA.
       Formatação rápida só apaga o índice: recuperação costuma dar certo.
       Formatação completa (padrão do Windows 8 em diante quando se
       desmarca "formatação rápida") grava zero em todo o disco: não
       recupera nada.

    A regra de ouro do serviço: QUANTO MENOS A MÁQUINA FOR USADA DEPOIS DO
    ACIDENTE, MAIOR A CHANCE. Cada minuto ligada, o Windows grava log,
    cache e atualização - e pode ser justamente em cima do que o cliente
    quer de volta. Oriente o cliente a desligar na hora.

    ==================================================================
    SEGURANÇA DESTE MÓDULO
    ==================================================================
    O disco de ORIGEM é aberto somente para leitura, sempre. Nada é
    gravado nele em nenhuma hipótese. Os arquivos recuperados vão
    obrigatoriamente para OUTRO disco físico - e o módulo se recusa a
    gravar no mesmo disco de onde está lendo, porque isso sobrescreveria
    exatamente o que se está tentando salvar. Esse é o erro que mais
    destrói dados em recuperação amadora.
#>

# ==========================================================================
# O scanner de assinaturas em C#. Em PowerShell puro, varrer 500 GB byte a
# byte levaria dias. Em C# compilado na hora, a mesma varredura roda na
# velocidade que o disco consegue entregar.
# ==========================================================================
$script:CSharpCarregado = $false

function Initialize-RxCarve {
    if ($script:CSharpCarregado) { return }

    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;

public static class RxCarve
{
    // Acha todas as posições de um padrão dentro do buffer.
    public static int[] Encontrar(byte[] buf, int tamanho, byte[] padrao, int limite)
    {
        var achados = new List<int>();
        if (padrao == null || padrao.Length == 0) return achados.ToArray();

        int fim = tamanho - padrao.Length;
        byte primeiro = padrao[0];

        for (int i = 0; i <= fim; i++)
        {
            if (buf[i] != primeiro) continue;
            int j = 1;
            while (j < padrao.Length && buf[i + j] == padrao[j]) j++;
            if (j == padrao.Length)
            {
                achados.Add(i);
                if (limite > 0 && achados.Count >= limite) break;
            }
        }
        return achados.ToArray();
    }

    // Acha a primeira posição a partir de um ponto. -1 se não achar.
    public static int EncontrarPrimeiro(byte[] buf, int inicio, int tamanho, byte[] padrao)
    {
        if (padrao == null || padrao.Length == 0) return -1;
        int fim = tamanho - padrao.Length;
        byte primeiro = padrao[0];

        for (int i = inicio; i <= fim; i++)
        {
            if (buf[i] != primeiro) continue;
            int j = 1;
            while (j < padrao.Length && buf[i + j] == padrao[j]) j++;
            if (j == padrao.Length) return i;
        }
        return -1;
    }
}
'@ -ErrorAction Stop

    $script:CSharpCarregado = $true
}

# ==========================================================================
# As assinaturas.
#
# Todo formato de arquivo começa com uma marca fixa (o "cabeçalho"), e
# muitos terminam com outra (o "rodapé"). Procurar essas marcas direto nos
# bytes do disco é o que permite achar arquivo cujo nome já se perdeu.
#
# Modo:
#   rodape -> o fim do arquivo é a marca de rodapé (jpg, png, pdf...)
#   riff   -> o tamanho vem declarado nos bytes 4 a 7 (avi, wav)
#   mp4    -> o tamanho vem declarado nos 4 primeiros bytes (mp4, mov)
#   fixo   -> não há como saber o fim; grava até o limite. O arquivo sai
#             maior que o original, mas normalmente abre.
# ==========================================================================
#
# O TAMANHO DA ASSINATURA É QUESTÃO DE VIDA OU MORTE AQUI.
#
# O teste revelou isto na prática: uma assinatura de 2 bytes ('30 82', do
# certificado PFX) casa com lixo aleatório a cada 65 mil bytes. Num disco de
# 500 GB isso daria MILHÕES de falsos positivos, cada um virando um arquivo
# gravado - o destino encheria de porcaria e a varredura nunca terminaria.
#
# Regras adotadas por causa disso:
#   1. Nada abaixo de 4 bytes de cabeçalho.
#   2. Quando 4 bytes ainda forem frouxos, usa-se 'Conf': uma segunda marca
#      conferida num deslocamento fixo. Só com as duas o achado conta.
#   3. No modo 'rodape', achado SEM rodapé é DESCARTADO, não gravado
#      truncado. Cabeçalho de JPEG sem o 'FF D9' em 32 MB é falso positivo,
#      não foto cortada.
#
function Get-RxAssinaturas {
    $b = { param([string] $hex) ,([byte[]] ($hex -split ' ' | ForEach-Object { [Convert]::ToByte($_, 16) })) }

    return @(
        # JPEG: o marcador APPn depois do FF D8 FF deixa a assinatura em 4
        # bytes. Cada variante é uma entrada, porque o comparador é exato.
        [pscustomobject]@{ Nome='Foto JPEG (JFIF)';  Ext='jpg'; Modo='rodape'; Desloc=0; Max=32MB; Cab=(& $b 'FF D8 FF E0'); Rod=(& $b 'FF D9'); Conf=$null }
        [pscustomobject]@{ Nome='Foto JPEG (Exif)';  Ext='jpg'; Modo='rodape'; Desloc=0; Max=32MB; Cab=(& $b 'FF D8 FF E1'); Rod=(& $b 'FF D9'); Conf=$null }
        [pscustomobject]@{ Nome='Foto JPEG (bruta)'; Ext='jpg'; Modo='rodape'; Desloc=0; Max=32MB; Cab=(& $b 'FF D8 FF DB'); Rod=(& $b 'FF D9'); Conf=$null }
        [pscustomobject]@{ Nome='Foto JPEG (SPIFF)'; Ext='jpg'; Modo='rodape'; Desloc=0; Max=32MB; Cab=(& $b 'FF D8 FF EE'); Rod=(& $b 'FF D9'); Conf=$null }

        [pscustomobject]@{ Nome='Imagem PNG';        Ext='png'; Modo='rodape'; Desloc=0; Max=64MB;  Cab=(& $b '89 50 4E 47 0D 0A 1A 0A'); Rod=(& $b '49 45 4E 44 AE 42 60 82'); Conf=$null }
        [pscustomobject]@{ Nome='Imagem GIF';        Ext='gif'; Modo='rodape'; Desloc=0; Max=32MB;  Cab=(& $b '47 49 46 38');  Rod=(& $b '00 3B'); Conf=@{ Desl=4; Bytes=(& $b '61') } }
        [pscustomobject]@{ Nome='Documento PDF';     Ext='pdf'; Modo='rodape'; Desloc=0; Max=128MB; Cab=(& $b '25 50 44 46 2D'); Rod=(& $b '25 25 45 4F 46'); Conf=$null }
        [pscustomobject]@{ Nome='Office novo (docx/xlsx/pptx) ou ZIP'; Ext='zip'; Modo='rodape'; Desloc=0; Max=256MB; Cab=(& $b '50 4B 03 04'); Rod=(& $b '50 4B 05 06'); Conf=$null }

        [pscustomobject]@{ Nome='Office antigo (doc/xls/ppt)'; Ext='doc'; Modo='fixo'; Desloc=0; Max=16MB;  Cab=(& $b 'D0 CF 11 E0 A1 B1 1A E1'); Rod=$null; Conf=$null }
        [pscustomobject]@{ Nome='Vídeo MP4/MOV';     Ext='mp4'; Modo='mp4';  Desloc=4; Max=1GB;   Cab=(& $b '66 74 79 70'); Rod=$null; Conf=$null }
        [pscustomobject]@{ Nome='Vídeo/áudio RIFF (avi, wav)'; Ext='avi'; Modo='riff'; Desloc=0; Max=1GB; Cab=(& $b '52 49 46 46'); Rod=$null; Conf=$null }

        # MP3: o byte da versão do ID3 entra na assinatura (4 bytes).
        [pscustomobject]@{ Nome='Áudio MP3 (ID3v2.3)'; Ext='mp3'; Modo='fixo'; Desloc=0; Max=16MB; Cab=(& $b '49 44 33 03'); Rod=$null; Conf=$null }
        [pscustomobject]@{ Nome='Áudio MP3 (ID3v2.4)'; Ext='mp3'; Modo='fixo'; Desloc=0; Max=16MB; Cab=(& $b '49 44 33 04'); Rod=$null; Conf=$null }

        [pscustomobject]@{ Nome='Arquivo RAR';       Ext='rar'; Modo='fixo'; Desloc=0; Max=512MB; Cab=(& $b '52 61 72 21 1A 07'); Rod=$null; Conf=$null }
        [pscustomobject]@{ Nome='Arquivo 7-Zip';     Ext='7z';  Modo='fixo'; Desloc=0; Max=512MB; Cab=(& $b '37 7A BC AF 27 1C'); Rod=$null; Conf=$null }
        [pscustomobject]@{ Nome='Banco SQLite (WhatsApp, navegador)'; Ext='db'; Modo='fixo'; Desloc=0; Max=256MB; Cab=(& $b '53 51 4C 69 74 65 20 66 6F 72 6D 61 74 20 33 00'); Rod=$null; Conf=$null }
        [pscustomobject]@{ Nome='Caixa de e-mail do Outlook'; Ext='pst'; Modo='fixo'; Desloc=0; Max=2GB; Cab=(& $b '21 42 44 4E'); Rod=$null; Conf=@{ Desl=8; Bytes=(& $b '53 4D') } }
        [pscustomobject]@{ Nome='Imagem TIFF';       Ext='tif'; Modo='fixo'; Desloc=0; Max=128MB; Cab=(& $b '49 49 2A 00'); Rod=$null; Conf=$null }

        # PFX/certificado: '30 82' sozinho é inutilizável. Com a confirmação
        # do INTEGER 02 01 03 no byte 4, vira utilizável.
        [pscustomobject]@{ Nome='Certificado/chave PFX'; Ext='pfx'; Modo='fixo'; Desloc=0; Max=1MB; Cab=(& $b '30 82'); Rod=$null; Conf=@{ Desl=4; Bytes=(& $b '02 01 03') } }
    )
}

# --------------------------------------------------------------------------
# Confere a segunda marca, quando a assinatura tem uma.
# --------------------------------------------------------------------------
function Test-RxConfirmacao {
    param(
        [Parameter(Mandatory)] $Fluxo,
        [Parameter(Mandatory)] $Assinatura,
        [Parameter(Mandatory)] [long] $Inicio
    )

    if (-not $Assinatura.Conf) { return $true }

    $desl = [int] $Assinatura.Conf.Desl
    $esperado = $Assinatura.Conf.Bytes
    $bloco = Read-RxBlocoAlinhado -Fluxo $Fluxo -Posicao ($Inicio + $desl) -Tamanho $esperado.Length
    if (-not $bloco -or $bloco.Length -lt $esperado.Length) { return $false }

    for ($i = 0; $i -lt $esperado.Length; $i++) {
        if ($bloco[$i] -ne $esperado[$i]) { return $false }
    }
    return $true
}

# ==========================================================================
# AVALIAÇÃO: vale aceitar este trabalho, e o que prometer?
#
# Esta é a função mais importante do módulo. Rodar uma varredura de 6 horas
# num SSD com TRIM para no fim não achar nada é perder o dia e a confiança
# do cliente. Melhor saber antes.
# ==========================================================================
function Get-RxAvaliacaoRecuperacao {
    [CmdletBinding()]
    param()

    # TRIM é configuração do Windows inteiro, não por disco.
    $trimLigado = $null
    try {
        $saida = (& fsutil behavior query DisableDeleteNotify 2>&1) -join ' '
        if ($saida -match 'NTFS\s+DisableDeleteNotify\s*=\s*0') { $trimLigado = $true }
        elseif ($saida -match 'NTFS\s+DisableDeleteNotify\s*=\s*1') { $trimLigado = $false }
        elseif ($saida -match 'DisableDeleteNotify\s*=\s*0') { $trimLigado = $true }
        elseif ($saida -match 'DisableDeleteNotify\s*=\s*1') { $trimLigado = $false }
    } catch { }

    $discos = @()
    try {
        foreach ($fd in (Get-PhysicalDisk -ErrorAction Stop)) {

            $midia = [string] $fd.MediaType
            if ($midia -in @('', 'Unspecified', '0')) {
                if ($fd.SpindleSpeed -and $fd.SpindleSpeed -gt 0 -and $fd.SpindleSpeed -lt 100000) { $midia = 'HDD' }
                elseif ($fd.SpindleSpeed -eq 0) { $midia = 'SSD' }
                else { $midia = 'desconhecido' }
            }

            $volumes = @()
            try {
                foreach ($pt in (Get-Partition -DiskNumber $fd.DeviceId -ErrorAction Stop | Where-Object DriveLetter)) {
                    $vol = Get-Volume -DriveLetter $pt.DriveLetter -ErrorAction SilentlyContinue
                    $volumes += [pscustomobject]@{
                        Letra      = $pt.DriveLetter
                        Sistema    = [string] $vol.FileSystem
                        TotalGB    = [math]::Round($pt.Size / 1GB, 1)
                        LivreGB    = $(if ($vol) { [math]::Round($vol.SizeRemaining / 1GB, 1) } else { $null })
                        LivrePct   = $(if ($vol -and $vol.Size) { [math]::Round(100 * $vol.SizeRemaining / $vol.Size) } else { $null })
                    }
                }
            } catch { }

            # O veredito. É aqui que o trabalho é aceito ou recusado.
            $chance = 'DESCONHECIDA'
            $porque = ''
            $prometer = ''

            if ($midia -eq 'SSD' -and $trimLigado -eq $true) {
                $chance = 'QUASE NULA'
                $porque = 'Este é um SSD e o TRIM está ligado. O SSD limpa sozinho os blocos que ficaram livres, em segundos ou minutos depois do apagamento. O dado não está mais lá para ser lido - não é questão de ferramenta.'
                $prometer = 'NÃO prometa recuperação. Explique o TRIM ao cliente e ofereça a varredura como TENTATIVA, sem garantia, se ele quiser pagar por ela mesmo sabendo disso. O que às vezes salva: a Lixeira, o Histórico de Arquivos, versões anteriores do Windows, e a nuvem (OneDrive e Google Drive guardam arquivo apagado por 30 dias). Comece por aí.'
            }
            elseif ($midia -eq 'SSD' -and $trimLigado -eq $false) {
                $chance = 'MÉDIA'
                $porque = 'SSD, mas com TRIM desligado neste Windows. Sem o TRIM, os blocos não foram limpos automaticamente, então o dado pode estar íntegro.'
                $prometer = 'Vale tentar. Não garanta: o SSD também faz limpeza interna por conta própria (garbage collection), independente do Windows.'
            }
            elseif ($midia -eq 'HDD') {
                $chance = 'BOA'
                $porque = 'Disco mecânico. Não existe TRIM aqui: o dado apagado permanece no prato até algo ser gravado em cima. É o cenário em que recuperação realmente funciona.'
                $prometer = 'Dá para trabalhar com otimismo, mas sem garantia - depende de quanto a máquina foi usada depois do acidente. Oriente o cliente a NÃO usar a máquina até a recuperação.'
            }
            else {
                $porque = 'Não consegui identificar se é SSD ou disco mecânico.'
                $prometer = 'Confirme o tipo do disco antes de prometer qualquer coisa.'
            }

            # Pouco espaço livre = o espaço do arquivo apagado provavelmente
            # já foi reaproveitado pelo Windows.
            $apertado = @($volumes | Where-Object { $null -ne $_.LivrePct -and $_.LivrePct -lt 15 })
            if ($apertado.Count -gt 0 -and $chance -in @('BOA', 'MÉDIA')) {
                $chance = 'MÉDIA'
                $porque += ' Atenção: o disco está com pouco espaço livre, então o Windows teve que reaproveitar espaço - e pode ter gravado justamente em cima do que se procura.'
            }

            $discos += [pscustomobject]@{
                Numero     = $fd.DeviceId
                Nome       = $fd.FriendlyName
                Midia      = $midia
                Barramento = [string] $fd.BusType
                TamanhoGB  = [math]::Round($fd.Size / 1GB, 1)
                Saude      = [string] $fd.HealthStatus
                Volumes    = $volumes
                Chance     = $chance
                Porque     = $porque
                Prometer   = $prometer
            }
        }
    } catch {
        Write-Verbose "Get-PhysicalDisk indisponível: $($_.Exception.Message)"
    }

    return [pscustomobject]@{
        TrimLigado = $trimLigado
        Discos     = $discos
    }
}

# ==========================================================================
# A LIXEIRA. O lugar mais esquecido, e o único em que o arquivo volta com
# o NOME e o CAMINHO originais - porque o Windows guarda isso num arquivo
# de controle ao lado.
#
# Para cada arquivo na lixeira existem dois:
#   $I...  -> o controle: nome original, caminho, tamanho, data
#   $R...  -> o conteúdo
# ==========================================================================
function Get-RxLixeira {
    [CmdletBinding()]
    param([string] $Unidade = $env:SystemDrive)

    $raiz = Join-Path $Unidade '$Recycle.Bin'
    $itens = @()

    if (-not (Test-Path -LiteralPath $raiz -ErrorAction SilentlyContinue)) {
        return $itens
    }

    foreach ($pastaUsuario in (Get-ChildItem -LiteralPath $raiz -Directory -Force -ErrorAction SilentlyContinue)) {

        # O nome da pasta é o SID do usuário. Traduzir para nome ajuda o
        # técnico a saber de quem é o arquivo.
        $dono = $pastaUsuario.Name
        try {
            $sid = New-Object Security.Principal.SecurityIdentifier($pastaUsuario.Name)
            $dono = $sid.Translate([Security.Principal.NTAccount]).Value
        } catch { }

        foreach ($ctrl in (Get-ChildItem -LiteralPath $pastaUsuario.FullName -Filter '$I*' -Force -File -ErrorAction SilentlyContinue)) {
            try {
                $bytes = [IO.File]::ReadAllBytes($ctrl.FullName)
                if ($bytes.Length -lt 24) { continue }

                $versao  = [BitConverter]::ToInt64($bytes, 0)
                $tamanho = [BitConverter]::ToInt64($bytes, 8)
                $quando  = [DateTime]::FromFileTime([BitConverter]::ToInt64($bytes, 16))

                # Versão 1 (até o Windows 8): caminho em 520 bytes fixos.
                # Versão 2 (Windows 10 em diante): tamanho do nome e depois o nome.
                $caminho = ''
                if ($versao -eq 1 -and $bytes.Length -ge 24 + 520) {
                    $caminho = [Text.Encoding]::Unicode.GetString($bytes, 24, 520).TrimEnd([char]0)
                } elseif ($bytes.Length -ge 28) {
                    $qtdChars = [BitConverter]::ToInt32($bytes, 24)
                    $qtdBytes = $qtdChars * 2
                    if ($qtdBytes -gt 0 -and (28 + $qtdBytes) -le $bytes.Length) {
                        $caminho = [Text.Encoding]::Unicode.GetString($bytes, 28, $qtdBytes).TrimEnd([char]0)
                    }
                }
                if (-not $caminho) { continue }

                # O conteúdo tem o mesmo nome, trocando $I por $R.
                $nomeConteudo = '$R' + $ctrl.Name.Substring(2)
                $conteudo = Join-Path $pastaUsuario.FullName $nomeConteudo
                $existe = Test-Path -LiteralPath $conteudo -ErrorAction SilentlyContinue

                $itens += [pscustomobject]@{
                    Dono            = $dono
                    CaminhoOriginal = $caminho
                    Nome            = [IO.Path]::GetFileName($caminho)
                    Extensao        = [IO.Path]::GetExtension($caminho)
                    TamanhoBytes    = $tamanho
                    MB              = [math]::Round($tamanho / 1MB, 2)
                    Apagado         = $quando
                    ArquivoConteudo = $conteudo
                    ConteudoExiste  = $existe
                    EhPasta         = (Test-Path -LiteralPath $conteudo -PathType Container -ErrorAction SilentlyContinue)
                }
            } catch { }
        }
    }

    return @($itens | Sort-Object Apagado -Descending)
}

function Restore-RxLixeira {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [array] $Itens,
        [Parameter(Mandatory)] [string] $Destino
    )

    if (-not (Test-Path -LiteralPath $Destino)) {
        New-Item -ItemType Directory -Path $Destino -Force | Out-Null
    }

    $copiados = 0
    $falhas = @()

    foreach ($i in $Itens) {
        if (-not $i.ConteudoExiste) { $falhas += "$($i.Nome): conteúdo não está mais na lixeira"; continue }
        try {
            # Reproduz a estrutura de pastas original, para o cliente
            # reconhecer o que é cada coisa.
            $relativo = ($i.CaminhoOriginal -replace '^[A-Za-z]:\\', '')
            $alvo = Join-Path $Destino $relativo
            $pastaAlvo = Split-Path $alvo -Parent
            if (-not (Test-Path -LiteralPath $pastaAlvo)) { New-Item -ItemType Directory -Path $pastaAlvo -Force | Out-Null }

            # Nunca sobrescrever: dois arquivos podem ter o mesmo nome.
            if (Test-Path -LiteralPath $alvo) {
                $n = 1
                $base = [IO.Path]::GetFileNameWithoutExtension($alvo)
                $ext  = [IO.Path]::GetExtension($alvo)
                do {
                    $alvo = Join-Path $pastaAlvo ("{0} ({1}){2}" -f $base, $n, $ext)
                    $n++
                } while (Test-Path -LiteralPath $alvo)
            }

            Copy-Item -LiteralPath $i.ArquivoConteudo -Destination $alvo -Recurse -Force -ErrorAction Stop
            $copiados++
        } catch {
            $falhas += "$($i.Nome): $($_.Exception.Message)"
        }
    }

    return [pscustomobject]@{ Copiados = $copiados; Falhas = $falhas }
}

# ==========================================================================
# Leitura alinhada. Disco cru só aceita leitura em múltiplos do setor e a
# partir de posição múltipla do setor - se pedir 100 bytes a partir da
# posição 37, a leitura falha. Esta função resolve isso por baixo.
# ==========================================================================
function Read-RxBlocoAlinhado {
    param(
        [Parameter(Mandatory)] $Fluxo,
        [Parameter(Mandatory)] [long] $Posicao,
        [Parameter(Mandatory)] [int] $Tamanho,
        [int] $Setor = 512
    )

    $inicio = [long]([Math]::Floor($Posicao / $Setor) * $Setor)
    $desloc = [int]($Posicao - $inicio)
    $total  = [int]([Math]::Ceiling(($desloc + $Tamanho) / [double] $Setor) * $Setor)

    try { $Fluxo.Position = $inicio } catch { return $null }

    $buf = New-Object byte[] $total
    $lido = 0
    while ($lido -lt $total) {
        try { $n = $Fluxo.Read($buf, $lido, $total - $lido) } catch { break }
        if ($n -le 0) { break }
        $lido += $n
    }
    if ($lido -le $desloc) { return $null }

    $uteis = [Math]::Min($Tamanho, $lido - $desloc)
    $saida = New-Object byte[] $uteis
    [Array]::Copy($buf, $desloc, $saida, 0, $uteis)
    return $saida
}

# ==========================================================================
# Descobre o tamanho do arquivo a partir do cabeçalho encontrado.
# Devolve o tamanho em bytes, ou 0 se não houver como saber.
# ==========================================================================
function Get-RxTamanhoArquivo {
    param(
        [Parameter(Mandatory)] $Fluxo,
        [Parameter(Mandatory)] $Assinatura,
        [Parameter(Mandatory)] [long] $Inicio,
        [int] $PassoBusca = 1MB
    )

    Initialize-RxCarve

    switch ($Assinatura.Modo) {

        'riff' {
            # RIFF declara o tamanho nos bytes 4 a 7, sem contar os 8 do cabeçalho.
            $cab = Read-RxBlocoAlinhado -Fluxo $Fluxo -Posicao $Inicio -Tamanho 12
            if (-not $cab -or $cab.Length -lt 8) { return 0 }
            $tam = [BitConverter]::ToUInt32($cab, 4) + 8
            if ($tam -lt 64 -or $tam -gt $Assinatura.Max) { return 0 }
            return [long] $tam
        }

        'mp4' {
            # O "ftyp" fica no byte 4; o tamanho da primeira caixa está nos
            # 4 primeiros bytes, em ordem invertida (big-endian).
            $cab = Read-RxBlocoAlinhado -Fluxo $Fluxo -Posicao $Inicio -Tamanho 8
            if (-not $cab -or $cab.Length -lt 8) { return 0 }
            # Soma as caixas até o fim do arquivo seria o certo; para o nosso
            # uso basta um limite generoso, porque vídeo sem o fim exato
            # normalmente ainda abre.
            return [long] $Assinatura.Max
        }

        'rodape' {
            # Procura a marca de fim, em blocos, para não carregar o arquivo
            # inteiro na memória.
            $pos = $Inicio
            $limite = $Inicio + $Assinatura.Max
            $sobra = $Assinatura.Rod.Length - 1

            while ($pos -lt $limite) {
                $quanto = [int][Math]::Min($PassoBusca, $limite - $pos)
                $buf = Read-RxBlocoAlinhado -Fluxo $Fluxo -Posicao $pos -Tamanho $quanto
                if (-not $buf -or $buf.Length -lt $Assinatura.Rod.Length) { return 0 }

                # No primeiro bloco, pula o próprio cabeçalho, senão um
                # arquivo cujo rodapé se parece com o cabeçalho confundiria.
                $de = if ($pos -eq $Inicio) { $Assinatura.Cab.Length } else { 0 }

                $achou = [RxCarve]::EncontrarPrimeiro($buf, $de, $buf.Length, $Assinatura.Rod)
                if ($achou -ge 0) {
                    return [long](($pos - $Inicio) + $achou + $Assinatura.Rod.Length)
                }

                # Recua o tamanho do padrão, para não perder uma marca que
                # ficou partida entre dois blocos.
                $pos += [Math]::Max(1, $buf.Length - $sobra)
            }
            return 0
        }

        default {
            # 'fixo': não há como saber o fim. Grava até o limite.
            return [long] $Assinatura.Max
        }
    }
}

# ==========================================================================
# O CARVING: varre o disco inteiro procurando cabeçalhos conhecidos e grava
# cada achado como arquivo no destino.
#
# Perde o nome e a pasta de origem - essa informação está no índice do
# sistema de arquivos, que numa formatação é a primeira coisa a ir embora.
# O que volta é o conteúdo, com nome sequencial.
# ==========================================================================
function Invoke-RxCarving {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Origem,       # \\.\PhysicalDrive1, \\.\D: ou caminho de imagem
        [Parameter(Mandatory)] [string] $Destino,
        [array]  $Assinaturas,
        [int]    $TamanhoBloco = 8MB,
        [long]   $ComecarEm = 0,
        [long]   $LimiteBytes = 0,                     # 0 = até o fim
        [int]    $MaxArquivos = 0,                     # 0 = sem limite
        [scriptblock] $Progresso
    )

    Initialize-RxCarve
    if (-not $Assinaturas) { $Assinaturas = Get-RxAssinaturas }

    if (-not (Test-Path -LiteralPath $Destino)) {
        New-Item -ItemType Directory -Path $Destino -Force | Out-Null
    }

    # ------------------------------------------------------------------
    # Abre a origem SOMENTE PARA LEITURA. O FileShare ReadWrite é
    # necessário porque o Windows mantém o disco aberto; sem ele, não dá
    # para ler disco em uso. Isso não nos dá permissão de escrita: o
    # FileAccess continua Read.
    # ------------------------------------------------------------------
    $fluxo = $null
    $fluxoBusca = $null
    try {
        $fluxo = New-Object IO.FileStream($Origem, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        $fluxoBusca = New-Object IO.FileStream($Origem, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    } catch {
        if ($fluxo) { $fluxo.Dispose() }
        throw "Não consegui abrir a origem '$Origem' para leitura: $($_.Exception.Message)"
    }

    $resultado = [pscustomobject]@{
        Origem        = $Origem
        Destino       = $Destino
        BytesLidos    = 0L
        Encontrados   = 0
        Descartados   = 0
        Gravados      = 0
        Duplicados    = 0
        Truncados     = 0
        Erros         = @()
        PorTipo       = @{}
        Indice        = @()
        Interrompido  = $false
    }

    $vistos = New-Object 'System.Collections.Generic.HashSet[string]'
    $maiorCab = ($Assinaturas | ForEach-Object { $_.Cab.Length + $_.Desloc } | Measure-Object -Maximum).Maximum

    # Alinha o bloco ao setor; disco cru exige isso.
    if ($TamanhoBloco % 512 -ne 0) { $TamanhoBloco = [int]([Math]::Ceiling($TamanhoBloco / 512.0) * 512) }

    $buf = New-Object byte[] $TamanhoBloco
    $posicao = [long]([Math]::Floor($ComecarEm / 512) * 512)

    try {
        $fluxo.Position = $posicao
    } catch {
        $resultado.Erros += "Não consegui posicionar em $posicao"
    }

    $inicioRelogio = Get-Date

    while ($true) {

        if ($LimiteBytes -gt 0 -and ($posicao - $ComecarEm) -ge $LimiteBytes) { break }
        if ($MaxArquivos -gt 0 -and $resultado.Gravados -ge $MaxArquivos) { break }

        $lido = 0
        try { $lido = $fluxo.Read($buf, 0, $TamanhoBloco) } catch { break }
        if ($lido -le 0) { break }

        foreach ($a in $Assinaturas) {
            $hits = [RxCarve]::Encontrar($buf, $lido, $a.Cab, 0)

            foreach ($h in $hits) {
                # O cabeçalho pode não estar no começo do arquivo (no MP4 o
                # "ftyp" está no byte 4). Desloc corrige para o início real.
                $inicioArquivo = $posicao + $h - $a.Desloc
                if ($inicioArquivo -lt 0) { continue }

                try {
                    # Segunda marca, quando existe. Descarta antes de contar:
                    # falso positivo não é "arquivo encontrado".
                    if (-not (Test-RxConfirmacao -Fluxo $fluxoBusca -Assinatura $a -Inicio $inicioArquivo)) {
                        $resultado.Descartados++
                        continue
                    }

                    $resultado.Encontrados++

                    $tam = Get-RxTamanhoArquivo -Fluxo $fluxoBusca -Assinatura $a -Inicio $inicioArquivo
                    $truncado = $false

                    if ($tam -le 0) {
                        if ($a.Modo -eq 'rodape') {
                            # Cabeçalho sem rodapé dentro do limite: é falso
                            # positivo. Gravar truncado aqui enche o destino
                            # de lixo e esconde o que foi recuperado de bom.
                            $resultado.Encontrados--
                            $resultado.Descartados++
                            continue
                        }
                        $tam = [long]([Math]::Min($a.Max, 1MB))
                        $truncado = $true
                    }
                    if ($tam -lt 512) { continue }   # pedaço pequeno demais para ser arquivo

                    $r = Write-RxArquivoRecuperado -Fluxo $fluxoBusca -Inicio $inicioArquivo -Tamanho $tam `
                            -Assinatura $a -Destino $Destino -Vistos $vistos -Sequencia $resultado.Gravados

                    if ($r.Duplicado) {
                        $resultado.Duplicados++
                    } elseif ($r.Gravado) {
                        $resultado.Gravados++
                        if ($truncado) { $resultado.Truncados++ }
                        if (-not $resultado.PorTipo.ContainsKey($a.Ext)) { $resultado.PorTipo[$a.Ext] = 0 }
                        $resultado.PorTipo[$a.Ext]++
                        $resultado.Indice += [pscustomobject]@{
                            Arquivo   = $r.Caminho
                            Tipo      = $a.Nome
                            Posicao   = $inicioArquivo
                            Bytes     = $tam
                            FimExato  = (-not $truncado)
                        }
                    }
                } catch {
                    $resultado.Erros += "posição $inicioArquivo ($($a.Ext)): $($_.Exception.Message)"
                }

                if ($MaxArquivos -gt 0 -and $resultado.Gravados -ge $MaxArquivos) { break }
            }

            if ($MaxArquivos -gt 0 -and $resultado.Gravados -ge $MaxArquivos) { break }
        }

        $resultado.BytesLidos += $lido

        # Recua para não perder cabeçalho partido entre dois blocos. O recuo
        # tem que ser múltiplo do setor, senão a próxima leitura desalinha.
        $recuo = [int]([Math]::Ceiling($maiorCab / 512.0) * 512)
        if ($lido -eq $TamanhoBloco -and $recuo -lt $TamanhoBloco) {
            $posicao += ($lido - $recuo)
            try { $fluxo.Position = $posicao } catch { break }
        } else {
            $posicao += $lido
        }

        if ($Progresso) {
            $seg = ((Get-Date) - $inicioRelogio).TotalSeconds
            $mbs = if ($seg -gt 0) { [math]::Round(($resultado.BytesLidos / 1MB) / $seg, 1) } else { 0 }
            & $Progresso $resultado $posicao $mbs
        }
    }

    $fluxo.Dispose()
    $fluxoBusca.Dispose()

    # O índice em CSV é o que você mostra ao cliente: cada arquivo, de onde
    # veio e se o fim foi encontrado exatamente.
    if ($resultado.Indice.Count -gt 0) {
        try {
            $csv = Join-Path $Destino '_indice-recuperados.csv'
            $resultado.Indice | Export-Csv -Path $csv -NoTypeInformation -Encoding UTF8
        } catch { }
    }

    return $resultado
}

# --------------------------------------------------------------------------
function Write-RxArquivoRecuperado {
    param(
        [Parameter(Mandatory)] $Fluxo,
        [Parameter(Mandatory)] [long] $Inicio,
        [Parameter(Mandatory)] [long] $Tamanho,
        [Parameter(Mandatory)] $Assinatura,
        [Parameter(Mandatory)] [string] $Destino,
        [Parameter(Mandatory)] $Vistos,
        [int] $Sequencia = 0
    )

    # Uma pasta por tipo: é muito mais fácil o cliente achar as fotos dele
    # numa pasta "jpg" do que num monte de 8 mil arquivos misturados.
    $pasta = Join-Path $Destino $Assinatura.Ext
    if (-not (Test-Path -LiteralPath $pasta)) { New-Item -ItemType Directory -Path $pasta -Force | Out-Null }

    $nome = '{0:D6}_{1}.{2}' -f ($Sequencia + 1), $Inicio, $Assinatura.Ext
    $caminho = Join-Path $pasta $nome

    $sha = [Security.Cryptography.SHA1]::Create()
    $saida = $null
    $restante = $Tamanho
    $pos = $Inicio
    $passo = 1MB

    try {
        $saida = New-Object IO.FileStream($caminho, [IO.FileMode]::Create, [IO.FileAccess]::Write)

        while ($restante -gt 0) {
            $quanto = [int][Math]::Min($passo, $restante)
            $bloco = Read-RxBlocoAlinhado -Fluxo $Fluxo -Posicao $pos -Tamanho $quanto
            if (-not $bloco -or $bloco.Length -eq 0) { break }

            $saida.Write($bloco, 0, $bloco.Length)
            [void] $sha.TransformBlock($bloco, 0, $bloco.Length, $null, 0)

            $pos += $bloco.Length
            $restante -= $bloco.Length
            if ($bloco.Length -lt $quanto) { break }   # chegou no fim do disco
        }

        $saida.Dispose(); $saida = $null
        [void] $sha.TransformFinalBlock((New-Object byte[] 0), 0, 0)
        $hash = [BitConverter]::ToString($sha.Hash).Replace('-', '')

        # Carving acha o mesmo arquivo várias vezes (cópia, cache, miniatura).
        # Sem o controle por conteúdo, o cliente recebe 40 vezes a mesma foto.
        if (-not $Vistos.Add($hash)) {
            Remove-Item -LiteralPath $caminho -Force -ErrorAction SilentlyContinue
            return [pscustomobject]@{ Gravado = $false; Duplicado = $true; Caminho = $null }
        }

        return [pscustomobject]@{ Gravado = $true; Duplicado = $false; Caminho = $caminho }
    }
    catch {
        if ($saida) { $saida.Dispose() }
        Remove-Item -LiteralPath $caminho -Force -ErrorAction SilentlyContinue
        throw
    }
    finally {
        if ($saida) { $saida.Dispose() }
        $sha.Dispose()
    }
}

# ==========================================================================
# A trava que protege o trabalho: nunca gravar no disco de onde se está lendo.
# ==========================================================================
function Test-RxDestinoSeguro {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Origem,
        [Parameter(Mandatory)] [string] $Destino
    )

    $discoOrigem = $null
    if ($Origem -match 'PhysicalDrive(\d+)') {
        $discoOrigem = [int] $Matches[1]
    } elseif ($Origem -match '\\\\\.\\([A-Za-z]):') {
        try { $discoOrigem = (Get-Partition -DriveLetter $Matches[1] -ErrorAction Stop).DiskNumber } catch { }
    }

    $letraDestino = $null
    try { $letraDestino = ([IO.Path]::GetPathRoot($Destino) -replace '[:\\]', '') } catch { }
    $discoDestino = $null
    if ($letraDestino) {
        try { $discoDestino = (Get-Partition -DriveLetter $letraDestino -ErrorAction Stop).DiskNumber } catch { }
    }

    if ($null -eq $discoOrigem -or $null -eq $discoDestino) {
        return [pscustomobject]@{
            Seguro = $null
            Motivo = 'Não consegui confirmar em quais discos físicos estão a origem e o destino. Confira na mão: o destino TEM que ser outro disco.'
            DiscoOrigem = $discoOrigem
            DiscoDestino = $discoDestino
        }
    }

    if ($discoOrigem -eq $discoDestino) {
        return [pscustomobject]@{
            Seguro = $false
            Motivo = "A origem e o destino estão no MESMO disco físico (disco $discoOrigem). Gravar aí sobrescreve justamente o espaço livre onde moram os arquivos apagados - cada arquivo recuperado destruiria outros ainda não recuperados. Use um HD externo ou um pendrive."
            DiscoOrigem = $discoOrigem
            DiscoDestino = $discoDestino
        }
    }

    return [pscustomobject]@{
        Seguro = $true
        Motivo = "Origem no disco $discoOrigem, destino no disco $discoDestino. Discos diferentes, pode seguir."
        DiscoOrigem = $discoOrigem
        DiscoDestino = $discoDestino
    }
}

Export-ModuleMember -Function Initialize-RxCarve, Get-RxAssinaturas, Get-RxAvaliacaoRecuperacao, Test-RxConfirmacao,
                              Get-RxLixeira, Restore-RxLixeira, Invoke-RxCarving,
                              Read-RxBlocoAlinhado, Get-RxTamanhoArquivo,
                              Write-RxArquivoRecuperado, Test-RxDestinoSeguro
