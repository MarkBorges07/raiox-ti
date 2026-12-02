// =============================================================================
//  JanelaPrincipal.cs - a janela do programa.
//
//  Organizada na ordem do trabalho real, em abas numeradas, para não ter como
//  fazer na ordem errada:
//
//    1. Disco        escolhe o disco e diz se VALE tentar (avaliação honesta)
//    2. O que buscar escolhe as seções: fotos, documentos, vídeos, músicas...
//    3. Varredura    destino, opções, e o botão de começar
//    4. Resultados   o que foi recuperado, separando o que ABRE do que não
//    Registro        o diário da varredura, para anexar ao laudo
//
//  A varredura roda numa thread separada: a janela continua respondendo, com
//  pausa e parada de verdade. Programa que congela durante 6 horas de
//  varredura é programa que o técnico não consegue usar.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;
using System.Windows.Forms;

namespace RaioX.Recuperacao
{
    public class JanelaPrincipal : Form
    {
        // ---- aba 1
        ListView _lvDiscos;
        TextBox _txtAvaliacao;
        Button _btnAtualizar;
        Label _lblChance;

        // ---- aba 2
        CheckedListBox _clbSecoes;
        Label _lblTipos;
        Button _btnTudo, _btnNada;

        // ---- aba 3
        TextBox _txtDestino;
        Button _btnEscolherDestino;
        CheckBox _chkOrganizarData, _chkSepararRuins, _chkMetadados, _chkRetomar;
        NumericUpDown _numLimiteGB, _numMaxArquivos;
        Button _btnIniciar, _btnPausar, _btnParar;
        ProgressBar _barra;
        Label _lblProgresso, _lblContadores, _lblVelocidade;

        // ---- aba 4
        ListView _lvResultados;
        Label _lblResumo;
        Button _btnAbrirPasta, _btnRelatorio;

        // ---- registro
        TextBox _txtLog;

        TabControl _abas;
        StatusStrip _status;
        StatusStripStatusLabel _statusTexto;

        List<Dispositivo> _discos = new List<Dispositivo>();
        MotorVarredura _motor;
        Thread _thread;
        CancellationTokenSource _cancelar;
        volatile bool _pausado;
        bool _rodando;
        DateTime _inicioVarredura;

        public JanelaPrincipal()
        {
            Text = "Raio-X Recuperação de Dados";
            Width = 1120;
            Height = 780;
            StartPosition = FormStartPosition.CenterScreen;
            MinimumSize = new Size(900, 640);
            Font = new Font("Segoe UI", 9f);

            MontarInterface();
            AtualizarDiscos();
        }

        // =====================================================================
        void MontarInterface()
        {
            _abas = new TabControl { Dock = DockStyle.Fill, Padding = new Point(14, 6) };

            _abas.TabPages.Add(AbaDisco());
            _abas.TabPages.Add(AbaSecoes());
            _abas.TabPages.Add(AbaVarredura());
            _abas.TabPages.Add(AbaResultados());
            _abas.TabPages.Add(AbaRegistro());

            _status = new StatusStrip();
            _statusTexto = new StatusStripStatusLabel("Pronto. Comece escolhendo o disco na aba 1.");
            _status.Items.Add(_statusTexto);

            Controls.Add(_abas);
            Controls.Add(_status);
        }

        // ---------------------------------------------------------------------
        TabPage AbaDisco()
        {
            var aba = new TabPage("1. Disco");
            var layout = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, RowCount = 4, Padding = new Padding(10) };
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 44));
            layout.RowStyles.Add(new RowStyle(SizeType.Percent, 50));
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 34));
            layout.RowStyles.Add(new RowStyle(SizeType.Percent, 50));

            var topo = new Panel { Dock = DockStyle.Fill };
            var aviso = new Label
            {
                Text = "Ligue o disco do cliente por case USB ou cabo SATA. Ele aparece como disco secundário — " +
                       "é assim que se trabalha, porque o Windows não grava nele.",
                Dock = DockStyle.Fill, AutoSize = false, ForeColor = Color.FromArgb(80, 80, 80)
            };
            _btnAtualizar = new Button { Text = "Atualizar lista", Width = 130, Height = 26, Dock = DockStyle.Right };
            _btnAtualizar.Click += (s, e) => AtualizarDiscos();
            topo.Controls.Add(aviso);
            topo.Controls.Add(_btnAtualizar);
            layout.Controls.Add(topo);

            _lvDiscos = new ListView
            {
                Dock = DockStyle.Fill, View = View.Details, FullRowSelect = true,
                MultiSelect = false, HideSelection = false, GridLines = true
            };
            _lvDiscos.Columns.Add("Disco", 60);
            _lvDiscos.Columns.Add("Modelo", 230);
            _lvDiscos.Columns.Add("Tipo", 90);
            _lvDiscos.Columns.Add("Ligação", 80);
            _lvDiscos.Columns.Add("Tamanho", 90);
            _lvDiscos.Columns.Add("Partições", 190);
            _lvDiscos.Columns.Add("Chance de recuperar", 150);
            _lvDiscos.SelectedIndexChanged += (s, e) => MostrarAvaliacao();
            layout.Controls.Add(_lvDiscos);

            _lblChance = new Label
            {
                Dock = DockStyle.Fill, Font = new Font("Segoe UI", 12f, FontStyle.Bold),
                TextAlign = ContentAlignment.MiddleLeft, Text = "Selecione um disco acima."
            };
            layout.Controls.Add(_lblChance);

            _txtAvaliacao = new TextBox
            {
                Dock = DockStyle.Fill, Multiline = true, ReadOnly = true,
                ScrollBars = ScrollBars.Vertical, BackColor = Color.White
            };
            layout.Controls.Add(_txtAvaliacao);

            aba.Controls.Add(layout);
            return aba;
        }

        TabPage AbaSecoes()
        {
            var aba = new TabPage("2. O que buscar");
            var layout = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, RowCount = 4, Padding = new Padding(10) };
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 50));
            layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 36));
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 60));

            layout.Controls.Add(new Label
            {
                Dock = DockStyle.Fill,
                Text = "Marque o que o cliente quer de volta. Buscar só o necessário deixa a varredura " +
                       "MUITO mais rápida — e o resultado mais limpo."
            });

            _clbSecoes = new CheckedListBox { Dock = DockStyle.Fill, CheckOnClick = true, Font = new Font("Segoe UI", 10f) };
            foreach (var s in Catalogo.Secoes)
            {
                int n = Catalogo.Todas.Count(a => a.Secao == s.Key);
                _clbSecoes.Items.Add(new ItemSecao(s.Key, s.Value + "   (" + n + " tipos de arquivo)"), true);
            }
            _clbSecoes.ItemCheck += (s, e) => BeginInvoke((Action)ContarTipos);
            layout.Controls.Add(_clbSecoes);

            var botoes = new Panel { Dock = DockStyle.Fill };
            _btnTudo = new Button { Text = "Marcar tudo", Width = 120, Height = 26, Left = 0, Top = 4 };
            _btnNada = new Button { Text = "Desmarcar tudo", Width = 130, Height = 26, Left = 128, Top = 4 };
            _btnTudo.Click += (s, e) => { for (int i = 0; i < _clbSecoes.Items.Count; i++) _clbSecoes.SetItemChecked(i, true); };
            _btnNada.Click += (s, e) => { for (int i = 0; i < _clbSecoes.Items.Count; i++) _clbSecoes.SetItemChecked(i, false); };
            botoes.Controls.Add(_btnTudo);
            botoes.Controls.Add(_btnNada);
            layout.Controls.Add(botoes);

            _lblTipos = new Label { Dock = DockStyle.Fill, ForeColor = Color.FromArgb(60, 90, 160) };
            layout.Controls.Add(_lblTipos);

            aba.Controls.Add(layout);
            ContarTipos();
            return aba;
        }

        TabPage AbaVarredura()
        {
            var aba = new TabPage("3. Varredura");
            var layout = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, RowCount = 6, Padding = new Padding(10) };
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 70));   // destino
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 120));  // opcoes
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 70));   // limites
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 48));   // botoes
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 110));  // progresso
            layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));   // sobra

            // ---- destino
            var pDestino = new GroupBox { Text = "Onde gravar o que for recuperado", Dock = DockStyle.Fill };
            _txtDestino = new TextBox { Left = 10, Top = 24, Width = 760 };
            _btnEscolherDestino = new Button { Text = "Escolher pasta...", Left = 778, Top = 22, Width = 130, Height = 25 };
            _btnEscolherDestino.Click += (s, e) => EscolherDestino();
            pDestino.Controls.Add(_txtDestino);
            pDestino.Controls.Add(_btnEscolherDestino);
            layout.Controls.Add(pDestino);

            // ---- opcoes
            var pOpcoes = new GroupBox { Text = "Como entregar", Dock = DockStyle.Fill };
            _chkOrganizarData = new CheckBox
            {
                Text = "Organizar por ano e mês, usando a data de dentro do arquivo (EXIF da foto, data do vídeo)",
                Left = 12, Top = 22, Width = 880, Checked = true
            };
            _chkMetadados = new CheckBox
            {
                Text = "Dar nome de verdade usando os metadados (data da foto, título do documento) em vez de número",
                Left = 12, Top = 45, Width = 880, Checked = true
            };
            _chkSepararRuins = new CheckBox
            {
                Text = "Separar numa pasta própria o que está danificado — assim você entrega o que ABRE",
                Left = 12, Top = 68, Width = 880, Checked = true
            };
            _chkRetomar = new CheckBox
            {
                Text = "Retomar de onde parou, se esta varredura já foi interrompida antes",
                Left = 12, Top = 91, Width = 880, Checked = true
            };
            pOpcoes.Controls.AddRange(new Control[] { _chkOrganizarData, _chkMetadados, _chkSepararRuins, _chkRetomar });
            layout.Controls.Add(pOpcoes);

            // ---- limites
            var pLimites = new GroupBox { Text = "Limites (para testar antes de rodar o disco inteiro)", Dock = DockStyle.Fill };
            pLimites.Controls.Add(new Label { Text = "Varrer só os primeiros", Left = 12, Top = 26, Width = 125 });
            _numLimiteGB = new NumericUpDown { Left = 140, Top = 23, Width = 70, Maximum = 100000, Value = 0 };
            pLimites.Controls.Add(_numLimiteGB);
            pLimites.Controls.Add(new Label { Text = "GB  (0 = disco inteiro, setor 0 ao último)", Left = 215, Top = 26, Width = 260 });

            pLimites.Controls.Add(new Label { Text = "Parar após", Left = 490, Top = 26, Width = 70 });
            _numMaxArquivos = new NumericUpDown { Left = 560, Top = 23, Width = 80, Maximum = 10000000, Value = 0 };
            pLimites.Controls.Add(_numMaxArquivos);
            pLimites.Controls.Add(new Label { Text = "arquivos  (0 = sem limite)", Left = 645, Top = 26, Width = 180 });
            layout.Controls.Add(pLimites);

            // ---- botoes
            var pBotoes = new Panel { Dock = DockStyle.Fill };
            _btnIniciar = new Button { Text = "INICIAR VARREDURA", Left = 0, Top = 6, Width = 190, Height = 34, Font = new Font("Segoe UI", 10f, FontStyle.Bold) };
            _btnPausar = new Button { Text = "Pausar", Left = 198, Top = 6, Width = 110, Height = 34, Enabled = false };
            _btnParar = new Button { Text = "Parar", Left = 314, Top = 6, Width = 110, Height = 34, Enabled = false };
            _btnIniciar.Click += (s, e) => Iniciar();
            _btnPausar.Click += (s, e) => AlternarPausa();
            _btnParar.Click += (s, e) => Parar();
            pBotoes.Controls.AddRange(new Control[] { _btnIniciar, _btnPausar, _btnParar });
            layout.Controls.Add(pBotoes);

            // ---- progresso
            var pProg = new GroupBox { Text = "Progresso", Dock = DockStyle.Fill };
            _barra = new ProgressBar { Left = 12, Top = 22, Width = 880, Height = 22 };
            _lblProgresso = new Label { Left = 12, Top = 50, Width = 880, Text = "parado" };
            _lblVelocidade = new Label { Left = 12, Top = 70, Width = 880, ForeColor = Color.FromArgb(60, 90, 160) };
            _lblContadores = new Label { Left = 12, Top = 88, Width = 880, ForeColor = Color.FromArgb(80, 80, 80) };
            pProg.Controls.AddRange(new Control[] { _barra, _lblProgresso, _lblVelocidade, _lblContadores });
            layout.Controls.Add(pProg);

            aba.Controls.Add(layout);
            return aba;
        }

        TabPage AbaResultados()
        {
            var aba = new TabPage("4. Resultados");
            var layout = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, RowCount = 3, Padding = new Padding(10) };
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 46));
            layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 40));

            _lblResumo = new Label { Dock = DockStyle.Fill, Font = new Font("Segoe UI", 10f, FontStyle.Bold) };
            layout.Controls.Add(_lblResumo);

            _lvResultados = new ListView
            {
                Dock = DockStyle.Fill, View = View.Details, FullRowSelect = true, GridLines = true
            };
            _lvResultados.Columns.Add("Abre?", 60);
            _lvResultados.Columns.Add("Seção", 90);
            _lvResultados.Columns.Add("Tipo", 170);
            _lvResultados.Columns.Add("Arquivo", 260);
            _lvResultados.Columns.Add("Tamanho", 85);
            _lvResultados.Columns.Add("Data original", 120);
            _lvResultados.Columns.Add("Observação", 240);
            _lvResultados.DoubleClick += (s, e) => AbrirSelecionado();
            layout.Controls.Add(_lvResultados);

            var pBot = new Panel { Dock = DockStyle.Fill };
            _btnAbrirPasta = new Button { Text = "Abrir a pasta do resultado", Left = 0, Top = 4, Width = 190, Height = 28 };
            _btnRelatorio = new Button { Text = "Gerar relatório para o cliente", Left = 198, Top = 4, Width = 210, Height = 28 };
            _btnAbrirPasta.Click += (s, e) =>
            {
                if (Directory.Exists(_txtDestino.Text)) Process.Start("explorer.exe", "\"" + _txtDestino.Text + "\"");
            };
            _btnRelatorio.Click += (s, e) => GerarRelatorio();
            pBot.Controls.AddRange(new Control[] { _btnAbrirPasta, _btnRelatorio });
            layout.Controls.Add(pBot);

            aba.Controls.Add(layout);
            return aba;
        }

        TabPage AbaRegistro()
        {
            var aba = new TabPage("Registro");
            _txtLog = new TextBox
            {
                Dock = DockStyle.Fill, Multiline = true, ReadOnly = true,
                ScrollBars = ScrollBars.Both, WordWrap = false,
                Font = new Font("Consolas", 9f), BackColor = Color.FromArgb(252, 252, 252)
            };
            aba.Controls.Add(_txtLog);
            return aba;
        }

        // =====================================================================
        class ItemSecao
        {
            public string Chave;
            public string Texto;
            public ItemSecao(string c, string t) { Chave = c; Texto = t; }
            public override string ToString() { return Texto; }
        }

        void ContarTipos()
        {
            var secoes = SecoesMarcadas();
            int n = Catalogo.Selecionar(secoes).Count;
            _lblTipos.Text = secoes.Count == 0
                ? "Nenhuma seção marcada — a varredura não tem o que procurar."
                : n + " tipo(s) de arquivo serão procurados em " + secoes.Count + " seção(ões).";
        }

        List<string> SecoesMarcadas()
        {
            var L = new List<string>();
            foreach (var o in _clbSecoes.CheckedItems)
            {
                var i = o as ItemSecao;
                if (i != null) L.Add(i.Chave);
            }
            return L;
        }

        // ---------------------------------------------------------------------
        void AtualizarDiscos()
        {
            _lvDiscos.Items.Clear();
            Registrar("lendo os discos ligados na máquina...");

            try { _discos = Discos.Listar(); }
            catch (Exception ex) { Registrar("falhou ao listar discos: " + ex.Message); return; }

            foreach (var d in _discos)
            {
                var it = new ListViewItem(d.Numero.ToString());
                it.SubItems.Add(d.Modelo);
                it.SubItems.Add(d.TipoMidia);
                it.SubItems.Add(d.Interface);
                it.SubItems.Add(Formato.Tamanho(d.TamanhoBytes));
                it.SubItems.Add(d.Volumes.Count == 0
                    ? "(sem partição visível)"
                    : string.Join(", ", d.Volumes.Select(v => v.Letra + " " + v.SistemaArquivos).ToArray()));
                it.SubItems.Add(TextoChance(d.ChanceRecuperacao));
                it.Tag = d;

                if (d.EhDiscoDoSistema) it.BackColor = Color.FromArgb(255, 245, 230);
                if (d.ChanceRecuperacao == Chance.QuaseNula) it.ForeColor = Color.FromArgb(150, 40, 30);
                else if (d.ChanceRecuperacao == Chance.Boa) it.ForeColor = Color.FromArgb(20, 110, 55);

                _lvDiscos.Items.Add(it);
            }

            Registrar(_discos.Count + " disco(s) encontrado(s).");
            bool? trim = Discos.TrimLigado();
            Registrar("TRIM do Windows: " + (trim == true ? "LIGADO" : trim == false ? "desligado" : "não foi possível ler"));

            if (_lvDiscos.Items.Count > 0)
            {
                // Pré-seleciona um disco que NÃO seja o do Windows: é o que o
                // técnico vai querer em 99% dos casos.
                var alvo = _lvDiscos.Items.Cast<ListViewItem>()
                            .FirstOrDefault(i => !((Dispositivo)i.Tag).EhDiscoDoSistema)
                           ?? _lvDiscos.Items[0];
                alvo.Selected = true;
            }
        }

        static string TextoChance(Chance c)
        {
            switch (c)
            {
                case Chance.Boa: return "BOA";
                case Chance.Media: return "MÉDIA";
                case Chance.QuaseNula: return "QUASE NULA";
                default: return "desconhecida";
            }
        }

        Dispositivo DiscoSelecionado()
        {
            if (_lvDiscos.SelectedItems.Count == 0) return null;
            return _lvDiscos.SelectedItems[0].Tag as Dispositivo;
        }

        void MostrarAvaliacao()
        {
            var d = DiscoSelecionado();
            if (d == null) { _lblChance.Text = "Selecione um disco acima."; _txtAvaliacao.Text = ""; return; }

            _lblChance.Text = "Chance de recuperar: " + TextoChance(d.ChanceRecuperacao);
            _lblChance.ForeColor = d.ChanceRecuperacao == Chance.QuaseNula ? Color.FromArgb(150, 40, 30)
                                 : d.ChanceRecuperacao == Chance.Boa ? Color.FromArgb(20, 110, 55)
                                 : Color.FromArgb(140, 100, 0);

            var sb = new StringBuilder();
            sb.AppendLine(d.Rotulo);
            sb.AppendLine();
            sb.AppendLine("POR QUE:");
            sb.AppendLine(d.PorQue);
            sb.AppendLine();
            sb.AppendLine("O QUE PROMETER AO CLIENTE:");
            sb.AppendLine(d.OQuePrometer);

            if (d.Volumes.Count > 0)
            {
                sb.AppendLine();
                sb.AppendLine("PARTIÇÕES:");
                foreach (var v in d.Volumes)
                    sb.AppendLine("  " + v + "   livre: " + Formato.Tamanho(v.LivreBytes) + " (" + v.LivrePorcento + "%)");
            }

            sb.AppendLine();
            sb.AppendLine("REGRA DE OURO: quanto menos o disco for usado depois do acidente, maior a chance.");
            sb.AppendLine("Se o cliente ainda está usando a máquina, mande desligar AGORA.");

            _txtAvaliacao.Text = sb.ToString();
        }

        void EscolherDestino()
        {
            using (var dlg = new FolderBrowserDialog())
            {
                dlg.Description = "Escolha onde gravar os arquivos recuperados. TEM que ser em outro disco.";
                dlg.ShowNewFolderButton = true;
                if (dlg.ShowDialog(this) == DialogResult.OK) _txtDestino.Text = dlg.SelectedPath;
            }
        }

        // =====================================================================
        void Iniciar()
        {
            if (_rodando) return;

            var disco = DiscoSelecionado();
            if (disco == null)
            {
                Aviso("Escolha o disco na aba 1.");
                _abas.SelectedIndex = 0;
                return;
            }

            var secoes = SecoesMarcadas();
            if (secoes.Count == 0)
            {
                Aviso("Marque pelo menos uma seção na aba 2 (fotos, documentos, vídeos...).");
                _abas.SelectedIndex = 1;
                return;
            }

            if (string.IsNullOrWhiteSpace(_txtDestino.Text))
            {
                Aviso("Escolha a pasta de destino.");
                return;
            }

            // A trava que protege o trabalho.
            string problema = MotorVarredura.ConferirDestino(disco.Caminho, _txtDestino.Text);
            if (problema != null)
            {
                if (problema.StartsWith("BLOQUEADO"))
                {
                    MessageBox.Show(this, problema, "Destino no mesmo disco da origem",
                                    MessageBoxButtons.OK, MessageBoxIcon.Error);
                    return;
                }
                Registrar(problema);
                if (MessageBox.Show(this, problema + "\n\nQuer continuar mesmo assim?",
                        "Confirme o destino", MessageBoxButtons.YesNo, MessageBoxIcon.Warning) != DialogResult.Yes)
                    return;
            }

            if (disco.EhDiscoDoSistema)
            {
                if (MessageBox.Show(this,
                        "Este é o disco onde o Windows está rodando.\n\n" +
                        "Varrer o próprio disco do sistema é o pior cenário: o Windows grava nele sem parar " +
                        "enquanto você trabalha, e pode sobrescrever justamente o que se procura.\n\n" +
                        "O certo é tirar o disco e ligar em outra máquina por case USB ou cabo SATA.\n\n" +
                        "Continuar mesmo assim?",
                        "Atenção", MessageBoxButtons.YesNo, MessageBoxIcon.Warning) != DialogResult.Yes)
                    return;
            }

            var confirmacao =
                "Vou LER o disco " + disco.Numero + " (" + disco.Modelo + ") do setor 0 até o último.\n\n" +
                "Origem : " + disco.Caminho + "\n" +
                "Destino: " + _txtDestino.Text + "\n" +
                "Buscar : " + string.Join(", ", secoes.ToArray()) + "\n\n" +
                "A ORIGEM NÃO É ALTERADA: ela é aberta somente para leitura.\n\n" +
                "Isto é demorado. Disco de 1 TB pode levar horas. Você pode pausar e parar a qualquer momento, " +
                "e retomar depois de onde ficou.\n\nComeçar?";

            if (MessageBox.Show(this, confirmacao, "Confirmar varredura",
                    MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes)
                return;

            var op = new OpcoesVarredura
            {
                Origem = disco.Caminho,
                Destino = _txtDestino.Text,
                Secoes = secoes,
                LimiteBytes = (long)_numLimiteGB.Value * 1024L * 1024L * 1024L,
                MaxArquivos = (int)_numMaxArquivos.Value,
                OrganizarPorData = _chkOrganizarData.Checked,
                SepararCorrompidos = _chkSepararRuins.Checked,
                UsarMetadados = _chkMetadados.Checked,
                Retomar = _chkRetomar.Checked
            };

            _lvResultados.Items.Clear();
            _motor = new MotorVarredura(op);
            _motor.AoRegistrar += s => Invoke((Action)(() => Registrar(s)));
            _motor.AoProgredir += p => BeginInvoke((Action)(() => MostrarProgresso(p)));
            _motor.AoRecuperar += r => BeginInvoke((Action)(() => AdicionarResultado(r)));

            _cancelar = new CancellationTokenSource();
            _pausado = false;
            _rodando = true;
            _inicioVarredura = DateTime.Now;

            _btnIniciar.Enabled = false;
            _btnPausar.Enabled = true;
            _btnParar.Enabled = true;
            _btnAtualizar.Enabled = false;

            _thread = new Thread(() =>
            {
                string erro = null;
                try { _motor.Executar(_cancelar.Token, () => _pausado); }
                catch (OperationCanceledException) { erro = "interrompido pelo usuário"; }
                catch (Exception ex) { erro = ex.Message; }

                BeginInvoke((Action)(() => Terminou(erro)));
            });
            _thread.IsBackground = true;
            _thread.Priority = ThreadPriority.BelowNormal;   // não travar a máquina do técnico
            _thread.Start();

            _abas.SelectedIndex = 2;
            Registrar("=== VARREDURA INICIADA ===");
        }

        void AlternarPausa()
        {
            _pausado = !_pausado;
            _btnPausar.Text = _pausado ? "Continuar" : "Pausar";
            Registrar(_pausado ? "pausado" : "retomando");
            _statusTexto.Text = _pausado ? "PAUSADO" : "varrendo...";
        }

        void Parar()
        {
            if (!_rodando) return;
            if (MessageBox.Show(this,
                    "Parar a varredura?\n\nO que já foi recuperado continua no destino, e dá para retomar depois " +
                    "de onde parou.", "Parar", MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes)
                return;
            _pausado = false;
            _cancelar.Cancel();
        }

        void Terminou(string erro)
        {
            _rodando = false;
            _btnIniciar.Enabled = true;
            _btnPausar.Enabled = false;
            _btnPausar.Text = "Pausar";
            _btnParar.Enabled = false;
            _btnAtualizar.Enabled = true;

            var p = _motor.Progresso;
            var duracao = DateTime.Now - _inicioVarredura;

            if (erro != null) Registrar("=== FIM (" + erro + ") ===");
            else Registrar("=== VARREDURA CONCLUÍDA ===");

            _statusTexto.Text = "Terminou: " + p.Gravados + " arquivo(s) recuperado(s) em " + Formato.Duracao(duracao);
            AtualizarResumo();
            _abas.SelectedIndex = 3;

            if (p.SetoresDefeituosos > 0)
            {
                Registrar("ATENÇÃO: " + Formato.Numero(p.SetoresDefeituosos) + " setor(es) defeituoso(s) " +
                          "encontrado(s). Este disco está com problema físico - avise o cliente que ele não " +
                          "deve voltar a ser usado, e que parte dos arquivos pode ter saído incompleta.");
            }
        }

        void MostrarProgresso(ProgressoVarredura p)
        {
            _barra.Value = Math.Max(0, Math.Min(100, p.Porcento));

            _lblProgresso.Text = string.Format("{0} de {1}  ({2}%)   —   posição no disco: {3}",
                Formato.Tamanho(p.BytesLidos), Formato.Tamanho(p.BytesTotais), p.Porcento,
                Formato.Tamanho(p.PosicaoAtual));

            _lblVelocidade.Text = string.Format("{0:0.0} MB/s   —   decorrido {1}   —   falta aproximadamente {2}",
                p.MegabytesPorSegundo, Formato.Duracao(p.Decorrido), Formato.Duracao(p.Restante));

            _lblContadores.Text = string.Format(
                "recuperados: {0}   |   danificados: {1}   |   repetidos descartados: {2}   |   " +
                "falsos positivos barrados: {3}   |   setores defeituosos: {4}",
                p.Gravados, p.Corrompidos, p.Duplicados, p.Descartados, Formato.Numero(p.SetoresDefeituosos));

            _statusTexto.Text = _pausado ? "PAUSADO" : "varrendo... " + p.Porcento + "%";
        }

        void AdicionarResultado(ArquivoRecuperado r)
        {
            var it = new ListViewItem(r.Integro ? "sim" : "NÃO");
            it.SubItems.Add(r.Secao);
            it.SubItems.Add(r.Tipo);
            it.SubItems.Add(r.NomeExibido);
            it.SubItems.Add(Formato.Tamanho(r.TamanhoBytes));
            it.SubItems.Add(r.DataOriginal.HasValue ? r.DataOriginal.Value.ToString("dd/MM/yyyy HH:mm") : "");
            it.SubItems.Add(r.Observacao);
            it.Tag = r;
            it.ForeColor = r.Integro ? Color.FromArgb(20, 110, 55) : Color.FromArgb(150, 40, 30);

            _lvResultados.Items.Add(it);

            // Mantém a lista enxuta: 20 mil linhas na tela travam a janela, e a
            // lista completa está no índice CSV de qualquer forma.
            if (_lvResultados.Items.Count > 5000) _lvResultados.Items.RemoveAt(0);

            if (_lvResultados.Items.Count % 25 == 0) AtualizarResumo();
        }

        void AtualizarResumo()
        {
            if (_motor == null) return;
            var todos = _motor.Recuperados;
            int bons = todos.Count(x => x.Integro);
            int ruins = todos.Count - bons;

            var porSecao = todos.Where(x => x.Integro).GroupBy(x => x.Secao)
                                .Select(g => g.Key + ": " + g.Count()).ToArray();

            _lblResumo.Text = string.Format("{0} arquivo(s) que ABREM   |   {1} danificado(s)   |   {2}",
                bons, ruins, porSecao.Length > 0 ? string.Join("   ", porSecao) : "");
        }

        void AbrirSelecionado()
        {
            if (_lvResultados.SelectedItems.Count == 0) return;
            var r = _lvResultados.SelectedItems[0].Tag as ArquivoRecuperado;
            if (r == null || !File.Exists(r.Caminho)) return;
            try { Process.Start(new ProcessStartInfo(r.Caminho) { UseShellExecute = true }); }
            catch (Exception ex) { Aviso("Não consegui abrir: " + ex.Message); }
        }

        void GerarRelatorio()
        {
            if (_motor == null || _motor.Recuperados.Count == 0)
            {
                Aviso("Não há resultado para relatar ainda.");
                return;
            }

            try
            {
                string caminho = Path.Combine(_txtDestino.Text, "_relatorio-para-o-cliente.txt");
                var todos = _motor.Recuperados;
                int bons = todos.Count(x => x.Integro);
                var p = _motor.Progresso;
                var disco = DiscoSelecionado();

                var sb = new StringBuilder();
                sb.AppendLine(new string('=', 76));
                sb.AppendLine("  RELATÓRIO DE RECUPERAÇÃO DE DADOS");
                sb.AppendLine(new string('=', 76));
                sb.AppendLine();
                sb.AppendLine("  Data        : " + DateTime.Now.ToString("dd/MM/yyyy HH:mm"));
                if (disco != null)
                {
                    sb.AppendLine("  Disco       : " + disco.Modelo + " (" + disco.TipoMidia + ", " +
                                  Formato.Tamanho(disco.TamanhoBytes) + ")");
                    sb.AppendLine("  Nº de série : " + disco.NumeroSerie);
                }
                sb.AppendLine("  Varrido     : " + Formato.Tamanho(p.BytesLidos) + " em " + Formato.Duracao(p.Decorrido));
                sb.AppendLine();
                sb.AppendLine("  RESULTADO");
                sb.AppendLine("  " + new string('-', 72));
                sb.AppendLine("    Arquivos recuperados que ABREM .......... " + bons);
                sb.AppendLine("    Arquivos danificados (podem não abrir) ... " + (todos.Count - bons));
                sb.AppendLine("    Cópias repetidas descartadas ............. " + p.Duplicados);
                sb.AppendLine();
                sb.AppendLine("  POR CATEGORIA (somente os que abrem)");
                sb.AppendLine("  " + new string('-', 72));
                foreach (var g in todos.Where(x => x.Integro).GroupBy(x => x.Secao).OrderByDescending(g => g.Count()))
                {
                    long bytes = g.Sum(x => x.TamanhoBytes);
                    sb.AppendLine(string.Format("    {0,-14} {1,6} arquivo(s)   {2}", g.Key, g.Count(), Formato.Tamanho(bytes)));
                }

                if (p.SetoresDefeituosos > 0)
                {
                    sb.AppendLine();
                    sb.AppendLine("  AVISO SOBRE O ESTADO DO DISCO");
                    sb.AppendLine("  " + new string('-', 72));
                    sb.AppendLine("    Foram encontrados " + Formato.Numero(p.SetoresDefeituosos) + " setores defeituosos.");
                    sb.AppendLine("    Este disco tem problema FÍSICO e não deve voltar a ser usado. Parte dos");
                    sb.AppendLine("    arquivos pode ter saído incompleta por causa disso.");
                }

                sb.AppendLine();
                sb.AppendLine("  O QUE O CLIENTE PRECISA SABER");
                sb.AppendLine("  " + new string('-', 72));
                sb.AppendLine("    Os arquivos foram recuperados do conteúdo bruto do disco. Quando o índice");
                sb.AppendLine("    do sistema de arquivos é destruído, o nome e a pasta originais vão com ele.");
                sb.AppendLine("    Onde foi possível, o nome e a data foram recuperados de DENTRO do próprio");
                sb.AppendLine("    arquivo (data da foto, título do documento) - por isso parte dos arquivos");
                sb.AppendLine("    está organizada por ano e mês.");
                sb.AppendLine();
                sb.AppendLine("    Arquivo que já havia sido sobrescrito não aparece de forma alguma: aquele");
                sb.AppendLine("    espaço do disco passou a conter outra coisa, e isso é irreversível.");
                sb.AppendLine();
                sb.AppendLine("    A lista completa está em _indice.csv, com a posição no disco de cada arquivo.");
                sb.AppendLine();
                sb.AppendLine(new string('=', 76));

                File.WriteAllText(caminho, sb.ToString(), Encoding.UTF8);
                Registrar("relatório gravado: " + caminho);
                Process.Start(new ProcessStartInfo(caminho) { UseShellExecute = true });
            }
            catch (Exception ex) { Aviso("Não consegui gerar o relatório: " + ex.Message); }
        }

        // =====================================================================
        void Registrar(string s)
        {
            _txtLog.AppendText(s + Environment.NewLine);
        }

        void Aviso(string s)
        {
            MessageBox.Show(this, s, "Raio-X Recuperação", MessageBoxButtons.OK, MessageBoxIcon.Information);
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            if (_rodando)
            {
                if (MessageBox.Show(this, "A varredura está rodando. Fechar agora interrompe o trabalho.\n\n" +
                        "O que já foi recuperado continua no destino. Fechar?", "Fechar",
                        MessageBoxButtons.YesNo, MessageBoxIcon.Warning) != DialogResult.Yes)
                {
                    e.Cancel = true;
                    return;
                }
                try { _cancelar.Cancel(); } catch { }
            }
            base.OnFormClosing(e);
        }
    }

    /// <summary>Atalho de nome, só para a barra de status ficar legível.</summary>
    public class StatusStripStatusLabel : ToolStripStatusLabel
    {
        public StatusStripStatusLabel(string texto) : base(texto) { }
    }
}
