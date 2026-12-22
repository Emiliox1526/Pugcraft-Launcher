// Arranque.java - se compila como vanilla.jar para paneles (como Crafty) que solo permiten
// "java ... -jar vanilla.jar nogui". En vez de Minecraft vanilla abre el servidor de Pugcraft:
// pugcraft-servidor.py (que se actualiza con cada publicacion) o, sin Python, NeoForge directamente.
// La consola del panel llega tal cual al servidor.
import java.io.File;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.List;
import java.util.stream.Stream;

public class Arranque {
    public static void main(String[] a) throws Exception {
        File raiz = new File(System.getProperty("user.dir"));
        String java = System.getProperty("java.home") + File.separator + "bin" + File.separator + "java";
        List<String> cmd = new ArrayList<>();
        String py = buscarPython();
        if (py != null && new File(raiz, "pugcraft-servidor.py").exists()) {
            cmd.add(py); cmd.add("-u"); cmd.add("pugcraft-servidor.py");
        } else {
            File args = buscarArgs(raiz);
            if (args == null) { System.err.println("[Pugcraft] Falta NeoForge (libraries/net/neoforged/neoforge/*/unix_args.txt)."); System.exit(1); }
            System.out.println("[Pugcraft] Sin Python: se abre NeoForge sin actualizacion automatica.");
            cmd.add(java); cmd.add("@user_jvm_args.txt");
            cmd.add("@" + raiz.toPath().relativize(args.toPath()).toString().replace('\\', '/'));
            cmd.add("nogui");
        }
        ProcessBuilder pb = new ProcessBuilder(cmd).directory(raiz).inheritIO();
        pb.environment().put("PUGCRAFT_JAVA", java);
        Process p = pb.start();
        Runtime.getRuntime().addShutdownHook(new Thread(() -> { if (p.isAlive()) p.destroy(); }));
        System.exit(p.waitFor());
    }

    static String buscarPython() {
        for (String c : new String[] { "python3", "python" }) {
            try {
                Process p = new ProcessBuilder(c, "--version").redirectErrorStream(true).start();
                String v = new String(p.getInputStream().readAllBytes());
                if (p.waitFor() == 0 && v.contains("Python 3")) return c;
            } catch (Exception e) { }
        }
        return null;
    }

    static File buscarArgs(File raiz) throws Exception {
        File d = new File(raiz, "libraries/net/neoforged/neoforge");
        if (!d.isDirectory()) return null;
        String n = System.getProperty("os.name").toLowerCase().contains("win") ? "win_args.txt" : "unix_args.txt";
        try (Stream<java.nio.file.Path> s = Files.list(d.toPath())) {
            return s.map(x -> x.resolve(n).toFile()).filter(File::exists).sorted().reduce((x, y) -> y).orElse(null);
        }
    }
}
