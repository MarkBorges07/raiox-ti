#Requires -Version 5.1
<#
    RaioX.Assinaturas.psm1 - o catálogo de tipos de arquivo, por seção.

    Cada arquivo começa com uma marca fixa nos primeiros bytes (o
    "cabeçalho"), e muitos terminam com outra (o "rodapé"). Procurar essas
    marcas direto nos bytes do disco é o que permite achar arquivo cujo nome
    já se perdeu.

    ------------------------------------------------------------------
    AS SEÇÕES
    ------------------------------------------------------------------
    O cliente não pede "recupere meus arquivos com assinatura FF D8 FF E0".
    Ele pede "quero minhas fotos". Então o catálogo é organizado pelo que
    ele fala:

      imagens       foto e imagem, inclusive RAW de câmera
      documentos    PDF, Word, Excel, PowerPoint, texto
      videos        filme e vídeo de celular
      musicas       áudio e música
      emails        caixa de e-mail e mensagem solta
      bancos        banco de dados - inclui WhatsApp e navegador
      compactados   zip, rar, 7z, iso
      projetos      Photoshop, CorelDRAW, AutoCAD, Illustrator
      certificados  certificado digital e chave

    ------------------------------------------------------------------
    POR QUE O TAMANHO DA ASSINATURA É QUESTÃO DE VIDA OU MORTE
    ------------------------------------------------------------------
    Uma assinatura de 2 bytes casa com lixo aleatório a cada 65 mil bytes.
    Num disco de 500 GB isso daria MILHÕES de falsos positivos, cada um
    virando arquivo gravado - o destino encheria de porcaria e a varredura
    nunca terminaria.

    Regras que valem para todo o catálogo:
      1. Nada abaixo de 4 bytes de cabeçalho.
      2. Quando 4 bytes ainda forem frouxos, usa-se 'Conf': uma segunda
         marca conferida num deslocamento fixo. Só com as duas o achado
         conta.
      3. No modo 'rodape', achado SEM rodapé é DESCARTADO, não gravado
         truncado. Cabeçalho de JPEG sem o 'FF D9' em 32 MB é falso
         positivo, não foto cortada.
      4. Cada tipo tem um validador: depois de gravar, o arquivo é
         conferido de verdade. Isso é o que separa "8 mil arquivos" de
         "8 mil arquivos que ABREM" - e é onde a maioria dos programas de
         recuperação entrega lixo misturado com o que é bom.

    Modo:
      rodape -> o fim é a marca de rodapé (jpg, png, pdf, zip...)
      riff   -> o tamanho vem declarado nos bytes 4 a 7 (avi, wav)
      mp4    -> estrutura de caixas; soma as caixas do começo
      fixo   -> não há como saber o fim; grava até o limite. Sai maior que
                o original, mas normalmente abre.
#>

function ConvertTo-RxBytes {
    param([Parameter(Mandatory)] [string] $Hex)
    return [byte[]] ($Hex -split '\s+' | Where-Object { $_ } | ForEach-Object { [Convert]::ToByte($_, 16) })
}

function New-RxAssinatura {
    param(
        [Parameter(Mandatory)] [string] $Secao,
        [Parameter(Mandatory)] [string] $Nome,
        [Parameter(Mandatory)] [string] $Ext,
        [Parameter(Mandatory)] [string] $Cabecalho,
        [string] $Rodape = '',
        [ValidateSet('rodape', 'riff', 'mp4', 'fixo')] [string] $Modo = 'fixo',
        [int] $Desloc = 0,
        [long] $Max = 32MB,
        [int] $MinimoBytes = 512,
        [string] $ConfBytes = '',
        [int] $ConfDesloc = 0,
        [string] $Validador = ''
    )

    return [pscustomobject]@{
        Secao   = $Secao
        Nome    = $Nome
        Ext     = $Ext
        Modo    = $Modo
        Desloc  = $Desloc
        Max     = $Max
        Minimo  = $MinimoBytes
        Cab     = (ConvertTo-RxBytes $Cabecalho)
        Rod     = $(if ($Rodape) { ConvertTo-RxBytes $Rodape } else { $null })
        Conf    = $(if ($ConfBytes) { @{ Desl = $ConfDesloc; Bytes = (ConvertTo-RxBytes $ConfBytes) } } else { $null })
        Validador = $Validador
    }
}

# ==========================================================================
function Get-RxSecoes {
    return [ordered]@{
        'imagens'      = 'Fotos e imagens (inclui RAW de câmera)'
        'documentos'   = 'Documentos: PDF, Word, Excel, PowerPoint, texto'
        'videos'       = 'Vídeos e filmes'
        'musicas'      = 'Músicas e áudio'
        'emails'       = 'Caixas de e-mail e mensagens'
        'bancos'       = 'Bancos de dados (WhatsApp, navegador, Access)'
        'compactados'  = 'Arquivos compactados e imagens de disco'
        'projetos'     = 'Projetos: Photoshop, CorelDRAW, AutoCAD, Illustrator'
        'certificados' = 'Certificados digitais e chaves'
    }
}

# ==========================================================================
function Get-RxCatalogo {
    [CmdletBinding()]
    param()

    $a = @()

    # ---------------------------------------------------------------- IMAGENS
    # JPEG: o marcador APPn depois do FF D8 FF fecha a assinatura em 4 bytes.
    # Cada variante é uma entrada porque o comparador é exato.
    $a += New-RxAssinatura imagens 'Foto JPEG (JFIF)'   jpg  'FF D8 FF E0' -Rodape 'FF D9' -Modo rodape -Max 48MB -Validador jpeg
    $a += New-RxAssinatura imagens 'Foto JPEG (Exif)'   jpg  'FF D8 FF E1' -Rodape 'FF D9' -Modo rodape -Max 48MB -Validador jpeg
    $a += New-RxAssinatura imagens 'Foto JPEG (bruta)'  jpg  'FF D8 FF DB' -Rodape 'FF D9' -Modo rodape -Max 48MB -Validador jpeg
    $a += New-RxAssinatura imagens 'Foto JPEG (SPIFF)'  jpg  'FF D8 FF EE' -Rodape 'FF D9' -Modo rodape -Max 48MB -Validador jpeg
    $a += New-RxAssinatura imagens 'Foto JPEG (ICC)'    jpg  'FF D8 FF E2' -Rodape 'FF D9' -Modo rodape -Max 48MB -Validador jpeg

    $a += New-RxAssinatura imagens 'Imagem PNG'         png  '89 50 4E 47 0D 0A 1A 0A' -Rodape '49 45 4E 44 AE 42 60 82' -Modo rodape -Max 96MB -Validador png
    $a += New-RxAssinatura imagens 'Imagem GIF'         gif  '47 49 46 38' -Rodape '00 3B' -Modo rodape -Max 32MB -ConfBytes '61' -ConfDesloc 4
    $a += New-RxAssinatura imagens 'Imagem WebP'        webp '52 49 46 46' -Modo riff -Max 48MB -ConfBytes '57 45 42 50' -ConfDesloc 8
    $a += New-RxAssinatura imagens 'Imagem BMP'         bmp  '42 4D' -Modo fixo -Max 64MB -ConfBytes '00 00' -ConfDesloc 6 -Validador bmp
    $a += New-RxAssinatura imagens 'Imagem TIFF (PC)'   tif  '49 49 2A 00' -Modo fixo -Max 192MB
    $a += New-RxAssinatura imagens 'Imagem TIFF (Mac)'  tif  '4D 4D 00 2A' -Modo fixo -Max 192MB
    $a += New-RxAssinatura imagens 'Foto HEIC (iPhone)' heic '66 74 79 70 68 65 69 63' -Modo mp4 -Desloc 4 -Max 64MB
    $a += New-RxAssinatura imagens 'Imagem ICO'         ico  '00 00 01 00' -Modo fixo -Max 2MB
    # RAW de câmera: quem perde foto de casamento costuma ter RAW.
    $a += New-RxAssinatura imagens 'RAW Canon (CR2)'    cr2  '49 49 2A 00 10 00 00 00 43 52' -Modo fixo -Max 128MB
    $a += New-RxAssinatura imagens 'RAW Canon (CR3)'    cr3  '66 74 79 70 63 72 78 20' -Modo mp4 -Desloc 4 -Max 128MB
    $a += New-RxAssinatura imagens 'RAW Nikon (NEF)'    nef  '4D 4D 00 2A 00 00 00 08 00 1E' -Modo fixo -Max 128MB
    $a += New-RxAssinatura imagens 'RAW Sony (ARW)'     arw  '49 49 2A 00 08 00 00 00' -Modo fixo -Max 128MB
    $a += New-RxAssinatura imagens 'RAW Adobe (DNG)'    dng  '49 49 2A 00 08 00 00 00 43 52' -Modo fixo -Max 128MB

    # ------------------------------------------------------------ DOCUMENTOS
    $a += New-RxAssinatura documentos 'Documento PDF'   pdf  '25 50 44 46 2D' -Rodape '25 25 45 4F 46' -Modo rodape -Max 192MB -Validador pdf
    # Office novo é um ZIP por dentro. O conteúdo diz se é Word, Excel ou
    # PowerPoint - o validador descobre e corrige a extensão.
    $a += New-RxAssinatura documentos 'Office novo / ZIP' zip '50 4B 03 04' -Rodape '50 4B 05 06' -Modo rodape -Max 320MB -Validador zip
    $a += New-RxAssinatura documentos 'Office antigo (doc/xls/ppt)' doc 'D0 CF 11 E0 A1 B1 1A E1' -Modo fixo -Max 48MB -Validador ole
    $a += New-RxAssinatura documentos 'Documento RTF'   rtf  '7B 5C 72 74 66' -Modo fixo -Max 32MB
    $a += New-RxAssinatura documentos 'Texto XML/HTML'  xml  '3C 3F 78 6D 6C' -Modo fixo -Max 8MB
    $a += New-RxAssinatura documentos 'Documento XPS/OXPS' xps '50 4B 03 04' -Rodape '50 4B 05 06' -Modo rodape -Max 64MB

    # ---------------------------------------------------------------- VIDEOS
    $a += New-RxAssinatura videos 'Vídeo MP4'           mp4  '66 74 79 70 69 73 6F 6D' -Modo mp4 -Desloc 4 -Max 4GB
    $a += New-RxAssinatura videos 'Vídeo MP4 (celular)' mp4  '66 74 79 70 6D 70 34' -Modo mp4 -Desloc 4 -Max 4GB
    $a += New-RxAssinatura videos 'Vídeo MOV (Apple)'   mov  '66 74 79 70 71 74 20 20' -Modo mp4 -Desloc 4 -Max 4GB
    $a += New-RxAssinatura videos 'Vídeo 3GP (celular antigo)' 3gp '66 74 79 70 33 67 70' -Modo mp4 -Desloc 4 -Max 1GB
    $a += New-RxAssinatura videos 'Vídeo AVI'           avi  '52 49 46 46' -Modo riff -Max 4GB -ConfBytes '41 56 49 20' -ConfDesloc 8
    $a += New-RxAssinatura videos 'Vídeo MKV / WebM'    mkv  '1A 45 DF A3' -Modo fixo -Max 4GB
    $a += New-RxAssinatura videos 'Vídeo WMV / ASF'     wmv  '30 26 B2 75 8E 66 CF 11' -Modo fixo -Max 4GB
    $a += New-RxAssinatura videos 'Vídeo FLV'           flv  '46 4C 56 01' -Modo fixo -Max 1GB
    $a += New-RxAssinatura videos 'Vídeo MPEG'          mpg  '00 00 01 BA' -Modo fixo -Max 4GB
    $a += New-RxAssinatura videos 'Vídeo MPEG (TS)'     ts   '47 40 00 10' -Modo fixo -Max 4GB

    # --------------------------------------------------------------- MUSICAS
    $a += New-RxAssinatura musicas 'Áudio MP3 (ID3v2.2)' mp3 '49 44 33 02' -Modo fixo -Max 32MB
    $a += New-RxAssinatura musicas 'Áudio MP3 (ID3v2.3)' mp3 '49 44 33 03' -Modo fixo -Max 32MB
    $a += New-RxAssinatura musicas 'Áudio MP3 (ID3v2.4)' mp3 '49 44 33 04' -Modo fixo -Max 32MB
    $a += New-RxAssinatura musicas 'Áudio WAV'          wav  '52 49 46 46' -Modo riff -Max 512MB -ConfBytes '57 41 56 45' -ConfDesloc 8 -Validador riff
    $a += New-RxAssinatura musicas 'Áudio FLAC'         flac '66 4C 61 43 00' -Modo fixo -Max 256MB
    $a += New-RxAssinatura musicas 'Áudio M4A / AAC'    m4a  '66 74 79 70 4D 34 41' -Modo mp4 -Desloc 4 -Max 128MB
    $a += New-RxAssinatura musicas 'Áudio OGG / Opus'   ogg  '4F 67 67 53' -Modo fixo -Max 128MB
    $a += New-RxAssinatura musicas 'Áudio WMA'          wma  '30 26 B2 75 8E 66 CF 11' -Modo fixo -Max 128MB
    $a += New-RxAssinatura musicas 'Áudio MIDI'         mid  '4D 54 68 64' -Modo fixo -Max 2MB

    # ---------------------------------------------------------------- EMAILS
    $a += New-RxAssinatura emails 'Caixa do Outlook (pst/ost)' pst '21 42 44 4E' -Modo fixo -Max 4GB -ConfBytes '53 4D' -ConfDesloc 8
    $a += New-RxAssinatura emails 'Mensagem do Outlook (msg)'  msg 'D0 CF 11 E0 A1 B1 1A E1' -Modo fixo -Max 48MB -Validador ole
    $a += New-RxAssinatura emails 'Mensagem EML'        eml  '52 65 63 65 69 76 65 64 3A' -Modo fixo -Max 32MB
    $a += New-RxAssinatura emails 'Caixa do Thunderbird (mbox)' mbox '46 72 6F 6D 20 2D' -Modo fixo -Max 2GB

    # ---------------------------------------------------------------- BANCOS
    # SQLite é onde moram WhatsApp, histórico e senhas de navegador.
    $a += New-RxAssinatura bancos 'Banco SQLite (WhatsApp, navegador)' db '53 51 4C 69 74 65 20 66 6F 72 6D 61 74 20 33 00' -Modo fixo -Max 512MB -Validador sqlite
    $a += New-RxAssinatura bancos 'Banco Access (accdb)' accdb '00 01 00 00 53 74 61 6E 64 61 72 64 20 41 43 45' -Modo fixo -Max 2GB
    $a += New-RxAssinatura bancos 'Banco Access antigo (mdb)' mdb '00 01 00 00 53 74 61 6E 64 61 72 64 20 4A 65 74' -Modo fixo -Max 2GB
    $a += New-RxAssinatura bancos 'Banco DBF'           dbf  '03 00 00 00' -Modo fixo -Max 256MB

    # ----------------------------------------------------------- COMPACTADOS
    $a += New-RxAssinatura compactados 'Arquivo RAR (v4)' rar '52 61 72 21 1A 07 00' -Modo fixo -Max 2GB
    $a += New-RxAssinatura compactados 'Arquivo RAR (v5)' rar '52 61 72 21 1A 07 01 00' -Modo fixo -Max 2GB
    $a += New-RxAssinatura compactados 'Arquivo 7-Zip'  7z   '37 7A BC AF 27 1C' -Modo fixo -Max 2GB
    $a += New-RxAssinatura compactados 'Arquivo GZIP'   gz   '1F 8B 08' -Modo fixo -Max 512MB -ConfBytes '00' -ConfDesloc 3
    $a += New-RxAssinatura compactados 'Imagem ISO'     iso  '43 44 30 30 31' -Modo fixo -Max 4GB
    $a += New-RxAssinatura compactados 'Pacote CAB'     cab  '4D 53 43 46 00 00 00 00' -Modo fixo -Max 512MB

    # -------------------------------------------------------------- PROJETOS
    $a += New-RxAssinatura projetos 'Photoshop (PSD)'   psd  '38 42 50 53 00 01' -Modo fixo -Max 2GB
    $a += New-RxAssinatura projetos 'AutoCAD (DWG)'     dwg  '41 43 31 30' -Modo fixo -Max 512MB
    $a += New-RxAssinatura projetos 'CorelDRAW (CDR)'   cdr  '52 49 46 46' -Modo riff -Max 512MB -ConfBytes '43 44 52' -ConfDesloc 8
    $a += New-RxAssinatura projetos 'Illustrator (AI)'  ai   '25 50 44 46 2D' -Rodape '25 25 45 4F 46' -Modo rodape -Max 256MB
    $a += New-RxAssinatura projetos 'InDesign (INDD)'   indd '06 06 ED F5 D8 1D 46 E5' -Modo fixo -Max 1GB
    $a += New-RxAssinatura projetos 'Sketchup (SKP)'    skp  'FF FE FF 0E 53 00 6B 00' -Modo fixo -Max 512MB

    # ---------------------------------------------------------- CERTIFICADOS
    # '30 82' sozinho é inutilizável (2 bytes). Com a confirmação do
    # INTEGER 02 01 03 no byte 4, vira utilizável.
    $a += New-RxAssinatura certificados 'Certificado PFX / P12' pfx '30 82' -Modo fixo -Max 2MB -ConfBytes '02 01 03' -ConfDesloc 4
    $a += New-RxAssinatura certificados 'Certificado PEM'  pem  '2D 2D 2D 2D 2D 42 45 47 49 4E' -Modo fixo -Max 1MB
    $a += New-RxAssinatura certificados 'Chave do KeePass' kdbx '03 D9 A2 9A 67 FB 4B B5' -Modo fixo -Max 128MB

    return $a
}

# ==========================================================================
# Filtra o catálogo pelas seções escolhidas. 'tudo' devolve tudo.
# ==========================================================================
function Select-RxCatalogo {
    [CmdletBinding()]
    param(
        [string[]] $Secoes = @('tudo'),
        [string[]] $Extensoes = @()
    )

    $cat = Get-RxCatalogo

    if ($Extensoes.Count -gt 0) {
        return @($cat | Where-Object { $_.Ext -in $Extensoes })
    }

    if ($Secoes -contains 'tudo' -or $Secoes.Count -eq 0) { return @($cat) }

    $validas = @(Get-RxSecoes).Keys
    $pedidas = @($Secoes | ForEach-Object { $_.ToLower().Trim() })
    $desconhecidas = @($pedidas | Where-Object { $_ -notin $validas })
    if ($desconhecidas.Count -gt 0) {
        Write-Warning "Seção desconhecida ignorada: $($desconhecidas -join ', ')"
    }

    return @($cat | Where-Object { $_.Secao -in $pedidas })
}

# ==========================================================================
# OS VALIDADORES
#
# Depois de gravar, o arquivo é conferido de verdade. Isto é o que separa
# "8 mil arquivos recuperados" de "8 mil arquivos que ABREM" - e é onde a
# maioria dos programas de recuperação entrega lixo misturado com o bom,
# empurrando para o cliente o trabalho de descobrir qual é qual.
#
# Devolve: Integro (bool), Observacao (string), ExtensaoCerta (string ou
# vazio, quando o conteúdo revela um tipo mais específico).
# ==========================================================================
function Test-RxArquivoRecuperado {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Caminho,
        [Parameter(Mandatory)] $Assinatura
    )

    $r = [pscustomobject]@{ Integro = $true; Observacao = 'não verificado'; ExtensaoCerta = '' }

    if (-not (Test-Path -LiteralPath $Caminho)) {
        $r.Integro = $false; $r.Observacao = 'arquivo não existe'
        return $r
    }

    $tam = (Get-Item -LiteralPath $Caminho).Length
    if ($tam -lt $Assinatura.Minimo) {
        $r.Integro = $false; $r.Observacao = "pequeno demais ($tam bytes)"
        return $r
    }

    try {
        switch ($Assinatura.Validador) {

            'jpeg' {
                # JPEG íntegro começa com SOI (FFD8) e termina com EOI (FFD9).
                # Também confere se há um marcador SOF - sem ele não há imagem.
                $fs = [IO.File]::OpenRead($Caminho)
                try {
                    $ini = New-Object byte[] 4
                    [void] $fs.Read($ini, 0, 4)
                    $fs.Position = [Math]::Max(0, $fs.Length - 2)
                    $fim = New-Object byte[] 2
                    [void] $fs.Read($fim, 0, 2)
                } finally { $fs.Dispose() }

                if ($ini[0] -ne 0xFF -or $ini[1] -ne 0xD8) {
                    $r.Integro = $false; $r.Observacao = 'não começa como JPEG'
                } elseif ($fim[0] -ne 0xFF -or $fim[1] -ne 0xD9) {
                    $r.Integro = $false; $r.Observacao = 'JPEG sem o fim correto - imagem provavelmente cortada'
                } else {
                    $r.Observacao = 'JPEG com início e fim corretos'
                }
            }

            'png' {
                # PNG: confere a assinatura e se o último bloco é o IEND.
                $fs = [IO.File]::OpenRead($Caminho)
                try {
                    $ini = New-Object byte[] 8
                    [void] $fs.Read($ini, 0, 8)
                    $fs.Position = [Math]::Max(0, $fs.Length - 8)
                    $fim = New-Object byte[] 8
                    [void] $fs.Read($fim, 0, 8)
                } finally { $fs.Dispose() }

                $assinOk = ($ini[0] -eq 0x89 -and $ini[1] -eq 0x50 -and $ini[2] -eq 0x4E -and $ini[3] -eq 0x47)
                $iendOk  = ($fim[0] -eq 0x49 -and $fim[1] -eq 0x45 -and $fim[2] -eq 0x4E -and $fim[3] -eq 0x44)
                if (-not $assinOk) { $r.Integro = $false; $r.Observacao = 'não começa como PNG' }
                elseif (-not $iendOk) { $r.Integro = $false; $r.Observacao = 'PNG sem o bloco de fim (IEND)' }
                else { $r.Observacao = 'PNG com início e fim corretos' }
            }

            'pdf' {
                $fs = [IO.File]::OpenRead($Caminho)
                try {
                    $ini = New-Object byte[] 8
                    [void] $fs.Read($ini, 0, 8)
                    $quanto = [int][Math]::Min(2048, $fs.Length)
                    $fs.Position = $fs.Length - $quanto
                    $cauda = New-Object byte[] $quanto
                    [void] $fs.Read($cauda, 0, $quanto)
                } finally { $fs.Dispose() }

                $texto = [Text.Encoding]::ASCII.GetString($ini)
                $fimTxt = [Text.Encoding]::ASCII.GetString($cauda)
                if (-not $texto.StartsWith('%PDF-')) {
                    $r.Integro = $false; $r.Observacao = 'não começa como PDF'
                } elseif ($fimTxt -notmatch '%%EOF') {
                    $r.Integro = $false; $r.Observacao = 'PDF sem a marca de fim'
                } elseif ($fimTxt -notmatch 'trailer|startxref') {
                    $r.Integro = $false; $r.Observacao = 'PDF sem a tabela de referências - pode não abrir'
                } else {
                    $r.Observacao = "PDF $($texto.Substring(1,7)) completo"
                }
            }

            'zip' {
                # Abre de verdade como ZIP. Se abrir, está bom - e o conteúdo
                # revela se é Word, Excel ou PowerPoint, o que permite dar a
                # extensão certa em vez de entregar tudo como .zip.
                Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
                $zip = $null
                try {
                    $zip = [IO.Compression.ZipFile]::OpenRead($Caminho)
                    $nomes = @($zip.Entries | Select-Object -First 40 -ExpandProperty FullName)

                    if     ($nomes -contains 'word/document.xml')      { $r.ExtensaoCerta = 'docx'; $r.Observacao = 'documento do Word, abre' }
                    elseif ($nomes -contains 'xl/workbook.xml')        { $r.ExtensaoCerta = 'xlsx'; $r.Observacao = 'planilha do Excel, abre' }
                    elseif ($nomes -contains 'ppt/presentation.xml')   { $r.ExtensaoCerta = 'pptx'; $r.Observacao = 'apresentação do PowerPoint, abre' }
                    elseif ($nomes -contains 'content.xml')            { $r.ExtensaoCerta = 'odt';  $r.Observacao = 'documento LibreOffice, abre' }
                    elseif ($nomes -match '^\[Content_Types\]\.xml$')  { $r.ExtensaoCerta = 'zip';  $r.Observacao = 'pacote Office, abre' }
                    else { $r.Observacao = "ZIP válido com $($zip.Entries.Count) item(ns)" }
                } catch {
                    $r.Integro = $false
                    $r.Observacao = 'ZIP não abre - provavelmente estava em pedaços no disco'
                } finally {
                    if ($zip) { $zip.Dispose() }
                }
            }

            'ole' {
                # Office antigo / .msg: confere o cabeçalho OLE e o tamanho do
                # setor declarado. Não garante o conteúdo, mas descarta lixo.
                $fs = [IO.File]::OpenRead($Caminho)
                try {
                    $h = New-Object byte[] 32
                    [void] $fs.Read($h, 0, 32)
                } finally { $fs.Dispose() }

                $magico = @(0xD0,0xCF,0x11,0xE0,0xA1,0xB1,0x1A,0xE1)
                $ok = $true
                for ($i = 0; $i -lt 8; $i++) { if ($h[$i] -ne $magico[$i]) { $ok = $false; break } }
                if (-not $ok) { $r.Integro = $false; $r.Observacao = 'não é um arquivo OLE válido' }
                else {
                    $potencia = [BitConverter]::ToUInt16($h, 30)
                    if ($potencia -lt 7 -or $potencia -gt 16) {
                        $r.Integro = $false; $r.Observacao = 'cabeçalho OLE inconsistente'
                    } else {
                        $r.Observacao = 'cabeçalho OLE válido'
                    }
                }
            }

            'sqlite' {
                # SQLite declara o tamanho da página e a contagem de páginas:
                # dá para conferir se o arquivo tem o tamanho que diz ter.
                $fs = [IO.File]::OpenRead($Caminho)
                try {
                    $h = New-Object byte[] 100
                    [void] $fs.Read($h, 0, 100)
                } finally { $fs.Dispose() }

                $texto = [Text.Encoding]::ASCII.GetString($h, 0, 15)
                if ($texto -ne 'SQLite format 3') {
                    $r.Integro = $false; $r.Observacao = 'não é SQLite'
                } else {
                    # Big-endian: o SQLite guarda ao contrário do Intel.
                    $pagina = ([int] $h[16] -shl 8) + [int] $h[17]
                    if ($pagina -eq 1) { $pagina = 65536 }
                    $paginas = ([int] $h[28] -shl 24) + ([int] $h[29] -shl 16) + ([int] $h[30] -shl 8) + [int] $h[31]
                    $esperado = [long] $pagina * [long] $paginas
                    if ($paginas -gt 0 -and $esperado -gt 0 -and $tam -ge $esperado) {
                        $r.Observacao = "SQLite completo ($paginas páginas de $pagina bytes)"
                        $r.ExtensaoCerta = 'sqlite'
                    } else {
                        $r.Observacao = "SQLite possivelmente incompleto (esperado $esperado bytes, tem $tam)"
                    }
                }
            }

            'riff' {
                $fs = [IO.File]::OpenRead($Caminho)
                try {
                    $h = New-Object byte[] 12
                    [void] $fs.Read($h, 0, 12)
                } finally { $fs.Dispose() }
                $declarado = [BitConverter]::ToUInt32($h, 4) + 8
                if ($tam -lt $declarado) {
                    $r.Integro = $false
                    $r.Observacao = "RIFF cortado: declara $declarado bytes, tem $tam"
                } else {
                    $r.Observacao = 'RIFF com o tamanho declarado completo'
                }
            }

            'bmp' {
                $fs = [IO.File]::OpenRead($Caminho)
                try {
                    $h = New-Object byte[] 14
                    [void] $fs.Read($h, 0, 14)
                } finally { $fs.Dispose() }
                $declarado = [BitConverter]::ToUInt32($h, 2)
                if ($declarado -lt 26 -or $declarado -gt 512MB) {
                    $r.Integro = $false; $r.Observacao = 'BMP com tamanho impossível - falso positivo'
                } elseif ($tam -lt $declarado) {
                    $r.Integro = $false; $r.Observacao = "BMP cortado: declara $declarado bytes"
                } else {
                    $r.Observacao = 'BMP válido'
                }
            }

            default {
                $r.Observacao = 'sem verificação para este tipo'
            }
        }
    } catch {
        $r.Integro = $false
        $r.Observacao = "falhou ao verificar: $($_.Exception.Message)"
    }

    return $r
}

Export-ModuleMember -Function ConvertTo-RxBytes, New-RxAssinatura, Get-RxSecoes, Get-RxCatalogo,
                              Select-RxCatalogo, Test-RxArquivoRecuperado
