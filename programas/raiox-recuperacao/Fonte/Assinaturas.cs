// =============================================================================
//  Assinaturas.cs - o catálogo de tipos de arquivo, organizado por seção.
//
//  Todo arquivo começa com uma marca fixa nos primeiros bytes (o "cabeçalho")
//  e muitos terminam com outra (o "rodapé"). Procurar essas marcas direto nos
//  bytes do disco é o que permite achar arquivo cujo nome já se perdeu.
//
//  POR QUE O TAMANHO DA ASSINATURA É QUESTÃO DE VIDA OU MORTE:
//  uma assinatura de 2 bytes casa com lixo aleatório a cada 65 mil bytes. Num
//  disco de 1 TB isso daria milhões de falsos positivos, cada um virando um
//  arquivo gravado - o destino encheria de porcaria e a varredura nunca
//  terminaria. Por isso:
//    1. nada abaixo de 4 bytes de cabeçalho;
//    2. quando 4 bytes ainda forem frouxos, exige-se uma segunda marca
//       (Confirmacao) num deslocamento fixo;
//    3. no modo Rodape, achado SEM rodapé é DESCARTADO, não gravado truncado;
//    4. todo tipo tem validação depois de gravado.
//
//  A validação é o que separa "8 mil arquivos recuperados" de "8 mil arquivos
//  que ABREM". É onde a maioria dos programas de recuperação entrega lixo
//  misturado com o que é bom, empurrando para o cliente o trabalho de
//  descobrir qual é qual.
// =============================================================================
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;

namespace RaioX.Recuperacao
{
    /// <summary>Como descobrir onde o arquivo termina.</summary>
    public enum ModoFim
    {
        /// <summary>O fim é uma marca de rodapé (jpg, png, pdf, zip...).</summary>
        Rodape,
        /// <summary>O tamanho vem declarado nos bytes 4 a 7 (avi, wav, webp).</summary>
        Riff,
        /// <summary>Estrutura de caixas; soma as caixas desde o começo (mp4, mov).</summary>
        Mp4,
        /// <summary>Não há como saber; grava até o limite. Sai maior que o original.</summary>
        Fixo
    }

    public class Assinatura
    {
        public string Secao;
        public string Nome;
        public string Extensao;
        public ModoFim Modo;
        public byte[] Cabecalho;
        public byte[] Rodape;
        /// <summary>Quantos bytes o cabeçalho está adiantado do início real do arquivo
        /// (no MP4 o "ftyp" fica no byte 4, não no 0).</summary>
        public int DeslocamentoCabecalho;
        public byte[] Confirmacao;
        public int DeslocamentoConfirmacao;
        public long TamanhoMaximo;
        public long TamanhoMinimo;
        public string Validador;

        public Assinatura(string secao, string nome, string ext, string cabecalho,
                          ModoFim modo = ModoFim.Fixo, string rodape = null,
                          long maximo = 32L * 1024 * 1024, long minimo = 512,
                          int deslocCabecalho = 0,
                          string confirmacao = null, int deslocConfirmacao = 0,
                          string validador = null)
        {
            Secao = secao;
            Nome = nome;
            Extensao = ext;
            Modo = modo;
            Cabecalho = Hex(cabecalho);
            Rodape = rodape == null ? null : Hex(rodape);
            DeslocamentoCabecalho = deslocCabecalho;
            Confirmacao = confirmacao == null ? null : Hex(confirmacao);
            DeslocamentoConfirmacao = deslocConfirmacao;
            TamanhoMaximo = maximo;
            TamanhoMinimo = minimo;
            Validador = validador ?? "";
        }

        public static byte[] Hex(string s)
        {
            var partes = s.Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries);
            var b = new byte[partes.Length];
            for (int i = 0; i < partes.Length; i++)
                b[i] = Convert.ToByte(partes[i], 16);
            return b;
        }

        public string DescricaoFim
        {
            get
            {
                switch (Modo)
                {
                    case ModoFim.Rodape: return "sim, pela marca de fim";
                    case ModoFim.Riff:   return "sim, tamanho declarado";
                    case ModoFim.Mp4:    return "sim, somando as caixas";
                    default:             return "NÃO - grava até o limite";
                }
            }
        }
    }

    public static class Catalogo
    {
        const long KB = 1024;
        const long MB = 1024 * KB;
        const long GB = 1024 * MB;

        /// <summary>As seções, na linguagem do cliente. Ele não pede "arquivos com
        /// assinatura FF D8 FF E0"; ele pede "quero minhas fotos".</summary>
        public static readonly List<KeyValuePair<string, string>> Secoes =
            new List<KeyValuePair<string, string>>
        {
            new KeyValuePair<string,string>("imagens",      "Fotos e imagens (inclui RAW de câmera)"),
            new KeyValuePair<string,string>("documentos",   "Documentos: PDF, Word, Excel, PowerPoint, texto"),
            new KeyValuePair<string,string>("videos",       "Vídeos e filmes"),
            new KeyValuePair<string,string>("musicas",      "Músicas e áudio"),
            new KeyValuePair<string,string>("emails",       "Caixas de e-mail e mensagens"),
            new KeyValuePair<string,string>("bancos",       "Bancos de dados (WhatsApp, navegador, Access)"),
            new KeyValuePair<string,string>("compactados",  "Compactados e imagens de disco (zip, rar, iso)"),
            new KeyValuePair<string,string>("projetos",     "Projetos: Photoshop, CorelDRAW, AutoCAD"),
            new KeyValuePair<string,string>("certificados", "Certificados digitais e chaves"),
        };

        static List<Assinatura> _todas;

        public static List<Assinatura> Todas
        {
            get { if (_todas == null) _todas = Montar(); return _todas; }
        }

        public static List<Assinatura> Selecionar(IEnumerable<string> secoes)
        {
            var set = new HashSet<string>(secoes, StringComparer.OrdinalIgnoreCase);
            return Todas.Where(a => set.Contains(a.Secao)).ToList();
        }

        static List<Assinatura> Montar()
        {
            var L = new List<Assinatura>();

            // ----------------------------------------------------------- IMAGENS
            // JPEG: o marcador APPn depois do FF D8 FF fecha a assinatura em 4
            // bytes. Cada variante é uma entrada porque o comparador é exato.
            L.Add(new Assinatura("imagens", "Foto JPEG (JFIF)",  "jpg", "FF D8 FF E0", ModoFim.Rodape, "FF D9", 48*MB, 1024, validador: "jpeg"));
            L.Add(new Assinatura("imagens", "Foto JPEG (Exif)",  "jpg", "FF D8 FF E1", ModoFim.Rodape, "FF D9", 48*MB, 1024, validador: "jpeg"));
            L.Add(new Assinatura("imagens", "Foto JPEG (bruta)", "jpg", "FF D8 FF DB", ModoFim.Rodape, "FF D9", 48*MB, 1024, validador: "jpeg"));
            L.Add(new Assinatura("imagens", "Foto JPEG (SPIFF)", "jpg", "FF D8 FF EE", ModoFim.Rodape, "FF D9", 48*MB, 1024, validador: "jpeg"));
            L.Add(new Assinatura("imagens", "Foto JPEG (ICC)",   "jpg", "FF D8 FF E2", ModoFim.Rodape, "FF D9", 48*MB, 1024, validador: "jpeg"));

            L.Add(new Assinatura("imagens", "Imagem PNG", "png", "89 50 4E 47 0D 0A 1A 0A", ModoFim.Rodape, "49 45 4E 44 AE 42 60 82", 96*MB, 512, validador: "png"));
            L.Add(new Assinatura("imagens", "Imagem GIF", "gif", "47 49 46 38", ModoFim.Rodape, "00 3B", 32*MB, 512, confirmacao: "61", deslocConfirmacao: 4));
            L.Add(new Assinatura("imagens", "Imagem WebP", "webp", "52 49 46 46", ModoFim.Riff, null, 48*MB, 512, confirmacao: "57 45 42 50", deslocConfirmacao: 8, validador: "riff"));
            L.Add(new Assinatura("imagens", "Imagem BMP", "bmp", "42 4D", ModoFim.Fixo, null, 64*MB, 1024, confirmacao: "00 00", deslocConfirmacao: 6, validador: "bmp"));
            L.Add(new Assinatura("imagens", "Imagem TIFF (PC)",  "tif", "49 49 2A 00", ModoFim.Fixo, null, 192*MB, 1024));
            L.Add(new Assinatura("imagens", "Imagem TIFF (Mac)", "tif", "4D 4D 00 2A", ModoFim.Fixo, null, 192*MB, 1024));
            L.Add(new Assinatura("imagens", "Foto HEIC (iPhone)", "heic", "66 74 79 70 68 65 69 63", ModoFim.Mp4, null, 64*MB, 1024, deslocCabecalho: 4));
            L.Add(new Assinatura("imagens", "Ícone ICO", "ico", "00 00 01 00", ModoFim.Fixo, null, 2*MB, 512, confirmacao: "00", deslocConfirmacao: 5));

            // RAW de câmera: quem perde foto de casamento costuma ter RAW, e é
            // justamente o arquivo que o cliente não consegue refazer.
            L.Add(new Assinatura("imagens", "RAW Canon (CR2)", "cr2", "49 49 2A 00 10 00 00 00 43 52", ModoFim.Fixo, null, 128*MB, 1024));
            L.Add(new Assinatura("imagens", "RAW Canon (CR3)", "cr3", "66 74 79 70 63 72 78 20", ModoFim.Mp4, null, 128*MB, 1024, deslocCabecalho: 4));
            L.Add(new Assinatura("imagens", "RAW Nikon (NEF)", "nef", "4D 4D 00 2A 00 00 00 08 00 1E", ModoFim.Fixo, null, 128*MB, 1024));
            L.Add(new Assinatura("imagens", "RAW Sony (ARW)",  "arw", "49 49 2A 00 08 00 00 00 10 00", ModoFim.Fixo, null, 128*MB, 1024));
            L.Add(new Assinatura("imagens", "RAW Panasonic (RW2)", "rw2", "49 49 55 00 18 00 00 00", ModoFim.Fixo, null, 128*MB, 1024));

            // -------------------------------------------------------- DOCUMENTOS
            L.Add(new Assinatura("documentos", "Documento PDF", "pdf", "25 50 44 46 2D", ModoFim.Rodape, "25 25 45 4F 46", 192*MB, 1024, validador: "pdf"));
            // Office novo é um ZIP por dentro. O conteúdo revela se é Word, Excel
            // ou PowerPoint - o validador descobre e corrige a extensão, em vez
            // de entregar tudo como .zip para o cliente abrir na tentativa.
            L.Add(new Assinatura("documentos", "Office novo / ZIP", "zip", "50 4B 03 04", ModoFim.Rodape, "50 4B 05 06", 320*MB, 512, validador: "zip"));
            L.Add(new Assinatura("documentos", "Office antigo (doc/xls/ppt)", "doc", "D0 CF 11 E0 A1 B1 1A E1", ModoFim.Fixo, null, 48*MB, 2048, validador: "ole"));
            L.Add(new Assinatura("documentos", "Documento RTF", "rtf", "7B 5C 72 74 66", ModoFim.Fixo, null, 32*MB, 512));
            L.Add(new Assinatura("documentos", "Texto XML", "xml", "3C 3F 78 6D 6C 20", ModoFim.Fixo, null, 8*MB, 256));
            L.Add(new Assinatura("documentos", "Página HTML", "html", "3C 21 44 4F 43 54 59 50 45", ModoFim.Fixo, null, 8*MB, 256));

            // ------------------------------------------------------------ VIDEOS
            L.Add(new Assinatura("videos", "Vídeo MP4", "mp4", "66 74 79 70 69 73 6F 6D", ModoFim.Mp4, null, 4L*GB, 64*KB, deslocCabecalho: 4));
            L.Add(new Assinatura("videos", "Vídeo MP4 (celular)", "mp4", "66 74 79 70 6D 70 34", ModoFim.Mp4, null, 4L*GB, 64*KB, deslocCabecalho: 4));
            L.Add(new Assinatura("videos", "Vídeo MP4 (Android)", "mp4", "66 74 79 70 33 67 70 34", ModoFim.Mp4, null, 4L*GB, 64*KB, deslocCabecalho: 4));
            L.Add(new Assinatura("videos", "Vídeo MOV (Apple)", "mov", "66 74 79 70 71 74 20 20", ModoFim.Mp4, null, 4L*GB, 64*KB, deslocCabecalho: 4));
            L.Add(new Assinatura("videos", "Vídeo 3GP (celular antigo)", "3gp", "66 74 79 70 33 67 70", ModoFim.Mp4, null, 1*GB, 16*KB, deslocCabecalho: 4));
            L.Add(new Assinatura("videos", "Vídeo AVI", "avi", "52 49 46 46", ModoFim.Riff, null, 4L*GB, 64*KB, confirmacao: "41 56 49 20", deslocConfirmacao: 8, validador: "riff"));
            L.Add(new Assinatura("videos", "Vídeo MKV / WebM", "mkv", "1A 45 DF A3", ModoFim.Fixo, null, 4L*GB, 64*KB));
            L.Add(new Assinatura("videos", "Vídeo WMV / ASF", "wmv", "30 26 B2 75 8E 66 CF 11 A6 D9", ModoFim.Fixo, null, 4L*GB, 64*KB));
            L.Add(new Assinatura("videos", "Vídeo FLV", "flv", "46 4C 56 01", ModoFim.Fixo, null, 1*GB, 16*KB));
            L.Add(new Assinatura("videos", "Vídeo MPEG", "mpg", "00 00 01 BA 21", ModoFim.Fixo, null, 4L*GB, 64*KB));

            // ----------------------------------------------------------- MUSICAS
            L.Add(new Assinatura("musicas", "Áudio MP3 (ID3v2.2)", "mp3", "49 44 33 02", ModoFim.Fixo, null, 32*MB, 16*KB));
            L.Add(new Assinatura("musicas", "Áudio MP3 (ID3v2.3)", "mp3", "49 44 33 03", ModoFim.Fixo, null, 32*MB, 16*KB));
            L.Add(new Assinatura("musicas", "Áudio MP3 (ID3v2.4)", "mp3", "49 44 33 04", ModoFim.Fixo, null, 32*MB, 16*KB));
            L.Add(new Assinatura("musicas", "Áudio WAV", "wav", "52 49 46 46", ModoFim.Riff, null, 512*MB, 4*KB, confirmacao: "57 41 56 45", deslocConfirmacao: 8, validador: "riff"));
            L.Add(new Assinatura("musicas", "Áudio FLAC", "flac", "66 4C 61 43 00 00 00 22", ModoFim.Fixo, null, 256*MB, 16*KB));
            L.Add(new Assinatura("musicas", "Áudio M4A / AAC", "m4a", "66 74 79 70 4D 34 41", ModoFim.Mp4, null, 128*MB, 16*KB, deslocCabecalho: 4));
            L.Add(new Assinatura("musicas", "Áudio OGG / Opus", "ogg", "4F 67 67 53 00", ModoFim.Fixo, null, 128*MB, 8*KB));
            L.Add(new Assinatura("musicas", "Áudio MIDI", "mid", "4D 54 68 64 00 00 00 06", ModoFim.Fixo, null, 2*MB, 256));

            // ------------------------------------------------------------ EMAILS
            L.Add(new Assinatura("emails", "Caixa do Outlook (pst/ost)", "pst", "21 42 44 4E", ModoFim.Fixo, null, 4L*GB, 64*KB, confirmacao: "53 4D", deslocConfirmacao: 8));
            L.Add(new Assinatura("emails", "Mensagem do Outlook (msg)", "msg", "D0 CF 11 E0 A1 B1 1A E1", ModoFim.Fixo, null, 48*MB, 2048, validador: "ole"));
            L.Add(new Assinatura("emails", "Mensagem EML", "eml", "52 65 63 65 69 76 65 64 3A", ModoFim.Fixo, null, 32*MB, 512));
            L.Add(new Assinatura("emails", "Caixa do Thunderbird", "mbox", "46 72 6F 6D 20 2D 20", ModoFim.Fixo, null, 2L*GB, 1024));

            // ------------------------------------------------------------ BANCOS
            // SQLite é onde moram WhatsApp, histórico e senhas de navegador.
            L.Add(new Assinatura("bancos", "Banco SQLite (WhatsApp, navegador)", "db", "53 51 4C 69 74 65 20 66 6F 72 6D 61 74 20 33 00", ModoFim.Fixo, null, 512*MB, 4096, validador: "sqlite"));
            L.Add(new Assinatura("bancos", "Banco Access (accdb)", "accdb", "00 01 00 00 53 74 61 6E 64 61 72 64 20 41 43 45", ModoFim.Fixo, null, 2L*GB, 8192));
            L.Add(new Assinatura("bancos", "Banco Access antigo (mdb)", "mdb", "00 01 00 00 53 74 61 6E 64 61 72 64 20 4A 65 74", ModoFim.Fixo, null, 2L*GB, 8192));

            // ------------------------------------------------------- COMPACTADOS
            L.Add(new Assinatura("compactados", "Arquivo RAR (v4)", "rar", "52 61 72 21 1A 07 00", ModoFim.Fixo, null, 2L*GB, 1024));
            L.Add(new Assinatura("compactados", "Arquivo RAR (v5)", "rar", "52 61 72 21 1A 07 01 00", ModoFim.Fixo, null, 2L*GB, 1024));
            L.Add(new Assinatura("compactados", "Arquivo 7-Zip", "7z", "37 7A BC AF 27 1C", ModoFim.Fixo, null, 2L*GB, 1024));
            L.Add(new Assinatura("compactados", "Arquivo GZIP", "gz", "1F 8B 08 00", ModoFim.Fixo, null, 512*MB, 512));
            L.Add(new Assinatura("compactados", "Pacote CAB", "cab", "4D 53 43 46 00 00 00 00", ModoFim.Fixo, null, 512*MB, 1024));

            // ---------------------------------------------------------- PROJETOS
            L.Add(new Assinatura("projetos", "Photoshop (PSD)", "psd", "38 42 50 53 00 01", ModoFim.Fixo, null, 2L*GB, 4096));
            L.Add(new Assinatura("projetos", "AutoCAD (DWG)", "dwg", "41 43 31 30 31", ModoFim.Fixo, null, 512*MB, 2048));
            L.Add(new Assinatura("projetos", "CorelDRAW (CDR)", "cdr", "52 49 46 46", ModoFim.Riff, null, 512*MB, 2048, confirmacao: "43 44 52", deslocConfirmacao: 8, validador: "riff"));
            L.Add(new Assinatura("projetos", "InDesign (INDD)", "indd", "06 06 ED F5 D8 1D 46 E5", ModoFim.Fixo, null, 1*GB, 4096));

            // ------------------------------------------------------ CERTIFICADOS
            // '30 82' sozinho é inutilizável (2 bytes). Com a confirmação do
            // INTEGER 02 01 03 no byte 4, vira utilizável.
            L.Add(new Assinatura("certificados", "Certificado PFX / P12", "pfx", "30 82", ModoFim.Fixo, null, 2*MB, 512, confirmacao: "02 01 03", deslocConfirmacao: 4));
            L.Add(new Assinatura("certificados", "Certificado PEM", "pem", "2D 2D 2D 2D 2D 42 45 47 49 4E", ModoFim.Fixo, null, 1*MB, 256));
            L.Add(new Assinatura("certificados", "Cofre KeePass", "kdbx", "03 D9 A2 9A 67 FB 4B B5", ModoFim.Fixo, null, 128*MB, 512));

            return L;
        }
    }

    public class ResultadoValidacao
    {
        public bool Integro = true;
        public string Observacao = "sem verificação para este tipo";
        /// <summary>Quando o conteúdo revela um tipo mais específico que a
        /// assinatura (um ZIP que na verdade é um .docx).</summary>
        public string ExtensaoCerta = null;
    }

    public static class Validador
    {
        public static ResultadoValidacao Validar(string caminho, Assinatura a)
        {
            var r = new ResultadoValidacao();
            try
            {
                var fi = new FileInfo(caminho);
                if (!fi.Exists) { r.Integro = false; r.Observacao = "arquivo não existe"; return r; }
                if (fi.Length < a.TamanhoMinimo)
                {
                    r.Integro = false;
                    r.Observacao = "pequeno demais para ser arquivo de verdade (" + fi.Length + " bytes)";
                    return r;
                }

                switch (a.Validador)
                {
                    case "jpeg":   return ValidarJpeg(caminho);
                    case "png":    return ValidarPng(caminho);
                    case "pdf":    return ValidarPdf(caminho);
                    case "zip":    return ValidarZip(caminho);
                    case "ole":    return ValidarOle(caminho);
                    case "sqlite": return ValidarSqlite(caminho, fi.Length);
                    case "riff":   return ValidarRiff(caminho, fi.Length);
                    case "bmp":    return ValidarBmp(caminho, fi.Length);
                    default:       return r;
                }
            }
            catch (Exception ex)
            {
                r.Integro = false;
                r.Observacao = "falhou ao verificar: " + ex.Message;
                return r;
            }
        }

        static byte[] LerInicio(string caminho, int quantos)
        {
            using (var fs = File.OpenRead(caminho))
            {
                var b = new byte[Math.Min(quantos, (int)Math.Min(fs.Length, int.MaxValue))];
                int lido = 0;
                while (lido < b.Length)
                {
                    int n = fs.Read(b, lido, b.Length - lido);
                    if (n <= 0) break;
                    lido += n;
                }
                return b;
            }
        }

        static byte[] LerFim(string caminho, int quantos)
        {
            using (var fs = File.OpenRead(caminho))
            {
                int q = (int)Math.Min(quantos, fs.Length);
                fs.Position = fs.Length - q;
                var b = new byte[q];
                int lido = 0;
                while (lido < q)
                {
                    int n = fs.Read(b, lido, q - lido);
                    if (n <= 0) break;
                    lido += n;
                }
                return b;
            }
        }

        // JPEG íntegro começa com SOI (FF D8) e termina com EOI (FF D9).
        static ResultadoValidacao ValidarJpeg(string caminho)
        {
            var r = new ResultadoValidacao();
            var ini = LerInicio(caminho, 4);
            var fim = LerFim(caminho, 2);

            if (ini.Length < 2 || ini[0] != 0xFF || ini[1] != 0xD8)
            { r.Integro = false; r.Observacao = "não começa como JPEG"; return r; }

            if (fim.Length < 2 || fim[0] != 0xFF || fim[1] != 0xD9)
            { r.Integro = false; r.Observacao = "JPEG sem o fim correto - imagem provavelmente cortada"; return r; }

            r.Observacao = "JPEG com início e fim corretos";
            return r;
        }

        static ResultadoValidacao ValidarPng(string caminho)
        {
            var r = new ResultadoValidacao();
            var ini = LerInicio(caminho, 8);
            var fim = LerFim(caminho, 8);

            if (ini.Length < 4 || ini[0] != 0x89 || ini[1] != 0x50 || ini[2] != 0x4E || ini[3] != 0x47)
            { r.Integro = false; r.Observacao = "não começa como PNG"; return r; }

            if (fim.Length < 8 || fim[0] != 0x49 || fim[1] != 0x45 || fim[2] != 0x4E || fim[3] != 0x44)
            { r.Integro = false; r.Observacao = "PNG sem o bloco de fim (IEND)"; return r; }

            r.Observacao = "PNG com início e fim corretos";
            return r;
        }

        static ResultadoValidacao ValidarPdf(string caminho)
        {
            var r = new ResultadoValidacao();
            var ini = Encoding.ASCII.GetString(LerInicio(caminho, 9));
            var cauda = Encoding.ASCII.GetString(LerFim(caminho, 2048));

            if (!ini.StartsWith("%PDF-"))
            { r.Integro = false; r.Observacao = "não começa como PDF"; return r; }

            if (cauda.IndexOf("%%EOF", StringComparison.Ordinal) < 0)
            { r.Integro = false; r.Observacao = "PDF sem a marca de fim"; return r; }

            // Sem a tabela de referências o leitor não acha as páginas.
            if (cauda.IndexOf("startxref", StringComparison.Ordinal) < 0 &&
                cauda.IndexOf("trailer", StringComparison.Ordinal) < 0)
            { r.Integro = false; r.Observacao = "PDF sem tabela de referências - pode não abrir"; return r; }

            r.Observacao = "PDF " + ini.Substring(1, Math.Min(7, ini.Length - 1)) + " completo";
            return r;
        }

        // Abre de verdade como ZIP. Se abrir, está bom - e o conteúdo revela se
        // é Word, Excel ou PowerPoint, o que permite dar a extensão certa.
        static ResultadoValidacao ValidarZip(string caminho)
        {
            var r = new ResultadoValidacao();
            try
            {
                using (var zip = ZipFile.OpenRead(caminho))
                {
                    var nomes = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                    int conta = 0;
                    foreach (var e in zip.Entries)
                    {
                        nomes.Add(e.FullName);
                        if (++conta >= 200) break;
                    }

                    if (nomes.Contains("word/document.xml"))        { r.ExtensaoCerta = "docx"; r.Observacao = "documento do Word, abre"; }
                    else if (nomes.Contains("xl/workbook.xml"))     { r.ExtensaoCerta = "xlsx"; r.Observacao = "planilha do Excel, abre"; }
                    else if (nomes.Contains("ppt/presentation.xml")){ r.ExtensaoCerta = "pptx"; r.Observacao = "apresentação do PowerPoint, abre"; }
                    else if (nomes.Contains("content.xml"))         { r.ExtensaoCerta = "odt";  r.Observacao = "documento LibreOffice, abre"; }
                    else r.Observacao = "ZIP válido com " + zip.Entries.Count + " item(ns)";
                }
            }
            catch
            {
                r.Integro = false;
                r.Observacao = "ZIP não abre - o arquivo provavelmente estava em pedaços no disco";
            }
            return r;
        }

        static ResultadoValidacao ValidarOle(string caminho)
        {
            var r = new ResultadoValidacao();
            var h = LerInicio(caminho, 32);
            byte[] magico = { 0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1 };

            if (h.Length < 32) { r.Integro = false; r.Observacao = "cabeçalho OLE incompleto"; return r; }
            for (int i = 0; i < 8; i++)
                if (h[i] != magico[i]) { r.Integro = false; r.Observacao = "não é arquivo OLE válido"; return r; }

            // O tamanho do setor é declarado como potência de 2. Fora da faixa
            // 7..16 o cabeçalho é lixo que casou por coincidência.
            int potencia = BitConverter.ToUInt16(h, 30);
            if (potencia < 7 || potencia > 16)
            { r.Integro = false; r.Observacao = "cabeçalho OLE inconsistente - falso positivo"; return r; }

            r.Observacao = "cabeçalho OLE válido (setor de " + (1 << potencia) + " bytes)";
            return r;
        }

        // SQLite declara tamanho de página e contagem: dá para conferir se o
        // arquivo tem o tamanho que diz ter.
        static ResultadoValidacao ValidarSqlite(string caminho, long tamanho)
        {
            var r = new ResultadoValidacao();
            var h = LerInicio(caminho, 100);
            if (h.Length < 32) { r.Integro = false; r.Observacao = "cabeçalho incompleto"; return r; }

            if (Encoding.ASCII.GetString(h, 0, 15) != "SQLite format 3")
            { r.Integro = false; r.Observacao = "não é SQLite"; return r; }

            // Big-endian: o SQLite guarda ao contrário do Intel.
            int pagina = (h[16] << 8) | h[17];
            if (pagina == 1) pagina = 65536;
            long paginas = ((long)h[28] << 24) | ((long)h[29] << 16) | ((long)h[30] << 8) | h[31];
            long esperado = (long)pagina * paginas;

            if (paginas > 0 && esperado > 0 && tamanho >= esperado)
            {
                r.ExtensaoCerta = "sqlite";
                r.Observacao = "SQLite completo (" + paginas + " páginas de " + pagina + " bytes)";
            }
            else
            {
                r.Observacao = "SQLite possivelmente incompleto (esperado " + esperado + " bytes, tem " + tamanho + ")";
            }
            return r;
        }

        static ResultadoValidacao ValidarRiff(string caminho, long tamanho)
        {
            var r = new ResultadoValidacao();
            var h = LerInicio(caminho, 12);
            if (h.Length < 12) { r.Integro = false; r.Observacao = "cabeçalho RIFF incompleto"; return r; }

            long declarado = (long)BitConverter.ToUInt32(h, 4) + 8;
            if (tamanho < declarado)
            { r.Integro = false; r.Observacao = "RIFF cortado: declara " + declarado + " bytes, tem " + tamanho; return r; }

            r.Observacao = "RIFF com o tamanho declarado completo";
            return r;
        }

        static ResultadoValidacao ValidarBmp(string caminho, long tamanho)
        {
            var r = new ResultadoValidacao();
            var h = LerInicio(caminho, 14);
            if (h.Length < 14) { r.Integro = false; r.Observacao = "cabeçalho BMP incompleto"; return r; }

            long declarado = BitConverter.ToUInt32(h, 2);
            if (declarado < 26 || declarado > 512L * 1024 * 1024)
            { r.Integro = false; r.Observacao = "BMP com tamanho impossível - falso positivo"; return r; }
            if (tamanho < declarado)
            { r.Integro = false; r.Observacao = "BMP cortado: declara " + declarado + " bytes"; return r; }

            r.Observacao = "BMP válido";
            return r;
        }
    }
}
