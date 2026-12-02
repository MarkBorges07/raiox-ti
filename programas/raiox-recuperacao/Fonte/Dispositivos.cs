// =============================================================================
//  Dispositivos.cs - descobre o que está ligado na máquina.
//
//  Cobre o cenário real de trabalho: o disco do cliente sai da máquina dele e
//  entra na sua, por case USB ou ligado direto no cabo SATA. Nos dois casos
//  ele aparece como disco secundário - e é isso que se quer, porque o Windows
//  não vai gravar nele.
//
//  Trata igual: HD mecânico, SSD, NVMe, pendrive e cartão de memória (que
//  aparece como disco removível quando está no leitor).
//
//  TAMBÉM AVALIA SE VALE TENTAR, e esta é a parte mais importante:
//  rodar uma varredura de 6 horas num SSD com TRIM para não achar nada é
//  perder o dia e a confiança do cliente. Melhor saber em 10 segundos.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Management;
using System.Runtime.InteropServices;
using System.Text;

namespace RaioX.Recuperacao
{
    public class Volume
    {
        public string Letra;
        public string Rotulo;
        public string SistemaArquivos;
        public long TamanhoBytes;
        public long LivreBytes;

        public int LivrePorcento
        {
            get { return TamanhoBytes > 0 ? (int)(100L * LivreBytes / TamanhoBytes) : 0; }
        }

        public override string ToString()
        {
            return Letra + "  " + (string.IsNullOrEmpty(Rotulo) ? "(sem nome)" : Rotulo) +
                   "  " + SistemaArquivos + "  " + Formato.Tamanho(TamanhoBytes);
        }
    }

    public enum Chance { Boa, Media, QuaseNula, Desconhecida }

    public class Dispositivo
    {
        public int Numero;
        public string Caminho;              // \\.\PhysicalDrive2
        public string Modelo;
        public string NumeroSerie;
        public string Interface;            // USB, SATA, NVMe, SCSI
        public string TipoMidia;            // HDD, SSD, Removível
        public long TamanhoBytes;
        public bool Removivel;
        public bool EhDiscoDoSistema;
        public List<Volume> Volumes = new List<Volume>();

        public Chance ChanceRecuperacao = Chance.Desconhecida;
        public string PorQue = "";
        public string OQuePrometer = "";

        public string Rotulo
        {
            get
            {
                var sb = new StringBuilder();
                sb.Append("Disco ").Append(Numero).Append(" - ").Append(Modelo);
                sb.Append("  [").Append(TipoMidia);
                if (!string.IsNullOrEmpty(Interface)) sb.Append(" via ").Append(Interface);
                sb.Append(", ").Append(Formato.Tamanho(TamanhoBytes)).Append("]");
                if (EhDiscoDoSistema) sb.Append("  <- DISCO DO WINDOWS");
                return sb.ToString();
            }
        }
    }

    public static class Formato
    {
        static readonly CultureInfo Br = CultureInfo.GetCultureInfo("pt-BR");

        public static string Tamanho(long bytes)
        {
            if (bytes <= 0) return "0 B";
            double v = bytes;
            string[] un = { "B", "KB", "MB", "GB", "TB", "PB" };
            int i = 0;
            while (v >= 1024 && i < un.Length - 1) { v /= 1024; i++; }
            return v.ToString(i == 0 ? "0" : "0.##", Br) + " " + un[i];
        }

        public static string Numero(long n) { return n.ToString("N0", Br); }

        public static string Duracao(TimeSpan t)
        {
            if (t.TotalDays >= 1) return ((int)t.TotalDays) + "d " + t.Hours + "h " + t.Minutes + "min";
            if (t.TotalHours >= 1) return ((int)t.TotalHours) + "h " + t.Minutes + "min";
            if (t.TotalMinutes >= 1) return ((int)t.TotalMinutes) + "min " + t.Seconds + "s";
            return ((int)t.TotalSeconds) + "s";
        }
    }

    public static class Discos
    {
        /// <summary>TRIM é configuração do Windows inteiro, não de cada disco.
        /// null = não foi possível ler.</summary>
        public static bool? TrimLigado()
        {
            try
            {
                var psi = new System.Diagnostics.ProcessStartInfo
                {
                    FileName = "fsutil.exe",
                    Arguments = "behavior query DisableDeleteNotify",
                    UseShellExecute = false,
                    RedirectStandardOutput = true,
                    CreateNoWindow = true
                };
                using (var p = System.Diagnostics.Process.Start(psi))
                {
                    string saida = p.StandardOutput.ReadToEnd();
                    p.WaitForExit(5000);

                    // A saída traz uma linha por sistema de arquivos; a do NTFS
                    // é a que interessa. 0 = TRIM ligado.
                    foreach (var linha in saida.Split('\n'))
                    {
                        if (linha.IndexOf("NTFS", StringComparison.OrdinalIgnoreCase) < 0) continue;
                        if (linha.Contains("= 0")) return true;
                        if (linha.Contains("= 1")) return false;
                    }
                    if (saida.Contains("= 0")) return true;
                    if (saida.Contains("= 1")) return false;
                }
            }
            catch { }
            return null;
        }

        public static List<Dispositivo> Listar()
        {
            var lista = new List<Dispositivo>();
            bool? trim = TrimLigado();

            // Qual disco hospeda o Windows: é o que NUNCA se deve varrer como
            // origem enquanto o sistema roda nele, e nunca usar como destino.
            int discoDoSistema = -1;
            try
            {
                string letraSistema = Path.GetPathRoot(Environment.GetFolderPath(Environment.SpecialFolder.Windows));
                discoDoSistema = DiscoDaLetra(letraSistema.TrimEnd('\\', ':'));
            }
            catch { }

            try
            {
                using (var busca = new ManagementObjectSearcher("SELECT * FROM Win32_DiskDrive"))
                {
                    foreach (ManagementObject mo in busca.Get())
                    {
                        var d = new Dispositivo();

                        d.Numero = Convert.ToInt32(mo["Index"] ?? -1);
                        d.Caminho = @"\\.\PhysicalDrive" + d.Numero;
                        d.Modelo = ((string)(mo["Model"] ?? "disco sem modelo")).Trim();
                        d.NumeroSerie = ((string)(mo["SerialNumber"] ?? "")).Trim();
                        d.Interface = ((string)(mo["InterfaceType"] ?? "")).Trim();
                        d.TamanhoBytes = Convert.ToInt64(mo["Size"] ?? 0L);

                        string tipoMidiaWmi = ((string)(mo["MediaType"] ?? "")).Trim();
                        d.Removivel = tipoMidiaWmi.IndexOf("Removable", StringComparison.OrdinalIgnoreCase) >= 0;
                        d.EhDiscoDoSistema = (d.Numero == discoDoSistema);

                        d.TipoMidia = d.Removivel ? "Removível" : "desconhecido";

                        CarregarVolumes(mo, d);
                        lista.Add(d);
                    }
                }
            }
            catch { }

            // MediaType de verdade (HDD/SSD) e barramento (NVMe/USB/SATA) vêm
            // do espaço de nomes de Armazenamento, mais novo e mais preciso.
            RefinarComStorage(lista);

            foreach (var d in lista) Avaliar(d, trim);

            return lista.OrderBy(x => x.Numero).ToList();
        }

        static void CarregarVolumes(ManagementObject disco, Dispositivo d)
        {
            try
            {
                foreach (ManagementObject part in disco.GetRelated("Win32_DiskPartition"))
                {
                    foreach (ManagementObject log in part.GetRelated("Win32_LogicalDisk"))
                    {
                        var v = new Volume();
                        v.Letra = ((string)(log["DeviceID"] ?? "")).Trim();
                        v.Rotulo = ((string)(log["VolumeName"] ?? "")).Trim();
                        v.SistemaArquivos = ((string)(log["FileSystem"] ?? "")).Trim();
                        v.TamanhoBytes = Convert.ToInt64(log["Size"] ?? 0L);
                        v.LivreBytes = Convert.ToInt64(log["FreeSpace"] ?? 0L);
                        d.Volumes.Add(v);
                    }
                }
            }
            catch { }
        }

        static void RefinarComStorage(List<Dispositivo> lista)
        {
            try
            {
                var escopo = new ManagementScope(@"\\.\ROOT\Microsoft\Windows\Storage");
                escopo.Connect();
                var consulta = new ObjectQuery("SELECT DeviceId, MediaType, BusType, SpindleSpeed, FriendlyName FROM MSFT_PhysicalDisk");

                using (var busca = new ManagementObjectSearcher(escopo, consulta))
                {
                    foreach (ManagementObject mo in busca.Get())
                    {
                        int numero;
                        if (!int.TryParse(Convert.ToString(mo["DeviceId"]), out numero)) continue;

                        var d = lista.FirstOrDefault(x => x.Numero == numero);
                        if (d == null) continue;

                        // MediaType: 3 = HDD, 4 = SSD, 5 = SCM, 0 = não informado
                        int midia = Convert.ToInt32(mo["MediaType"] ?? 0);
                        if (midia == 3) d.TipoMidia = "HDD";
                        else if (midia == 4) d.TipoMidia = "SSD";
                        else if (midia == 5) d.TipoMidia = "SCM";
                        else
                        {
                            // Sem MediaType, a rotação resolve: disco que gira
                            // declara rotação; SSD declara zero.
                            object rot = mo["SpindleSpeed"];
                            if (rot != null)
                            {
                                long rpm = Convert.ToInt64(rot);
                                if (rpm == 0) d.TipoMidia = "SSD";
                                else if (rpm > 0 && rpm < 100000) d.TipoMidia = "HDD";
                            }
                        }

                        int bus = Convert.ToInt32(mo["BusType"] ?? 0);
                        string nomeBus = NomeBarramento(bus);
                        if (!string.IsNullOrEmpty(nomeBus)) d.Interface = nomeBus;

                        // Pendrive e cartão aparecem como USB. Cartão no leitor
                        // interno costuma vir como SD.
                        if (bus == 7) d.Removivel = true;              // USB
                        if (bus == 8 || bus == 12) d.Removivel = true; // RAID/SD
                    }
                }
            }
            catch
            {
                // Em Windows mais antigo este espaço de nomes não existe. O
                // programa segue com o que o WMI clássico deu.
            }
        }

        static string NomeBarramento(int bus)
        {
            switch (bus)
            {
                case 1:  return "SCSI";
                case 2:  return "ATAPI";
                case 3:  return "ATA";
                case 7:  return "USB";
                case 8:  return "RAID";
                case 9:  return "iSCSI";
                case 10: return "SAS";
                case 11: return "SATA";
                case 12: return "SD";
                case 13: return "MMC";
                case 17: return "NVMe";
                default: return null;
            }
        }

        public static int DiscoDaLetra(string letra)
        {
            if (string.IsNullOrEmpty(letra)) return -1;
            letra = letra.Trim().TrimEnd('\\', ':').ToUpperInvariant();
            if (letra.Length == 0) return -1;

            try
            {
                string consulta =
                    "ASSOCIATORS OF {Win32_LogicalDisk.DeviceID='" + letra + ":'} " +
                    "WHERE AssocClass = Win32_LogicalDiskToPartition";

                using (var busca = new ManagementObjectSearcher(consulta))
                {
                    foreach (ManagementObject part in busca.Get())
                    {
                        string consulta2 =
                            "ASSOCIATORS OF {Win32_DiskPartition.DeviceID='" + part["DeviceID"] + "'} " +
                            "WHERE AssocClass = Win32_DiskDriveToDiskPartition";

                        using (var busca2 = new ManagementObjectSearcher(consulta2))
                            foreach (ManagementObject disco in busca2.Get())
                                return Convert.ToInt32(disco["Index"]);
                    }
                }
            }
            catch { }
            return -1;
        }

        // ---------------------------------------------------------------------
        // A avaliação. É o que impede vender o que não existe.
        // ---------------------------------------------------------------------
        static void Avaliar(Dispositivo d, bool? trim)
        {
            bool ssd = d.TipoMidia == "SSD" || d.TipoMidia == "SCM" || d.Interface == "NVMe";

            if (ssd && trim == true)
            {
                d.ChanceRecuperacao = Chance.QuaseNula;
                d.PorQue = "É um SSD e o TRIM do Windows está ligado. O SSD limpa sozinho os blocos " +
                           "que ficaram livres, em segundos ou minutos depois do apagamento. O dado não " +
                           "está mais lá para ser lido - não é questão de ferramenta.";
                d.OQuePrometer = "NÃO prometa recuperação. Explique o TRIM e ofereça a varredura como " +
                                 "TENTATIVA, sem garantia. O que às vezes salva: a Lixeira, versões " +
                                 "anteriores do Windows, o Histórico de Arquivos, e a nuvem (OneDrive e " +
                                 "Google Drive guardam arquivo apagado por 30 dias). Comece por aí.";
            }
            else if (ssd)
            {
                d.ChanceRecuperacao = Chance.Media;
                d.PorQue = "É um SSD, mas o TRIM não está ligado (ou não foi possível confirmar). Sem " +
                           "o TRIM os blocos não foram limpos automaticamente, então o dado pode estar íntegro.";
                d.OQuePrometer = "Vale tentar. Não garanta: o SSD também faz limpeza interna por conta " +
                                 "própria, independente do Windows.";
            }
            else if (d.TipoMidia == "HDD")
            {
                d.ChanceRecuperacao = Chance.Boa;
                d.PorQue = "Disco mecânico. Não existe TRIM aqui: o dado apagado permanece no prato até " +
                           "algo ser gravado em cima. É o cenário em que recuperação realmente funciona.";
                d.OQuePrometer = "Dá para trabalhar com otimismo, mas sem garantia - depende de quanto o " +
                                 "disco foi usado depois do acidente.";
            }
            else if (d.Removivel)
            {
                // Pendrive e cartão: a maioria não repassa TRIM, e é por isso
                // que recuperação de cartão de câmera costuma dar muito certo.
                d.ChanceRecuperacao = Chance.Boa;
                d.PorQue = "Pendrive ou cartão de memória. A grande maioria não repassa comando de limpeza " +
                           "ao chip, então o dado apagado continua gravado. É o caso que mais dá certo na " +
                           "prática - cartão de câmera formatado por engano costuma voltar quase inteiro.";
                d.OQuePrometer = "Boa chance. O essencial é não deixar o cliente usar o cartão depois do " +
                                 "acidente: cada foto nova grava em cima das antigas.";
            }
            else
            {
                d.ChanceRecuperacao = Chance.Desconhecida;
                d.PorQue = "Não consegui identificar se é SSD ou disco mecânico.";
                d.OQuePrometer = "Confirme o tipo do disco antes de prometer qualquer coisa.";
            }

            // Pouco espaço livre = o espaço do arquivo apagado provavelmente já
            // foi reaproveitado pelo Windows.
            var apertado = d.Volumes.Where(v => v.TamanhoBytes > 0 && v.LivrePorcento < 15).ToList();
            if (apertado.Count > 0 && (d.ChanceRecuperacao == Chance.Boa || d.ChanceRecuperacao == Chance.Media))
            {
                d.ChanceRecuperacao = Chance.Media;
                d.PorQue += " Atenção: o disco está com pouco espaço livre, então o Windows teve que " +
                            "reaproveitar espaço - e pode ter gravado justamente em cima do que se procura.";
            }

            if (d.EhDiscoDoSistema)
            {
                d.OQuePrometer = "ATENÇÃO: este é o disco onde o Windows está rodando. Varrer o próprio " +
                                 "disco do sistema é o pior cenário, porque o Windows grava nele sem " +
                                 "parar enquanto você trabalha. O certo é tirar o disco e ligar em outra " +
                                 "máquina por case USB ou cabo SATA. " + d.OQuePrometer;
            }
        }

        /// <summary>Tamanho real do disco, perguntando ao driver. O tamanho do
        /// WMI às vezes vem arredondado, e aqui o número precisa ser exato:
        /// é o fim da varredura.</summary>
        public static long TamanhoReal(string caminhoDispositivo, long reserva)
        {
            try
            {
                using (var h = CreateFile(caminhoDispositivo, 0x80000000 /* GENERIC_READ */,
                                          0x00000001 | 0x00000002 /* SHARE READ|WRITE */,
                                          IntPtr.Zero, 3 /* OPEN_EXISTING */, 0, IntPtr.Zero))
                {
                    if (h.IsInvalid) return reserva;

                    var buf = new byte[8];
                    uint devolvido;
                    // IOCTL_DISK_GET_LENGTH_INFO
                    if (DeviceIoControl(h, 0x0007405C, IntPtr.Zero, 0, buf, (uint)buf.Length, out devolvido, IntPtr.Zero))
                        return BitConverter.ToInt64(buf, 0);
                }
            }
            catch { }
            return reserva;
        }

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        static extern Microsoft.Win32.SafeHandles.SafeFileHandle CreateFile(
            string nome, uint acesso, uint compartilhamento, IntPtr seguranca,
            uint criacao, uint flags, IntPtr modelo);

        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        static extern bool DeviceIoControl(
            Microsoft.Win32.SafeHandles.SafeFileHandle dispositivo, uint codigo,
            IntPtr entrada, uint tamEntrada, byte[] saida, uint tamSaida,
            out uint devolvido, IntPtr overlapped);
    }
}
