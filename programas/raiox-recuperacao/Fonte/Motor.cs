// =============================================================================
//  Motor.cs - a varredura de superfície: setor 0 até o último, sem pular nada.
//
//  Isto é o mais profundo que existe. Não há "nível mais fundo": um disco não
//  guarda linha do tempo, guarda o conteúdo atual de cada setor. Varrer todos
//  os setores, inclusive o espaço não alocado e as sobras entre partições, é
//  o máximo tecnicamente possível. O que foi sobrescrito deixou de existir
//  fisicamente, e nenhum programa no mundo traz de volta.
//
//  O QUE ESTE MOTOR FAZ DE DIFERENTE DOS PROGRAMAS DE MERCADO:
//
//  1. TOLERÂNCIA A SETOR DEFEITUOSO
//     Disco morrendo dá erro de leitura. A maioria dos programas aborta ou
//     congela. Aqui, ao errar um bloco, o motor volta e lê setor por setor
//     dentro dele, salvando os bons e anotando os ruins. É assim que se
//     recupera de um disco que está indo embora - e é justamente o disco que
//     mais aparece na bancada.
//
//  2. RETOMADA
//     Varredura de 4 TB leva muitas horas. O motor grava um ponto de parada
//     e continua de onde ficou, inclusive depois de desligar a máquina.
//
//  3. DEDUPLICAÇÃO POR CONTEÚDO
//     O mesmo arquivo aparece várias vezes no disco (cópia, cache, miniatura).
//     Sem controle, o cliente recebe 40 vezes a mesma foto. Aqui o conteúdo é
//     somado (SHA-1) e o repetido é descartado.
//
//  4. VALIDAÇÃO DE VERDADE
//     Depois de gravar, o arquivo é aberto e conferido. O cliente recebe
//     separado o que ABRE e o que está corrompido - em vez de uma pasta com
//     8 mil arquivos para ele descobrir qual presta.
//
//  5. NOME E DATA DE DENTRO DO ARQUIVO
//     Quando o índice do disco morreu, o EXIF da foto e as propriedades do
//     Office ainda têm data e título. O motor usa isso para nomear e
//     organizar por ano e mês.
//
//  ------------------------------------------------------------------
//  A ORIGEM É ABERTA SOMENTE PARA LEITURA, SEMPRE.
//  Nada é gravado no disco do cliente, em nenhuma hipótese.
//  ------------------------------------------------------------------
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Threading;

namespace RaioX.Recuperacao
{
    /// <summary>Scanner multi-assinatura. Com 60 assinaturas, varrer o buffer
    /// uma vez por assinatura seria 60 passadas. Aqui é UMA passada: para cada
    /// byte, só as assinaturas que começam com aquele byte são testadas.</summary>
    public class Scanner
    {
        readonly List<Assinatura> _assinaturas;
        readonly List<int>[] _porPrimeiroByte = new List<int>[256];
        public int MaiorCabecalho { get; private set; }

        public Scanner(List<Assinatura> assinaturas)
        {
            _assinaturas = assinaturas;
            for (int i = 0; i < 256; i++) _porPrimeiroByte[i] = new List<int>();

            for (int i = 0; i < assinaturas.Count; i++)
            {
                var a = assinaturas[i];
                _porPrimeiroByte[a.Cabecalho[0]].Add(i);
                int precisa = a.Cabecalho.Length + a.DeslocamentoCabecalho;
                if (precisa > MaiorCabecalho) MaiorCabecalho = precisa;
            }
        }

        public struct Achado
        {
            public int IndiceAssinatura;
            public int PosicaoNoBuffer;
        }

        public List<Achado> Varrer(byte[] buf, int tamanho)
        {
            var saida = new List<Achado>();

            for (int i = 0; i < tamanho; i++)
            {
                var candidatos = _porPrimeiroByte[buf[i]];
                if (candidatos.Count == 0) continue;

                for (int c = 0; c < candidatos.Count; c++)
                {
                    var a = _assinaturas[candidatos[c]];
                    byte[] cab = a.Cabecalho;
                    if (i + cab.Length > tamanho) continue;

                    int j = 1;
                    while (j < cab.Length && buf[i + j] == cab[j]) j++;
                    if (j != cab.Length) continue;

                    saida.Add(new Achado { IndiceAssinatura = candidatos[c], PosicaoNoBuffer = i });
                }
            }
            return saida;
        }

        public static int Procurar(byte[] buf, int de, int tamanho, byte[] padrao)
        {
            if (padrao == null || padrao.Length == 0) return -1;
            int fim = tamanho - padrao.Length;
            byte p0 = padrao[0];

            for (int i = Math.Max(0, de); i <= fim; i++)
            {
                if (buf[i] != p0) continue;
                int j = 1;
                while (j < padrao.Length && buf[i + j] == padrao[j]) j++;
                if (j == padrao.Length) return i;
            }
            return -1;
        }
    }

    public class ArquivoRecuperado
    {
        public string Caminho;
        public string NomeExibido;
        public string Secao;
        public string Tipo;
        public string Extensao;
        public long PosicaoNoDisco;
        public long TamanhoBytes;
        public bool FimExato;
        public bool Integro;
        public string Observacao;
        public DateTime? DataOriginal;
        public string OrigemDoNome;
    }

    public class ProgressoVarredura
    {
        public long BytesLidos;
        public long BytesTotais;
        public double MegabytesPorSegundo;
        public TimeSpan Decorrido;
        public TimeSpan Restante;
        public long PosicaoAtual;
        public int Encontrados;
        public int Gravados;
        public int Duplicados;
        public int Descartados;
        public int Corrompidos;
        public long SetoresDefeituosos;
        public string Mensagem = "";

        public int Porcento
        {
            get { return BytesTotais > 0 ? (int)Math.Min(100, 100L * BytesLidos / BytesTotais) : 0; }
        }
    }

    public class OpcoesVarredura
    {
        public string Origem;                       // \\.\PhysicalDrive2 ou imagem
        public string Destino;
        public List<string> Secoes = new List<string>();
        public List<Assinatura> Assinaturas;        // se null, monta pelas seções
        public long ComecarEm = 0;
        public long LimiteBytes = 0;                // 0 = até o fim
        public int MaxArquivos = 0;                 // 0 = sem limite
        public int TamanhoBloco = 16 * 1024 * 1024;
        public int BytesPorSetor = 512;
        public bool OrganizarPorData = true;
        public bool SepararCorrompidos = true;
        public bool UsarMetadados = true;
        public bool Retomar = true;
    }

    public class MotorVarredura
    {
        public event Action<ProgressoVarredura> AoProgredir;
        public event Action<ArquivoRecuperado> AoRecuperar;
        public event Action<string> AoRegistrar;

        readonly OpcoesVarredura _op;
        readonly ProgressoVarredura _prog = new ProgressoVarredura();
        readonly HashSet<string> _vistos = new HashSet<string>(StringComparer.Ordinal);
        readonly List<ArquivoRecuperado> _recuperados = new List<ArquivoRecuperado>();
        readonly List<string> _regioesRuins = new List<string>();

        long _posicaoDoAchado;
        Scanner _scanner;
        List<Assinatura> _assinaturas;
        string _arquivoPonto;
        string _arquivoHashes;

        public List<ArquivoRecuperado> Recuperados { get { return _recuperados; } }
        public List<string> RegioesRuins { get { return _regioesRuins; } }
        public ProgressoVarredura Progresso { get { return _prog; } }

        public MotorVarredura(OpcoesVarredura opcoes) { _op = opcoes; }

        void Log(string s)
        {
            var h = AoRegistrar;
            if (h != null) h(DateTime.Now.ToString("HH:mm:ss") + "  " + s);
        }

        public void Executar(CancellationToken cancelar, Func<bool> estaPausado)
        {
            _assinaturas = _op.Assinaturas ?? Catalogo.Selecionar(_op.Secoes);
            if (_assinaturas.Count == 0) throw new InvalidOperationException("Nenhum tipo de arquivo selecionado.");

            _scanner = new Scanner(_assinaturas);

            Directory.CreateDirectory(_op.Destino);
            _arquivoPonto = Path.Combine(_op.Destino, "_ponto-de-parada.txt");
            _arquivoHashes = Path.Combine(_op.Destino, "_conteudos-vistos.txt");

            long posicao = AlinharBaixo(_op.ComecarEm, _op.BytesPorSetor);

            if (_op.Retomar) posicao = Math.Max(posicao, CarregarPonto());

            // Abre DUAS vezes: um fluxo para a leitura sequencial e outro para
            // ir buscar o fim de cada arquivo achado. Com um só, cada arquivo
            // encontrado obrigaria a reposicionar e perder o fluxo sequencial,
            // o que em disco mecânico derruba a velocidade pela metade.
            using (var fluxo = AbrirSomenteLeitura(_op.Origem))
            using (var fluxoBusca = AbrirSomenteLeitura(_op.Origem))
            {
                long total = _op.LimiteBytes > 0
                    ? _op.ComecarEm + _op.LimiteBytes
                    : TamanhoDaOrigem(_op.Origem, fluxo);

                _prog.BytesTotais = Math.Max(0, total - _op.ComecarEm);

                Log("origem: " + _op.Origem);
                Log("tamanho a varrer: " + Formato.Tamanho(_prog.BytesTotais));
                Log("tipos procurados: " + _assinaturas.Count + " assinaturas em " +
                    string.Join(", ", _assinaturas.Select(a => a.Secao).Distinct().ToArray()));
                if (posicao > _op.ComecarEm)
                    Log("RETOMANDO de " + Formato.Tamanho(posicao) + " (ponto de parada encontrado)");

                int bloco = AlinharCima(_op.TamanhoBloco, _op.BytesPorSetor);
                var buf = new byte[bloco];
                int recuoSeguro = AlinharCima(_scanner.MaiorCabecalho + 16, _op.BytesPorSetor);

                var relogio = System.Diagnostics.Stopwatch.StartNew();
                var ultimoAviso = DateTime.MinValue;
                var ultimoPonto = DateTime.Now;

                while (posicao < total)
                {
                    cancelar.ThrowIfCancellationRequested();

                    while (estaPausado != null && estaPausado())
                    {
                        Thread.Sleep(250);
                        cancelar.ThrowIfCancellationRequested();
                    }

                    int querLer = (int)Math.Min(bloco, total - posicao);
                    querLer = AlinharCima(querLer, _op.BytesPorSetor);

                    int lido = LerTolerante(fluxo, posicao, buf, querLer);
                    if (lido <= 0)
                    {
                        // Nem setor por setor deu: pula o bloco e segue. Em disco
                        // ruim, insistir aqui é perder a varredura inteira.
                        Log("bloco ilegível em " + Formato.Tamanho(posicao) + " - pulando");
                        _regioesRuins.Add(posicao + "-" + (posicao + querLer));
                        posicao += querLer;
                        continue;
                    }

                    var achados = _scanner.Varrer(buf, lido);

                    foreach (var h in achados)
                    {
                        cancelar.ThrowIfCancellationRequested();
                        if (_op.MaxArquivos > 0 && _prog.Gravados >= _op.MaxArquivos) break;

                        var a = _assinaturas[h.IndiceAssinatura];
                        long inicioArquivo = posicao + h.PosicaoNoBuffer - a.DeslocamentoCabecalho;
                        if (inicioArquivo < 0) continue;

                        TratarAchado(fluxoBusca, a, inicioArquivo);
                    }

                    _prog.BytesLidos += lido;
                    _prog.PosicaoAtual = posicao;

                    // Recua o tamanho do maior cabeçalho para não perder uma
                    // assinatura partida entre dois blocos.
                    if (lido == querLer && recuoSeguro < lido) posicao += (lido - recuoSeguro);
                    else posicao += lido;

                    if ((DateTime.Now - ultimoAviso).TotalMilliseconds >= 400)
                    {
                        ultimoAviso = DateTime.Now;
                        AtualizarProgresso(relogio);
                    }

                    if ((DateTime.Now - ultimoPonto).TotalSeconds >= 20)
                    {
                        ultimoPonto = DateTime.Now;
                        SalvarPonto(posicao);
                    }

                    if (_op.MaxArquivos > 0 && _prog.Gravados >= _op.MaxArquivos)
                    {
                        Log("limite de " + _op.MaxArquivos + " arquivo(s) alcançado - parando");
                        break;
                    }
                }

                AtualizarProgresso(relogio);
                SalvarPonto(posicao);
            }

            GravarIndice();
            Log("FIM. " + _prog.Gravados + " arquivo(s) recuperado(s), " +
                _prog.Corrompidos + " corrompido(s), " + _prog.Duplicados + " duplicado(s).");
        }

        // ---------------------------------------------------------------------
        void TratarAchado(FileStream fluxoBusca, Assinatura a, long inicio)
        {
            try
            {
                // Segunda marca, quando a assinatura tem uma. Barra o falso
                // positivo ANTES de contar como achado.
                if (a.Confirmacao != null && !Confirmar(fluxoBusca, a, inicio))
                {
                    _prog.Descartados++;
                    return;
                }

                _prog.Encontrados++;

                bool fimExato;
                long tamanho = DescobrirTamanho(fluxoBusca, a, inicio, out fimExato);

                if (tamanho <= 0)
                {
                    // Cabeçalho sem rodapé dentro do limite é falso positivo,
                    // não arquivo cortado. Gravar truncado aqui enche o destino
                    // de lixo e esconde o que foi recuperado de bom.
                    _prog.Encontrados--;
                    _prog.Descartados++;
                    return;
                }

                if (tamanho < a.TamanhoMinimo) { _prog.Descartados++; _prog.Encontrados--; return; }

                _posicaoDoAchado = inicio;
                Gravar(fluxoBusca, a, inicio, tamanho, fimExato);
            }
            catch (OperationCanceledException) { throw; }
            catch (Exception ex)
            {
                Log("erro em " + Formato.Tamanho(inicio) + " (" + a.Extensao + "): " + ex.Message);
            }
        }

        void Gravar(FileStream fluxo, Assinatura a, long inicio, long tamanho, bool fimExato)
        {
            // Grava primeiro num arquivo temporário: só depois de validar e
            // somar o conteúdo é que ele recebe o nome e o lugar definitivos.
            string temp = Path.Combine(_op.Destino, "_parcial.tmp");
            string hash;

            using (var sha = SHA1.Create())
            using (var saida = new FileStream(temp, FileMode.Create, FileAccess.Write, FileShare.None, 1 << 20))
            {
                long restante = tamanho;
                long pos = inicio;
                var pedaco = new byte[1 << 20];

                while (restante > 0)
                {
                    int quanto = (int)Math.Min(pedaco.Length, restante);
                    int lido = LerTolerante(fluxo, pos, pedaco, AlinharCima(quanto, _op.BytesPorSetor));
                    if (lido <= 0) break;

                    int usar = (int)Math.Min(lido, restante);
                    saida.Write(pedaco, 0, usar);
                    sha.TransformBlock(pedaco, 0, usar, null, 0);

                    pos += usar;
                    restante -= usar;
                    if (lido < quanto) break;   // fim da origem
                }

                sha.TransformFinalBlock(new byte[0], 0, 0);
                hash = BitConverter.ToString(sha.Hash).Replace("-", "");
            }

            // O mesmo arquivo aparece várias vezes no disco. Sem este controle,
            // o cliente recebe 40 cópias da mesma foto.
            if (!_vistos.Add(hash))
            {
                File.Delete(temp);
                _prog.Duplicados++;
                return;
            }

            var validacao = Validador.Validar(temp, a);

            Metadados meta = null;
            if (_op.UsarMetadados && validacao.Integro)
                meta = LeitorMetadados.Ler(temp, a);

            string extensao = validacao.ExtensaoCerta ?? a.Extensao;
            string destinoFinal = MontarCaminho(a, extensao, meta, validacao.Integro);

            Directory.CreateDirectory(Path.GetDirectoryName(destinoFinal));
            if (File.Exists(destinoFinal)) destinoFinal = NomeLivre(destinoFinal);
            File.Move(temp, destinoFinal);

            if (meta != null && meta.Data.HasValue)
            {
                // Devolve a data original ao arquivo: assim o cliente pode
                // ordenar as fotos por data no Explorer do Windows.
                try
                {
                    File.SetCreationTime(destinoFinal, meta.Data.Value);
                    File.SetLastWriteTime(destinoFinal, meta.Data.Value);
                }
                catch { }
            }

            var rec = new ArquivoRecuperado
            {
                Caminho = destinoFinal,
                NomeExibido = Path.GetFileName(destinoFinal),
                Secao = a.Secao,
                Tipo = a.Nome,
                Extensao = extensao,
                PosicaoNoDisco = inicio,
                TamanhoBytes = tamanho,
                FimExato = fimExato,
                Integro = validacao.Integro,
                Observacao = validacao.Observacao,
                DataOriginal = meta != null ? meta.Data : null,
                OrigemDoNome = meta != null ? meta.Origem : null
            };

            _recuperados.Add(rec);
            _prog.Gravados++;
            if (!validacao.Integro) _prog.Corrompidos++;

            var h2 = AoRecuperar;
            if (h2 != null) h2(rec);
        }

        string MontarCaminho(Assinatura a, string extensao, Metadados meta, bool integro)
        {
            var partes = new List<string> { _op.Destino };

            // Corrompido vai para pasta separada. É o que permite entregar ao
            // cliente "estes 3.200 abrem" e "estes 800 estão danificados", em
            // vez de misturar e deixar ele descobrir.
            if (_op.SepararCorrompidos && !integro) partes.Add("_danificados");

            partes.Add(a.Secao);
            partes.Add(extensao);

            if (_op.OrganizarPorData && meta != null && meta.Data.HasValue)
                partes.Add(meta.SugerirSubpasta());

            string pasta = Path.Combine(partes.ToArray());

            string nome = null;
            if (meta != null) nome = meta.SugerirNome(extensao, _prog.Gravados + 1);
            if (nome == null)
            {
                // Sem metadado, o nome leva a posicao no disco. Nao e bonito,
                // mas e rastreavel: da para voltar ao setor exato se precisar
                // conferir o arquivo depois.
                nome = (_prog.Gravados + 1).ToString("D6", CultureInfo.InvariantCulture) +
                       "_pos" + _posicaoDoAchado.ToString(CultureInfo.InvariantCulture) + "." + extensao;
            }

            return Path.Combine(pasta, nome);
        }

        static string NomeLivre(string caminho)
        {
            string pasta = Path.GetDirectoryName(caminho);
            string baseNome = Path.GetFileNameWithoutExtension(caminho);
            string ext = Path.GetExtension(caminho);
            for (int i = 2; i < 100000; i++)
            {
                string tentativa = Path.Combine(pasta, baseNome + "(" + i + ")" + ext);
                if (!File.Exists(tentativa)) return tentativa;
            }
            return caminho + ".dup";
        }

        // ---------------------------------------------------------------------
        bool Confirmar(FileStream fluxo, Assinatura a, long inicio)
        {
            var bloco = LerRegiao(fluxo, inicio + a.DeslocamentoConfirmacao, a.Confirmacao.Length);
            if (bloco == null || bloco.Length < a.Confirmacao.Length) return false;
            for (int i = 0; i < a.Confirmacao.Length; i++)
                if (bloco[i] != a.Confirmacao[i]) return false;
            return true;
        }

        long DescobrirTamanho(FileStream fluxo, Assinatura a, long inicio, out bool fimExato)
        {
            fimExato = false;

            switch (a.Modo)
            {
                case ModoFim.Riff:
                {
                    var cab = LerRegiao(fluxo, inicio, 12);
                    if (cab == null || cab.Length < 8) return 0;
                    long tam = (long)BitConverter.ToUInt32(cab, 4) + 8;
                    if (tam < a.TamanhoMinimo || tam > a.TamanhoMaximo) return 0;
                    fimExato = true;
                    return tam;
                }

                case ModoFim.Mp4:
                {
                    // MP4 é uma sequência de caixas; cada uma declara o próprio
                    // tamanho nos 4 primeiros bytes, em ordem invertida. Somando
                    // as caixas descobre-se o fim exato - é o que faz o vídeo
                    // sair inteiro em vez de cortado no limite.
                    long pos = inicio;
                    long soma = 0;
                    int caixas = 0;

                    while (soma < a.TamanhoMaximo && caixas < 10000)
                    {
                        var cab = LerRegiao(fluxo, pos, 8);
                        if (cab == null || cab.Length < 8) break;

                        long tamCaixa = ((long)cab[0] << 24) | ((long)cab[1] << 16) | ((long)cab[2] << 8) | cab[3];
                        string tipo = Encoding.ASCII.GetString(cab, 4, 4);

                        bool tipoValido = tipo.All(c => (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
                                                        (c >= '0' && c <= '9') || c == ' ');
                        if (!tipoValido) break;

                        if (tamCaixa == 1)
                        {
                            // Caixa grande: o tamanho real vem em 8 bytes depois.
                            var g = LerRegiao(fluxo, pos + 8, 8);
                            if (g == null || g.Length < 8) break;
                            tamCaixa = 0;
                            for (int k = 0; k < 8; k++) tamCaixa = (tamCaixa << 8) | g[k];
                        }
                        else if (tamCaixa == 0)
                        {
                            // "até o fim do arquivo": não há mais o que somar.
                            soma = a.TamanhoMaximo;
                            break;
                        }

                        if (tamCaixa < 8 || tamCaixa > a.TamanhoMaximo) break;

                        soma += tamCaixa;
                        pos += tamCaixa;
                        caixas++;
                    }

                    if (soma >= a.TamanhoMinimo)
                    {
                        fimExato = (caixas > 1 && soma < a.TamanhoMaximo);
                        return Math.Min(soma, a.TamanhoMaximo);
                    }
                    return 0;
                }

                case ModoFim.Rodape:
                {
                    long pos = inicio;
                    long limite = inicio + a.TamanhoMaximo;
                    int passo = 1 << 20;
                    int sobra = a.Rodape.Length - 1;

                    while (pos < limite)
                    {
                        int quanto = (int)Math.Min(passo, limite - pos);
                        var buf = LerRegiao(fluxo, pos, quanto);
                        if (buf == null || buf.Length < a.Rodape.Length) return 0;

                        // No primeiro bloco pula o próprio cabeçalho, senão um
                        // rodapé parecido com o cabeçalho confundiria.
                        int de = (pos == inicio) ? a.Cabecalho.Length : 0;

                        int achou = Scanner.Procurar(buf, de, buf.Length, a.Rodape);
                        if (achou >= 0)
                        {
                            fimExato = true;
                            return (pos - inicio) + achou + a.Rodape.Length;
                        }

                        if (buf.Length < quanto) return 0;      // fim da origem
                        pos += Math.Max(1, buf.Length - sobra);
                    }
                    return 0;
                }

                default:
                    // 'Fixo': não há como saber o fim. Grava até o limite.
                    return a.TamanhoMaximo;
            }
        }

        // ---------------------------------------------------------------------
        // Leitura alinhada ao setor. Disco cru só aceita leitura em múltiplos
        // do setor e a partir de posição múltipla do setor: pedir 100 bytes a
        // partir da posição 37 simplesmente falha.
        // ---------------------------------------------------------------------
        byte[] LerRegiao(FileStream fluxo, long posicao, int tamanho)
        {
            int setor = _op.BytesPorSetor;
            long inicio = AlinharBaixo(posicao, setor);
            int desloc = (int)(posicao - inicio);
            int total = AlinharCima(desloc + tamanho, setor);

            var buf = new byte[total];
            int lido = LerTolerante(fluxo, inicio, buf, total);
            if (lido <= desloc) return null;

            int uteis = Math.Min(tamanho, lido - desloc);
            var saida = new byte[uteis];
            Array.Copy(buf, desloc, saida, 0, uteis);
            return saida;
        }

        /// <summary>Lê com tolerância a setor defeituoso: se o bloco falha,
        /// volta e lê setor por setor, salvando os bons e zerando os ruins.
        /// É isso que permite trabalhar num disco que está morrendo - e é
        /// justamente esse o disco que chega na bancada.</summary>
        int LerTolerante(FileStream fluxo, long posicao, byte[] destino, int quanto)
        {
            try
            {
                fluxo.Position = posicao;
                int lido = 0;
                while (lido < quanto)
                {
                    int n = fluxo.Read(destino, lido, quanto - lido);
                    if (n <= 0) break;
                    lido += n;
                }
                return lido;
            }
            catch (IOException)
            {
                return LerSetorPorSetor(fluxo, posicao, destino, quanto);
            }
            catch (UnauthorizedAccessException)
            {
                return LerSetorPorSetor(fluxo, posicao, destino, quanto);
            }
        }

        int LerSetorPorSetor(FileStream fluxo, long posicao, byte[] destino, int quanto)
        {
            int setor = _op.BytesPorSetor;
            int salvos = 0;
            int ruinsSeguidos = 0;
            long inicioRuim = -1;

            for (int off = 0; off + setor <= quanto; off += setor)
            {
                try
                {
                    fluxo.Position = posicao + off;
                    int lido = 0;
                    while (lido < setor)
                    {
                        int n = fluxo.Read(destino, off + lido, setor - lido);
                        if (n <= 0) break;
                        lido += n;
                    }
                    if (lido < setor)
                    {
                        Array.Clear(destino, off + lido, setor - lido);
                        break;
                    }
                    salvos = off + setor;

                    if (inicioRuim >= 0)
                    {
                        _regioesRuins.Add(inicioRuim + "-" + (posicao + off));
                        inicioRuim = -1;
                    }
                    ruinsSeguidos = 0;
                }
                catch
                {
                    // Setor ruim: zera e segue. O arquivo que depender dele sai
                    // com um pedaço vazio, mas o resto da varredura continua.
                    Array.Clear(destino, off, setor);
                    _prog.SetoresDefeituosos++;
                    if (inicioRuim < 0) inicioRuim = posicao + off;
                    ruinsSeguidos++;
                    salvos = off + setor;

                    if (ruinsSeguidos == 64)
                        Log("região com muitos setores defeituosos em " + Formato.Tamanho(posicao + off) +
                            " - o disco pode estar morrendo; considere clonar antes de insistir");
                }
            }

            if (inicioRuim >= 0) _regioesRuins.Add(inicioRuim + "-" + (posicao + salvos));
            return salvos;
        }

        // ---------------------------------------------------------------------
        static FileStream AbrirSomenteLeitura(string caminho)
        {
            // FileShare.ReadWrite é necessário porque o Windows mantém o disco
            // aberto. Isso NÃO dá permissão de escrita: o FileAccess continua
            // Read, e o fluxo é incapaz de gravar.
            return new FileStream(caminho, FileMode.Open, FileAccess.Read, FileShare.ReadWrite,
                                  1 << 20, FileOptions.SequentialScan);
        }

        static long TamanhoDaOrigem(string origem, FileStream fluxo)
        {
            // Para imagem em arquivo, o próprio fluxo sabe o tamanho.
            if (!origem.StartsWith(@"\\.\", StringComparison.Ordinal))
            {
                try { return fluxo.Length; } catch { }
            }

            // Para disco cru, pergunta ao driver.
            long doDriver = Discos.TamanhoReal(origem, 0);
            if (doDriver > 0) return doDriver;

            try { return fluxo.Length; } catch { }
            return long.MaxValue;
        }

        static long AlinharBaixo(long v, int setor) { return (v / setor) * setor; }
        static int AlinharCima(int v, int setor) { return ((v + setor - 1) / setor) * setor; }

        void AtualizarProgresso(System.Diagnostics.Stopwatch relogio)
        {
            _prog.Decorrido = relogio.Elapsed;
            double seg = relogio.Elapsed.TotalSeconds;
            _prog.MegabytesPorSegundo = seg > 0 ? (_prog.BytesLidos / 1048576.0) / seg : 0;

            if (_prog.MegabytesPorSegundo > 0.01 && _prog.BytesTotais > _prog.BytesLidos)
            {
                double faltamMb = (_prog.BytesTotais - _prog.BytesLidos) / 1048576.0;
                _prog.Restante = TimeSpan.FromSeconds(faltamMb / _prog.MegabytesPorSegundo);
            }
            else _prog.Restante = TimeSpan.Zero;

            var h = AoProgredir;
            if (h != null) h(_prog);
        }

        // ---------------------------------------------------------------------
        // Retomada. Varredura de 4 TB leva muitas horas; poder parar e
        // continuar depois é a diferença entre usável e inviável.
        // ---------------------------------------------------------------------
        void SalvarPonto(long posicao)
        {
            try
            {
                File.WriteAllText(_arquivoPonto,
                    "origem=" + _op.Origem + Environment.NewLine +
                    "posicao=" + posicao + Environment.NewLine +
                    "gravados=" + _prog.Gravados + Environment.NewLine +
                    "quando=" + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + Environment.NewLine,
                    Encoding.UTF8);

                File.WriteAllLines(_arquivoHashes, _vistos.ToArray(), Encoding.ASCII);
            }
            catch { }
        }

        long CarregarPonto()
        {
            try
            {
                if (!File.Exists(_arquivoPonto)) return 0;

                long posicao = 0;
                string origemAnterior = null;

                foreach (var linha in File.ReadAllLines(_arquivoPonto))
                {
                    if (linha.StartsWith("origem=", StringComparison.Ordinal))
                        origemAnterior = linha.Substring(7);
                    else if (linha.StartsWith("posicao=", StringComparison.Ordinal))
                        long.TryParse(linha.Substring(8), out posicao);
                }

                // Ponto de parada de OUTRO disco não serve: retomar no meio de
                // um disco diferente pularia metade dele sem varrer.
                if (origemAnterior != null && origemAnterior != _op.Origem)
                {
                    Log("ponto de parada é de outra origem - começando do zero");
                    return 0;
                }

                if (File.Exists(_arquivoHashes))
                    foreach (var h in File.ReadAllLines(_arquivoHashes))
                        if (h.Length > 0) _vistos.Add(h);

                return posicao;
            }
            catch { return 0; }
        }

        void GravarIndice()
        {
            try
            {
                string csv = Path.Combine(_op.Destino, "_indice.csv");
                var sb = new StringBuilder();
                sb.AppendLine("Arquivo;Secao;Tipo;Extensao;Bytes;PosicaoNoDisco;FimExato;Integro;DataOriginal;OrigemDoNome;Observacao");

                foreach (var r in _recuperados)
                {
                    sb.AppendLine(string.Join(";", new[]
                    {
                        Csv(r.Caminho), Csv(r.Secao), Csv(r.Tipo), Csv(r.Extensao),
                        r.TamanhoBytes.ToString(CultureInfo.InvariantCulture),
                        r.PosicaoNoDisco.ToString(CultureInfo.InvariantCulture),
                        r.FimExato ? "sim" : "nao",
                        r.Integro ? "sim" : "NAO",
                        r.DataOriginal.HasValue ? r.DataOriginal.Value.ToString("yyyy-MM-dd HH:mm:ss") : "",
                        Csv(r.OrigemDoNome), Csv(r.Observacao)
                    }));
                }
                File.WriteAllText(csv, sb.ToString(), Encoding.UTF8);

                if (_regioesRuins.Count > 0)
                {
                    File.WriteAllLines(Path.Combine(_op.Destino, "_setores-defeituosos.txt"),
                        _regioesRuins.ToArray(), Encoding.ASCII);
                }
            }
            catch (Exception ex) { Log("não consegui gravar o índice: " + ex.Message); }
        }

        static string Csv(string s)
        {
            if (string.IsNullOrEmpty(s)) return "";
            return "\"" + s.Replace("\"", "\"\"") + "\"";
        }

        // ---------------------------------------------------------------------
        /// <summary>A trava que protege o trabalho: nunca gravar no disco de
        /// onde se está lendo. Esse é o erro que mais destrói dados em
        /// recuperação amadora - cada arquivo recuperado sobrescreveria outros
        /// ainda não recuperados, porque eles moram justamente no espaço livre.
        /// </summary>
        public static string ConferirDestino(string origem, string destino)
        {
            int discoOrigem = -1;
            if (origem.StartsWith(@"\\.\PhysicalDrive", StringComparison.OrdinalIgnoreCase))
                int.TryParse(origem.Substring(@"\\.\PhysicalDrive".Length), out discoOrigem);
            else if (origem.StartsWith(@"\\.\", StringComparison.Ordinal) && origem.Length >= 6)
                discoOrigem = Discos.DiscoDaLetra(origem.Substring(4, 1));
            else
                discoOrigem = Discos.DiscoDaLetra(Path.GetPathRoot(origem));

            int discoDestino = Discos.DiscoDaLetra(Path.GetPathRoot(destino));

            if (discoOrigem < 0 || discoDestino < 0)
                return "AVISO: não consegui confirmar em quais discos físicos estão a origem e o destino. " +
                       "Confira na mão: o destino TEM que ser outro disco.";

            if (discoOrigem == discoDestino)
                return "BLOQUEADO: a origem e o destino estão no MESMO disco físico (disco " + discoOrigem +
                       "). Gravar aí sobrescreve justamente o espaço livre onde moram os arquivos apagados - " +
                       "cada arquivo recuperado destruiria outros ainda não recuperados. Use outro disco, " +
                       "um HD externo ou um pendrive.";

            return null;   // tudo certo
        }
    }
}
