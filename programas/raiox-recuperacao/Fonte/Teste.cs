// =============================================================================
//  Teste.cs - autoteste do motor, em modo texto.
//
//  Serve para provar que o motor funciona ANTES de encostar num disco de
//  cliente. Ele monta uma imagem de disco falsa, com arquivos de conteúdo
//  conhecido escondidos no meio de lixo aleatório, varre essa imagem e
//  confere se achou exatamente o que foi plantado - inclusive se o tamanho
//  bateu byte a byte.
//
//  Rode com:  RaioXRecuperacao.exe /autoteste
// =============================================================================
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;

namespace RaioX.Recuperacao
{
    public static class Autoteste
    {
        public static int Executar()
        {
            Console.OutputEncoding = Encoding.UTF8;
            Console.WriteLine();
            Console.WriteLine("  AUTOTESTE DO MOTOR DE RECUPERAÇÃO");
            Console.WriteLine("  ----------------------------------------------------------");

            string pasta = Path.Combine(Path.GetTempPath(), "raiox-autoteste-" + Guid.NewGuid().ToString("N").Substring(0, 8));
            Directory.CreateDirectory(pasta);

            int falhas = 0;
            try
            {
                falhas += TestarCatalogo();
                falhas += TestarScanner();
                falhas += TestarCarving(pasta);
                falhas += TestarExif(pasta);
                falhas += TestarTravaDeDestino();
            }
            finally
            {
                try { Directory.Delete(pasta, true); } catch { }
            }

            Console.WriteLine("  ----------------------------------------------------------");
            if (falhas == 0) Console.WriteLine("  TODOS OS TESTES PASSARAM.");
            else Console.WriteLine("  " + falhas + " TESTE(S) FALHARAM.");
            Console.WriteLine();
            return falhas == 0 ? 0 : 1;
        }

        static int Ok(string nome, bool passou, string detalhe = "")
        {
            Console.WriteLine("  [" + (passou ? "OK  " : "FALHA") + "] " + nome + (detalhe.Length > 0 ? "  -> " + detalhe : ""));
            return passou ? 0 : 1;
        }

        // ---------------------------------------------------------------------
        static int TestarCatalogo()
        {
            int f = 0;
            var todas = Catalogo.Todas;

            f += Ok("catálogo tem assinaturas", todas.Count > 40, todas.Count + " assinaturas");

            // A regra que mais importa: assinatura curta gera milhões de falsos
            // positivos. Nenhuma pode ter menos de 4 bytes sem confirmação.
            var curtasSemConfirmacao = todas
                .Where(a => a.Cabecalho.Length < 4 && a.Confirmacao == null)
                .Select(a => a.Nome).ToList();
            f += Ok("nenhuma assinatura curta sem confirmação",
                    curtasSemConfirmacao.Count == 0,
                    curtasSemConfirmacao.Count == 0 ? "" : string.Join(", ", curtasSemConfirmacao.ToArray()));

            // Modo rodapé exige rodapé definido, senão o motor nunca acha o fim.
            var rodapeSemRodape = todas.Where(a => a.Modo == ModoFim.Rodape && a.Rodape == null).ToList();
            f += Ok("todo modo-rodapé tem rodapé", rodapeSemRodape.Count == 0);

            foreach (var s in Catalogo.Secoes)
            {
                int n = todas.Count(a => a.Secao == s.Key);
                f += Ok("seção '" + s.Key + "' tem tipos", n > 0, n + " tipo(s)");
            }
            return f;
        }

        // ---------------------------------------------------------------------
        static int TestarScanner()
        {
            int f = 0;
            var assin = new List<Assinatura>
            {
                new Assinatura("teste", "marca A", "aaa", "DE AD BE EF"),
                new Assinatura("teste", "marca B", "bbb", "CA FE BA BE"),
            };
            var sc = new Scanner(assin);

            var buf = new byte[1000];
            // planta A em 100 e B em 500
            byte[] a = { 0xDE, 0xAD, 0xBE, 0xEF };
            byte[] b = { 0xCA, 0xFE, 0xBA, 0xBE };
            Array.Copy(a, 0, buf, 100, 4);
            Array.Copy(b, 0, buf, 500, 4);

            var achados = sc.Varrer(buf, buf.Length);
            f += Ok("scanner achou as duas marcas", achados.Count == 2, achados.Count + " achado(s)");
            f += Ok("scanner achou na posição certa",
                    achados.Any(x => x.PosicaoNoBuffer == 100) && achados.Any(x => x.PosicaoNoBuffer == 500));

            int p = Scanner.Procurar(buf, 0, buf.Length, b);
            f += Ok("busca de padrão acha a posição", p == 500, "achou em " + p);
            return f;
        }

        // ---------------------------------------------------------------------
        // Monta uma imagem com arquivos de tamanho EXATO conhecido e confere se
        // o motor devolve o mesmo tamanho. Se o tamanho bater byte a byte, a
        // lógica de achar o fim está correta.
        // ---------------------------------------------------------------------
        static int TestarCarving(string pasta)
        {
            int f = 0;
            string imagem = Path.Combine(pasta, "imagem.dd");
            var esperados = new List<KeyValuePair<string, int>>();

            var rnd = new Random(1234);

            using (var fs = new FileStream(imagem, FileMode.Create, FileAccess.Write))
            {
                Action<int> lixo = n => { var b = new byte[n]; rnd.NextBytes(b); fs.Write(b, 0, b.Length); };

                lixo(4096);

                // JPEG de tamanho conhecido: 4 (cabeçalho) + 3000 + 2 (rodapé)
                var jpeg = Assinatura.Hex("FF D8 FF E0");
                fs.Write(jpeg, 0, jpeg.Length);
                lixo(3000);
                var fimJpeg = Assinatura.Hex("FF D9");
                fs.Write(fimJpeg, 0, fimJpeg.Length);
                esperados.Add(new KeyValuePair<string, int>("jpg", 4 + 3000 + 2));

                lixo(2048);

                // PNG: 8 + 1500 + 8
                var png = Assinatura.Hex("89 50 4E 47 0D 0A 1A 0A");
                fs.Write(png, 0, png.Length);
                lixo(1500);
                var fimPng = Assinatura.Hex("49 45 4E 44 AE 42 60 82");
                fs.Write(fimPng, 0, fimPng.Length);
                esperados.Add(new KeyValuePair<string, int>("png", 8 + 1500 + 8));

                lixo(4096);

                // PDF: 5 + 2500 + 5
                var pdf = Assinatura.Hex("25 50 44 46 2D");
                fs.Write(pdf, 0, pdf.Length);
                lixo(2500);
                var fimPdf = Assinatura.Hex("25 25 45 4F 46");
                fs.Write(fimPdf, 0, fimPdf.Length);
                esperados.Add(new KeyValuePair<string, int>("pdf", 5 + 2500 + 5));

                lixo(8192);
            }

            string destino = Path.Combine(pasta, "recuperado");
            var op = new OpcoesVarredura
            {
                Origem = imagem,
                Destino = destino,
                Secoes = new List<string> { "imagens", "documentos" },
                TamanhoBloco = 8192,
                BytesPorSetor = 512,
                OrganizarPorData = false,
                UsarMetadados = false,
                Retomar = false
            };

            var motor = new MotorVarredura(op);
            motor.Executar(CancellationToken.None, null);

            var achados = motor.Recuperados;
            f += Ok("carving achou os 3 arquivos plantados", achados.Count >= 3,
                    achados.Count + " recuperado(s)");

            foreach (var e in esperados)
            {
                var r = achados.FirstOrDefault(x => x.Extensao == e.Key && x.TamanhoBytes == e.Value);
                f += Ok("tamanho exato do " + e.Key + " (" + e.Value + " bytes)", r != null,
                        r == null
                            ? "achados " + e.Key + ": " + string.Join(",", achados.Where(x => x.Extensao == e.Key).Select(x => x.TamanhoBytes.ToString()).ToArray())
                            : "bateu byte a byte");
            }

            // O PFX tem assinatura de 2 bytes com confirmação. Sem a
            // confirmação, lixo aleatório viraria milhares de arquivos.
            int pfx = achados.Count(x => x.Extensao == "pfx");
            f += Ok("confirmação barrou falso positivo de PFX", pfx == 0, pfx + " pfx gravado(s)");

            f += Ok("índice CSV foi gravado", File.Exists(Path.Combine(destino, "_indice.csv")));
            return f;
        }

        // ---------------------------------------------------------------------
        // Monta um JPEG com EXIF de data conhecida e confere se o leitor de
        // metadados devolve a data certa. É o recurso que nomeia as fotos.
        // ---------------------------------------------------------------------
        static int TestarExif(string pasta)
        {
            int f = 0;
            string arq = Path.Combine(pasta, "foto.jpg");
            var dataEsperada = new DateTime(2019, 4, 12, 14, 30, 55);

            using (var fs = new FileStream(arq, FileMode.Create, FileAccess.Write))
            {
                var bw = new BinaryWriter(fs);

                bw.Write(new byte[] { 0xFF, 0xD8 });                 // SOI

                // --- bloco APP1 com EXIF ---
                var corpo = new MemoryStream();
                var w = new BinaryWriter(corpo);

                w.Write(Encoding.ASCII.GetBytes("Exif"));            // marca
                w.Write(new byte[] { 0x00, 0x00 });

                long baseTiff = corpo.Position;                      // começo do TIFF
                w.Write(Encoding.ASCII.GetBytes("II"));              // ordem Intel
                w.Write((ushort)42);
                w.Write((uint)8);                                    // IFD0 em +8

                // IFD0 com 1 entrada: ponteiro para o IFD do Exif
                w.Write((ushort)1);
                w.Write((ushort)0x8769);                             // ExifIFDPointer
                w.Write((ushort)4);                                  // LONG
                w.Write((uint)1);
                w.Write((uint)26);                                   // onde fica o sub-IFD
                w.Write((uint)0);                                    // sem próximo IFD

                // sub-IFD do Exif, em baseTiff+26: 1 entrada, DateTimeOriginal
                string texto = "2019:04:12 14:30:55\0";
                w.Write((ushort)1);
                w.Write((ushort)0x9003);                             // DateTimeOriginal
                w.Write((ushort)2);                                  // ASCII
                w.Write((uint)texto.Length);
                w.Write((uint)44);                                   // onde fica o texto
                w.Write((uint)0);
                w.Write(Encoding.ASCII.GetBytes(texto));             // em baseTiff+44

                var dados = corpo.ToArray();
                bw.Write(new byte[] { 0xFF, 0xE1 });                 // APP1
                int tam = dados.Length + 2;
                bw.Write((byte)(tam >> 8));
                bw.Write((byte)(tam & 0xFF));
                bw.Write(dados);

                // --- corpo da "imagem" + fim ---
                bw.Write(new byte[] { 0xFF, 0xDA });                 // SOS
                bw.Write(new byte[2000]);
                bw.Write(new byte[] { 0xFF, 0xD9 });                 // EOI
                bw.Flush();
            }

            var assin = Catalogo.Todas.First(x => x.Extensao == "jpg");
            var meta = LeitorMetadados.Ler(arq, assin);

            f += Ok("EXIF: achou alguma informação", meta.TemAlgo, meta.Origem ?? "(nada)");
            f += Ok("EXIF: data da foto está correta",
                    meta.Data.HasValue && meta.Data.Value == dataEsperada,
                    meta.Data.HasValue ? meta.Data.Value.ToString("yyyy-MM-dd HH:mm:ss") : "sem data");

            string sugerido = meta.SugerirNome("jpg", 7);
            f += Ok("EXIF: nome sugerido usa a data",
                    sugerido != null && sugerido.StartsWith("2019-04-12_143055"),
                    sugerido ?? "(null)");

            var validacao = Validador.Validar(arq, assin);
            f += Ok("validador aprova JPEG completo", validacao.Integro, validacao.Observacao);

            // JPEG sem o fim correto tem que ser reprovado.
            string ruim = Path.Combine(pasta, "cortada.jpg");
            var bytes = File.ReadAllBytes(arq);
            File.WriteAllBytes(ruim, bytes.Take(bytes.Length - 2).ToArray());
            var v2 = Validador.Validar(ruim, assin);
            f += Ok("validador reprova JPEG cortado", !v2.Integro, v2.Observacao);

            return f;
        }

        // ---------------------------------------------------------------------
        static int TestarTravaDeDestino()
        {
            int f = 0;
            // Origem e destino no mesmo disco tem que ser bloqueado. Usa o
            // disco do Windows como origem e destino para provar a trava.
            string sistema = Path.GetPathRoot(Environment.GetFolderPath(Environment.SpecialFolder.Windows));
            string resultado = MotorVarredura.ConferirDestino(sistema, Path.Combine(sistema, "destino-teste"));

            bool bloqueou = resultado != null && resultado.StartsWith("BLOQUEADO");
            f += Ok("trava impede gravar no mesmo disco da origem", bloqueou,
                    resultado == null ? "NAO BLOQUEOU" : resultado.Substring(0, Math.Min(60, resultado.Length)));
            return f;
        }
    }
}
