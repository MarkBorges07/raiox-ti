// =============================================================================
//  Programa.cs - a entrada.
//
//  Sem argumento, abre a janela. Com /autoteste, roda a bateria de testes do
//  motor em modo texto - útil para conferir que o programa está sadio depois
//  de qualquer alteração, sem precisar de disco de cliente.
// =============================================================================
using System;
using System.Security.Principal;
using System.Windows.Forms;

namespace RaioX.Recuperacao
{
    public static class Programa
    {
        [STAThread]
        public static int Main(string[] args)
        {
            foreach (var a in args)
            {
                string op = a.TrimStart('/', '-').ToLowerInvariant();
                if (op == "autoteste" || op == "teste")
                    return Autoteste.Executar();
                if (op == "?" || op == "ajuda" || op == "help")
                {
                    MessageBox.Show(
                        "Raio-X Recuperação de Dados\n\n" +
                        "Sem argumento: abre a janela do programa.\n" +
                        "/autoteste   : roda os testes do motor em modo texto.\n\n" +
                        "O programa precisa de administrador para ler disco direto.",
                        "Ajuda", MessageBoxButtons.OK, MessageBoxIcon.Information);
                    return 0;
                }
            }

            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);

            if (!EhAdministrador())
            {
                // Sem administrador o programa não consegue abrir \\.\PhysicalDrive,
                // e sem isso não existe recuperação nenhuma. Melhor dizer na cara
                // do que deixar falhar depois de o técnico configurar tudo.
                MessageBox.Show(
                    "Este programa precisa ser executado como ADMINISTRADOR.\n\n" +
                    "Sem isso o Windows não deixa ler o disco direto, e a recuperação não funciona.\n\n" +
                    "Feche, clique com o botão direito no atalho e escolha " +
                    "\"Executar como administrador\".",
                    "Preciso de administrador", MessageBoxButtons.OK, MessageBoxIcon.Warning);
            }

            Application.ThreadException += (s, e) => MostrarFalha(e.Exception);
            AppDomain.CurrentDomain.UnhandledException += (s, e) => MostrarFalha(e.ExceptionObject as Exception);

            Application.Run(new JanelaPrincipal());
            return 0;
        }

        static void MostrarFalha(Exception ex)
        {
            if (ex == null) return;
            MessageBox.Show(
                "Aconteceu um erro inesperado:\n\n" + ex.Message +
                "\n\nO que já foi recuperado continua gravado no destino.",
                "Erro", MessageBoxButtons.OK, MessageBoxIcon.Error);
        }

        public static bool EhAdministrador()
        {
            try
            {
                using (var id = WindowsIdentity.GetCurrent())
                    return new WindowsPrincipal(id).IsInRole(WindowsBuiltInRole.Administrator);
            }
            catch { return false; }
        }
    }
}
