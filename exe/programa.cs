// Programa de arranque de Pugcraft. De aqui salen los dos .exe (ver compilar.ps1):
//   Administrador.exe   abre admin\panel.ps1. Con "consola" abre el menu de texto.
//   Pugcraft.exe    abre arranque.ps1. Si lleva el launcher pegado al final (asi se reparte a los
//                       jugadores), primero lo instala en %LOCALAPPDATA%\Pugcraft\launcher.
// Formato del final del archivo: [zip][largo del zip, 8 bytes][PUGCRAFT]. Lo crea New-ProgramaJugador.
using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Windows.Forms;

static class Programa
{
#if ADMIN
    const string Titulo = "Pugcraft - Administrador";
#else
    const string Titulo = "Pugcraft";
#endif

    [STAThread]
    static int Main(string[] args)
    {
        try
        {
            string yo = Assembly.GetExecutingAssembly().Location;
            string dir = Path.GetDirectoryName(yo);
#if ADMIN
            if (args.Length > 0 && args[0].Equals("consola", StringComparison.OrdinalIgnoreCase))
                return Abrir(Path.Combine(dir, @"admin\admin.ps1"), "", true, false);
            return Abrir(Path.Combine(dir, @"admin\panel.ps1"), "", false, false);
#else
            byte[] carga = LeerCarga(yo);
            if (carga != null) dir = Instalar(yo, carga);
            // -SoloActualizar: instala y actualiza el launcher sin abrir la ventana (lo usa la prueba)
            bool solo = args.Length > 0 && args[0].Equals("-SoloActualizar", StringComparison.OrdinalIgnoreCase);
            return Abrir(Path.Combine(dir, "arranque.ps1"), solo ? " -SoloActualizar" : "", false, solo);
#endif
        }
        catch (Exception e)
        {
            MessageBox.Show("No se pudo abrir.\r\n\r\n" + e.Message, Titulo, MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }

    static int Abrir(string script, string extra, bool consola, bool esperar)
    {
        if (!File.Exists(script))
            throw new FileNotFoundException("Falta el archivo " + script + "\r\n\r\nExtrae la carpeta completa del .zip y abre el programa desde ahí.");
        var i = new ProcessStartInfo();
        i.FileName = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
        i.Arguments = "-NoProfile -ExecutionPolicy Bypass " + (consola ? "-NoExit " : "") + "-File \"" + script + "\"" + extra;
        i.WorkingDirectory = Path.GetDirectoryName(script);
        i.UseShellExecute = consola;
        i.CreateNoWindow = !consola;
        using (Process p = Process.Start(i))
        {
            if (!esperar) return 0;
            p.WaitForExit();
            return p.ExitCode;
        }
    }

#if !ADMIN
    static byte[] LeerCarga(string exe)
    {
        using (var f = new FileStream(exe, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
        using (var r = new BinaryReader(f))
        {
            if (f.Length < 16) return null;
            f.Position = f.Length - 16;
            long largo = r.ReadInt64();
            if (Encoding.ASCII.GetString(r.ReadBytes(8)) != "PUGCRAFT") return null;
            if (largo <= 0 || largo > f.Length - 16) throw new InvalidDataException("El archivo está dañado. Vuelve a descargarlo.");
            f.Position = f.Length - 16 - largo;
            return r.ReadBytes((int)largo);
        }
    }

    // Solo copia los archivos cuando este .exe trae un paquete distinto: asi no pisa
    // lo que el launcher ya se haya actualizado desde el servidor.
    static string Instalar(string yo, byte[] carga)
    {
        string datos = Environment.GetEnvironmentVariable("LOCALAPPDATA");
        if (string.IsNullOrEmpty(datos)) datos = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        // hasta la 1.3.0 se llamaba Spiced Cider: se conserva lo que ya estaba descargado
        string vieja = Path.Combine(datos, "SpicedCider"), nueva = Path.Combine(datos, "Pugcraft");
        if (Directory.Exists(vieja) && !Directory.Exists(nueva))
        {
            try { Directory.Move(vieja, nueva); }
            catch (IOException) { throw new IOException("Cierra Spiced Cider y Minecraft, y vuelve a abrir Pugcraft."); }
        }
        string raiz = Path.GetFullPath(Path.Combine(nueva, "launcher"));
        string marca = Path.Combine(raiz, "paquete.txt");
        string huella;
        using (var sha = SHA256.Create()) huella = BitConverter.ToString(sha.ComputeHash(carga)).Replace("-", "");
        bool listo = File.Exists(marca) && File.ReadAllText(marca) == huella
            && File.Exists(Path.Combine(raiz, "arranque.ps1")) && File.Exists(Path.Combine(raiz, @"app\launcher.ps1"));
        if (!listo)
        {
            Directory.CreateDirectory(raiz);
            File.Delete(marca);
            using (var zip = new ZipArchive(new MemoryStream(carga), ZipArchiveMode.Read))
                foreach (ZipArchiveEntry e in zip.Entries)
                {
                    string destino = Path.GetFullPath(Path.Combine(raiz, e.FullName));
                    if (!destino.StartsWith(raiz + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase)) continue;
                    Directory.CreateDirectory(Path.GetDirectoryName(destino));
                    e.ExtractToFile(destino, true);
                }
        }
        // copia propia para el acceso directo: la descarga se puede borrar
        string copia = Path.Combine(raiz, "Pugcraft.exe");
        if (!string.Equals(Path.GetFullPath(yo), copia, StringComparison.OrdinalIgnoreCase) && (!listo || !File.Exists(copia)))
            File.Copy(yo, copia, true);
        string anterior = Path.Combine(raiz, "Spiced Cider.exe");
        if (File.Exists(anterior)) try { File.Delete(anterior); } catch (IOException) { } catch (UnauthorizedAccessException) { }
        if (!listo) File.WriteAllText(marca, huella);
        return raiz;
    }
#endif
}
