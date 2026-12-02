// =============================================================================
//  Metadados.cs - recupera NOME e DATA de dentro do próprio arquivo.
//
//  ESTE É O DIFERENCIAL DO PROGRAMA.
//
//  Quando o índice do sistema de arquivos morre (formatação, tabela de
//  partição destruída), o nome e a pasta do arquivo vão com ele. Por isso
//  todo programa de recuperação por assinatura entrega "000483.jpg" e empurra
//  para o cliente o trabalho de abrir 8 mil arquivos para saber o que é cada
//  um. Na prática, o cliente desiste.
//
//  Mas o nome do arquivo não é o único lugar onde a informação mora. O
//  arquivo carrega metadados por dentro:
//
//    foto JPEG  -> EXIF com data e hora exata em que a foto foi tirada,
//                  marca e modelo da câmera ou do celular
//    vídeo MP4  -> a caixa 'mvhd' tem a data de criação
//    Office     -> docProps/core.xml tem título, autor e data
//    PDF        -> o dicionário /Info tem título, autor e data
//
//  Com isso o programa consegue:
//    1. devolver "2019-04-12_143055_Canon-EOS-1500D.jpg" em vez de 483.jpg;
//    2. organizar as fotos em pastas por ano e mês;
//    3. devolver "Contrato de prestação.docx" quando o Word guardou o título.
//
//  Para o cliente, isso é a diferença entre uma pasta inútil e as fotos dele
//  de volta em ordem.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Text;
using System.Text.RegularExpressions;

namespace RaioX.Recuperacao
{
    public class Metadados
    {
        public DateTime? Data;          // data de criação original
        public string Titulo;           // título do documento, se houver
        public string Autor;
        public string Equipamento;      // "Canon EOS 1500D", "iPhone 13"
        public string Origem;           // de onde a informação veio (EXIF, Office...)

        public bool TemAlgo
        {
            get { return Data.HasValue || !string.IsNullOrEmpty(Titulo) || !string.IsNullOrEmpty(Equipamento); }
        }

        /// <summary>Monta um nome de arquivo legível a partir do que foi
        /// encontrado. Sem metadados, devolve null e o chamador mantém o nome
        /// sequencial.</summary>
        public string SugerirNome(string extensao, int sequencia)
        {
            var partes = new List<string>();

            if (Data.HasValue)
                partes.Add(Data.Value.ToString("yyyy-MM-dd_HHmmss", CultureInfo.InvariantCulture));

            if (!string.IsNullOrEmpty(Titulo))
                partes.Add(Limpar(Titulo, 60));
            else if (!string.IsNullOrEmpty(Equipamento))
                partes.Add(Limpar(Equipamento, 30));

            if (partes.Count == 0) return null;

            // A sequência fica no fim para garantir nome único: duas fotos do
            // mesmo segundo existem, e sobrescrever uma seria perder dado.
            return string.Join("_", partes.ToArray()) + "_" + sequencia.ToString("D5") + "." + extensao;
        }

        /// <summary>Subpasta por ano/mês, para o cliente achar o que procura.
        /// Sem data, devolve "sem-data".</summary>
        public string SugerirSubpasta()
        {
            if (!Data.HasValue) return "sem-data";
            return Data.Value.ToString("yyyy", CultureInfo.InvariantCulture) + Path.DirectorySeparatorChar +
                   Data.Value.ToString("MM-MMMM", CultureInfo.GetCultureInfo("pt-BR"));
        }

        static string Limpar(string s, int max)
        {
            if (string.IsNullOrEmpty(s)) return "";
            var sb = new StringBuilder();
            foreach (char c in s.Trim())
            {
                if (char.IsLetterOrDigit(c) || c == ' ' || c == '-' || c == '_' || c == '.')
                    sb.Append(c == ' ' ? '-' : c);
                if (sb.Length >= max) break;
            }
            return sb.ToString().Trim('-', '.', '_');
        }
    }

    public static class LeitorMetadados
    {
        public static Metadados Ler(string caminho, Assinatura a)
        {
            var m = new Metadados();
            try
            {
                switch (a.Extensao)
                {
                    case "jpg":
                    case "jpeg":
                    case "cr2":
                    case "nef":
                    case "arw":
                    case "dng":
                        LerExif(caminho, m);
                        break;

                    case "mp4":
                    case "mov":
                    case "3gp":
                    case "m4a":
                    case "heic":
                    case "cr3":
                        LerMp4(caminho, m);
                        break;

                    case "zip":
                    case "docx":
                    case "xlsx":
                    case "pptx":
                        LerOffice(caminho, m);
                        break;

                    case "pdf":
                        LerPdf(caminho, m);
                        break;

                    case "db":
                    case "sqlite":
                        LerSqlite(caminho, m);
                        break;
                }
            }
            catch
            {
                // Metadado é bônus: se falhar, o arquivo recuperado continua
                // valendo. Nunca derrubar a recuperação por causa disto.
            }
            return m;
        }

        // ---------------------------------------------------------------------
        // EXIF: dentro do JPEG existe um bloco APP1 com uma estrutura TIFF.
        // A data em que a foto foi tirada está na tag 0x9003
        // (DateTimeOriginal); marca e modelo nas tags 0x010F e 0x0110.
        // ---------------------------------------------------------------------
        static void LerExif(string caminho, Metadados m)
        {
            using (var fs = File.OpenRead(caminho))
            {
                // Lê só o começo: o EXIF mora nos primeiros blocos.
                int quanto = (int)Math.Min(256 * 1024, fs.Length);
                var buf = new byte[quanto];
                if (fs.Read(buf, 0, quanto) < 16) return;

                int pos = 2;   // pula o SOI (FF D8)
                while (pos + 4 < buf.Length)
                {
                    if (buf[pos] != 0xFF) break;
                    byte marcador = buf[pos + 1];

                    // SOS: começou a imagem, não há mais metadado adiante.
                    if (marcador == 0xDA) break;

                    int tamanho = (buf[pos + 2] << 8) | buf[pos + 3];
                    if (tamanho < 2) break;

                    if (marcador == 0xE1 && pos + 10 < buf.Length &&
                        buf[pos + 4] == 0x45 && buf[pos + 5] == 0x78 &&
                        buf[pos + 6] == 0x69 && buf[pos + 7] == 0x66)
                    {
                        LerTiff(buf, pos + 10, Math.Min(buf.Length, pos + 2 + tamanho), m);
                        m.Origem = "EXIF da foto";
                        return;
                    }

                    pos += 2 + tamanho;
                }

                // Arquivo RAW é TIFF puro: o IFD começa no byte 0.
                if (buf.Length > 8 &&
                    ((buf[0] == 0x49 && buf[1] == 0x49) || (buf[0] == 0x4D && buf[1] == 0x4D)))
                {
                    LerTiff(buf, 0, buf.Length, m);
                    if (m.TemAlgo) m.Origem = "EXIF do RAW";
                }
            }
        }

        static void LerTiff(byte[] b, int baseTiff, int limite, Metadados m)
        {
            if (baseTiff + 8 > limite) return;

            // O TIFF declara a ordem dos bytes: "II" = Intel (invertido),
            // "MM" = Motorola (direto). Ler na ordem errada dá número absurdo.
            bool intel = (b[baseTiff] == 0x49 && b[baseTiff + 1] == 0x49);

            uint offIfd = LerU32(b, baseTiff + 4, intel);
            int ifd = baseTiff + (int)offIfd;
            if (ifd + 2 > limite) return;

            int entradas = LerU16(b, ifd, intel);
            if (entradas <= 0 || entradas > 512) return;

            int exifIfd = -1;

            for (int i = 0; i < entradas; i++)
            {
                int e = ifd + 2 + i * 12;
                if (e + 12 > limite) break;

                int tag = LerU16(b, e, intel);
                int tipo = LerU16(b, e + 2, intel);
                uint qtd = LerU32(b, e + 4, intel);

                switch (tag)
                {
                    case 0x010F: // Make
                        m.Equipamento = Juntar(LerTexto(b, baseTiff, e, tipo, qtd, intel, limite), m.Equipamento);
                        break;
                    case 0x0110: // Model
                        m.Equipamento = Juntar(m.Equipamento, LerTexto(b, baseTiff, e, tipo, qtd, intel, limite));
                        break;
                    case 0x0132: // DateTime (modificação) - vale como reserva
                        if (!m.Data.HasValue)
                            m.Data = ParseDataExif(LerTexto(b, baseTiff, e, tipo, qtd, intel, limite));
                        break;
                    case 0x8769: // ponteiro para o IFD do Exif
                        exifIfd = baseTiff + (int)LerU32(b, e + 8, intel);
                        break;
                }
            }

            // DateTimeOriginal mora no sub-IFD do Exif - é a data em que a foto
            // foi tirada de verdade, e é a que interessa ao cliente.
            if (exifIfd > 0 && exifIfd + 2 <= limite)
            {
                int n = LerU16(b, exifIfd, intel);
                if (n > 0 && n <= 512)
                {
                    for (int i = 0; i < n; i++)
                    {
                        int e = exifIfd + 2 + i * 12;
                        if (e + 12 > limite) break;
                        int tag = LerU16(b, e, intel);
                        if (tag == 0x9003 || tag == 0x9004)
                        {
                            int tipo = LerU16(b, e + 2, intel);
                            uint qtd = LerU32(b, e + 4, intel);
                            var d = ParseDataExif(LerTexto(b, baseTiff, e, tipo, qtd, intel, limite));
                            if (d.HasValue) { m.Data = d; break; }
                        }
                    }
                }
            }
        }

        static string Juntar(string a, string b)
        {
            a = (a ?? "").Trim(); b = (b ?? "").Trim();
            if (a.Length == 0) return b;
            if (b.Length == 0) return a;
            // Muita câmera repete a marca no modelo ("Canon" + "Canon EOS...").
            if (b.StartsWith(a, StringComparison.OrdinalIgnoreCase)) return b;
            return a + " " + b;
        }

        static string LerTexto(byte[] b, int baseTiff, int entrada, int tipo, uint qtd, bool intel, int limite)
        {
            if (tipo != 2) return null;             // 2 = ASCII
            if (qtd == 0 || qtd > 512) return null;

            int de;
            if (qtd <= 4) de = entrada + 8;         // cabe nos 4 bytes da entrada
            else de = baseTiff + (int)LerU32(b, entrada + 8, intel);

            if (de < 0 || de + (int)qtd > limite) return null;

            var s = Encoding.ASCII.GetString(b, de, (int)qtd);
            int z = s.IndexOf('\0');
            if (z >= 0) s = s.Substring(0, z);
            return s.Trim();
        }

        static DateTime? ParseDataExif(string s)
        {
            if (string.IsNullOrEmpty(s)) return null;
            // O EXIF usa "2019:04:12 14:30:55".
            DateTime d;
            if (DateTime.TryParseExact(s.Trim(), "yyyy:MM:dd HH:mm:ss",
                    CultureInfo.InvariantCulture, DateTimeStyles.None, out d))
                return Razoavel(d);
            if (DateTime.TryParse(s, CultureInfo.InvariantCulture, DateTimeStyles.None, out d))
                return Razoavel(d);
            return null;
        }

        /// <summary>Data fora da faixa plausível é lixo que casou por acidente.
        /// Sem este filtro, o programa criaria pastas "1904" e "2097".</summary>
        static DateTime? Razoavel(DateTime d)
        {
            if (d.Year < 1990 || d > DateTime.Now.AddDays(2)) return null;
            return d;
        }

        static int LerU16(byte[] b, int i, bool intel)
        {
            return intel ? (b[i] | (b[i + 1] << 8)) : ((b[i] << 8) | b[i + 1]);
        }

        static uint LerU32(byte[] b, int i, bool intel)
        {
            if (intel)
                return (uint)(b[i] | (b[i + 1] << 8) | (b[i + 2] << 16) | (b[i + 3] << 24));
            return (uint)((b[i] << 24) | (b[i + 1] << 16) | (b[i + 2] << 8) | b[i + 3]);
        }

        // ---------------------------------------------------------------------
        // MP4/MOV: a caixa 'mvhd' guarda a data de criação, contada em segundos
        // desde 1904 (herança do QuickTime da Apple).
        // ---------------------------------------------------------------------
        static void LerMp4(string caminho, Metadados m)
        {
            using (var fs = File.OpenRead(caminho))
            {
                int quanto = (int)Math.Min(1024 * 1024, fs.Length);
                var buf = new byte[quanto];
                if (fs.Read(buf, 0, quanto) < 32) return;

                for (int i = 0; i + 20 < buf.Length; i++)
                {
                    if (buf[i] != 'm' || buf[i + 1] != 'v' || buf[i + 2] != 'h' || buf[i + 3] != 'd') continue;

                    int p = i + 4;
                    byte versao = buf[p];
                    p += 4;   // versão (1) + flags (3)

                    long segundos;
                    if (versao == 1)
                    {
                        if (p + 8 > buf.Length) return;
                        segundos = 0;
                        for (int k = 0; k < 8; k++) segundos = (segundos << 8) | buf[p + k];
                    }
                    else
                    {
                        if (p + 4 > buf.Length) return;
                        segundos = ((long)buf[p] << 24) | ((long)buf[p + 1] << 16) | ((long)buf[p + 2] << 8) | buf[p + 3];
                    }

                    if (segundos > 0)
                    {
                        try
                        {
                            var d = new DateTime(1904, 1, 1, 0, 0, 0, DateTimeKind.Utc).AddSeconds(segundos).ToLocalTime();
                            var ok = Razoavel(d);
                            if (ok.HasValue) { m.Data = ok; m.Origem = "data de criação do vídeo"; }
                        }
                        catch { }
                    }
                    return;
                }
            }
        }

        // ---------------------------------------------------------------------
        // Office novo: docProps/core.xml tem título, autor e data. É isto que
        // permite devolver "Contrato de prestação.docx" em vez de 1274.zip.
        // ---------------------------------------------------------------------
        static void LerOffice(string caminho, Metadados m)
        {
            using (var zip = ZipFile.OpenRead(caminho))
            {
                var e = zip.GetEntry("docProps/core.xml");
                if (e == null) return;

                string xml;
                using (var sr = new StreamReader(e.Open(), Encoding.UTF8))
                    xml = sr.ReadToEnd();

                m.Titulo = PegarTag(xml, "dc:title");
                m.Autor  = PegarTag(xml, "dc:creator");

                var criado = PegarTag(xml, "dcterms:created");
                DateTime d;
                if (!string.IsNullOrEmpty(criado) &&
                    DateTime.TryParse(criado, CultureInfo.InvariantCulture, DateTimeStyles.AdjustToUniversal, out d))
                    m.Data = Razoavel(d.ToLocalTime());

                if (m.TemAlgo) m.Origem = "propriedades do documento";
            }
        }

        static string PegarTag(string xml, string tag)
        {
            var mm = Regex.Match(xml, "<" + Regex.Escape(tag) + "[^>]*>(.*?)</" + Regex.Escape(tag) + ">",
                                 RegexOptions.Singleline | RegexOptions.IgnoreCase);
            if (!mm.Success) return null;
            var v = mm.Groups[1].Value.Trim();
            return v.Length == 0 ? null : v;
        }

        // ---------------------------------------------------------------------
        // PDF: o dicionário /Info tem /Title, /Author e /CreationDate.
        // ---------------------------------------------------------------------
        static void LerPdf(string caminho, Metadados m)
        {
            using (var fs = File.OpenRead(caminho))
            {
                // O /Info costuma ficar no começo ou no fim. Lê as duas pontas.
                int quanto = (int)Math.Min(128 * 1024, fs.Length);
                var ini = new byte[quanto];
                fs.Read(ini, 0, quanto);

                string texto = Texto.Bruto(ini);

                if (fs.Length > quanto * 2)
                {
                    fs.Position = fs.Length - quanto;
                    var fim = new byte[quanto];
                    fs.Read(fim, 0, quanto);
                    texto += "\n" + Texto.Bruto(fim);
                }

                var t = Regex.Match(texto, @"/Title\s*\(((?:\\.|[^\\\)])*)\)");
                if (t.Success) m.Titulo = DesescaparPdf(t.Groups[1].Value);

                var au = Regex.Match(texto, @"/Author\s*\(((?:\\.|[^\\\)])*)\)");
                if (au.Success) m.Autor = DesescaparPdf(au.Groups[1].Value);

                // Formato: D:20190412143055-03'00'
                var dt = Regex.Match(texto, @"/CreationDate\s*\(D:(\d{14})");
                if (dt.Success)
                {
                    DateTime d;
                    if (DateTime.TryParseExact(dt.Groups[1].Value, "yyyyMMddHHmmss",
                            CultureInfo.InvariantCulture, DateTimeStyles.None, out d))
                        m.Data = Razoavel(d);
                }

                if (m.TemAlgo) m.Origem = "propriedades do PDF";
            }
        }

        static string DesescaparPdf(string s)
        {
            return s.Replace("\\(", "(").Replace("\\)", ")").Replace("\\\\", "\\").Trim();
        }

        // ---------------------------------------------------------------------
        // SQLite: dá para saber DE QUEM é o banco olhando os nomes de tabela
        // que ficam em texto puro dentro do arquivo. Saber que é o WhatsApp
        // muda tudo para o cliente.
        // ---------------------------------------------------------------------
        static void LerSqlite(string caminho, Metadados m)
        {
            using (var fs = File.OpenRead(caminho))
            {
                int quanto = (int)Math.Min(512 * 1024, fs.Length);
                var buf = new byte[quanto];
                fs.Read(buf, 0, quanto);
                string texto = Texto.Bruto(buf);

                if (texto.Contains("ZWAMESSAGE") || texto.Contains("message_ftsv2") ||
                    texto.Contains("jid_row_id") || texto.Contains("chat_row_id"))
                    m.Titulo = "WhatsApp-conversas";
                else if (texto.Contains("moz_places"))
                    m.Titulo = "Firefox-historico";
                else if (texto.Contains("urls") && texto.Contains("visits") && texto.Contains("keyword_search_terms"))
                    m.Titulo = "Chrome-historico";
                else if (texto.Contains("logins") && texto.Contains("password_value"))
                    m.Titulo = "navegador-senhas";
                else if (texto.Contains("cookies"))
                    m.Titulo = "navegador-cookies";

                if (m.TemAlgo) m.Origem = "tabelas do banco";
            }
        }
    }

    /// <summary>Le bytes como texto sem explodir em byte invalido. Usado so
    /// para procurar marcas de texto dentro de arquivo binario - cada byte
    /// vira um caractere, sem tentar interpretar codificacao.</summary>
    internal static class Texto
    {
        public static string Bruto(byte[] b)
        {
            var sb = new StringBuilder(b.Length);
            foreach (byte x in b) sb.Append((char)x);
            return sb.ToString();
        }
    }
}
