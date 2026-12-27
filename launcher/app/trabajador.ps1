# trabajador.ps1 - instala, actualiza y lanza Pugcraft.
# Lo ejecuta launcher.ps1 en segundo plano y deja su avance en <Datos>\estado\trabajo.json.
# Compatible con Windows PowerShell 5.1.
param(
    [Parameter(Mandatory = $true)][string]$Servidor,
    [Parameter(Mandatory = $true)][string]$Datos,
    [string]$Nombre = '',
    [string]$Tipo = 'offline',
    [int]$RamMB = 6144,
    [string]$Lista = '',
    [switch]$Directo,
    [switch]$Reparar,
    [switch]$SinActualizar,
    [switch]$Prueba,
    [string]$JavaPrueba = ''
)
$ErrorActionPreference = 'Stop'
$App = $PSScriptRoot
. (Join-Path $App 'servidor.ps1')
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }
$Servidor = $Servidor.TrimEnd('/')
$Utf8 = New-Object System.Text.UTF8Encoding $false
$IsWin = ($env:OS -eq 'Windows_NT')
$script:VistasFreesm = @{}

$EstadoDir   = Join-Path $Datos 'estado'
$TrabajoPath = Join-Path $EstadoDir 'trabajo.json'
$LogPath     = Join-Path $Datos 'registro.txt'
$Descargas   = Join-Path $Datos 'descargas'
$JavaDir     = Join-Path $Datos 'java'
$FreesmDir   = Join-Path $Datos 'freesm'
$InstId      = Get-InstId $FreesmDir
$InstDir     = Join-Path (Join-Path $FreesmDir 'instances') $InstId
$Mc          = Join-Path $InstDir '.minecraft'
New-Item -ItemType Directory -Force -Path $EstadoDir, $Descargas | Out-Null

function Write-Log([string]$m) {
    try { [System.IO.File]::AppendAllText($LogPath, ("{0:yyyy-MM-dd HH:mm:ss}  {1}`r`n" -f (Get-Date), $m), $Utf8) } catch { }
}

# Tramos de la barra general (0 a 100) para cada fase.
$Tramos = @{ servidor = @(0, 3); java = @(3, 12); freesm = @(12, 20); mods = @(20, 95); lanzar = @(95, 100) }

function Set-Estado([string]$fase, [string]$texto, [double]$pct = -1, [string]$detalle = '', [string]$err = '') {
    $o = [ordered]@{
        fase = $fase; texto = $texto; pct = [math]::Round($pct, 1); detalle = $detalle; error = $err
        pid = $PID; t = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    }
    try { Write-JsonAtomic $TrabajoPath $o } catch { }
}

function Set-Avance([string]$tramo, [double]$frac, [string]$texto, [string]$detalle = '') {
    $lo = $Tramos[$tramo][0]; $hi = $Tramos[$tramo][1]
    if ($frac -lt 0) { $pct = -1 } else { $pct = $lo + ($hi - $lo) * [math]::Min(1, $frac) }
    Set-Estado 'preparando' $texto $pct $detalle
}

# ------------------------------------------------------------------ red y archivos
function New-Request([string]$url, [int]$ms) {
    $sep = if ($url.Contains('?')) { '&' } else { '?' }
    $rq = [System.Net.HttpWebRequest]::Create("$url$($sep)_=$([DateTime]::UtcNow.Ticks)")
    $rq.Timeout = $ms; $rq.ReadWriteTimeout = [math]::Max($ms, 30000); $rq.UserAgent = 'Pugcraft-Launcher'
    $rq.Proxy = [System.Net.WebRequest]::GetSystemWebProxy()
    $rq
}

function Get-Web([string]$url, [int]$ms = 15000) {
    $rs = (New-Request $url $ms).GetResponse()
    try {
        $sr = New-Object System.IO.StreamReader($rs.GetResponseStream(), [System.Text.Encoding]::UTF8)
        $sr.ReadToEnd()
    } finally { $rs.Close() }
}

function Save-Web([string]$url, [string]$dest, [scriptblock]$prog) {
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dest) | Out-Null
    $part = "$dest.part"
    $rs = (New-Request $url 20000).GetResponse()
    try {
        $total = $rs.ContentLength
        $in = $rs.GetResponseStream(); $out = [System.IO.File]::Create($part)
        try {
            $buf = New-Object byte[] 262144; $done = 0L
            $sw = [System.Diagnostics.Stopwatch]::StartNew(); $last = -1000
            while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) {
                $out.Write($buf, 0, $n); $done += $n
                if ($sw.ElapsedMilliseconds - $last -ge 250) {
                    $last = $sw.ElapsedMilliseconds
                    & $prog $done $total ($done / [math]::Max(0.5, $sw.Elapsed.TotalSeconds))
                }
            }
        } finally { $out.Close(); $in.Close() }
    } finally { $rs.Close() }
    if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Force }
    Move-Item -LiteralPath $part -Destination $dest
}

function Test-Sha([string]$file, [string]$sha) {
    if (-not $sha) { return $true }
    ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant() -eq $sha.ToLowerInvariant())
}

function Format-Tam([double]$b) {
    if ($b -ge 1GB) { '{0:N1} GB' -f ($b / 1GB) } elseif ($b -ge 1MB) { '{0:N0} MB' -f ($b / 1MB) } else { '{0:N0} KB' -f ($b / 1KB) }
}

function Expand-Seguro([string]$zip, [string]$dest, [scriptblock]$prog) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    $root = [System.IO.Path]::GetFullPath($dest).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
    $z = [System.IO.Compression.ZipFile]::OpenRead($zip)
    try {
        $i = 0; $tot = $z.Entries.Count
        foreach ($e in $z.Entries) {
            $i++
            $rel = $e.FullName.Replace('/', [System.IO.Path]::DirectorySeparatorChar).Replace('\', [System.IO.Path]::DirectorySeparatorChar)
            $target = [System.IO.Path]::GetFullPath((Join-Path $root $rel))
            if (-not $target.StartsWith($root)) { throw 'El archivo descargado no es valido.' }
            if ($e.FullName.EndsWith('/') -or $e.FullName.EndsWith('\')) { New-Item -ItemType Directory -Force -Path $target | Out-Null; continue }
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null
            [System.IO.Compression.ZipFileExtensions]::ExtractToFile($e, $target, $true)
            if ($prog -and ($i % 40 -eq 0)) { & $prog ($i / $tot) }
        }
    } finally { $z.Dispose() }
}

# ------------------------------------------------------------------ herramientas (Java y Freesm)
function Install-Herramienta([string]$nombre, $info, [string]$destino, [string]$centinela, [string]$tramo, [string]$etiqueta, [bool]$limpiar) {
    $marca = Join-Path $destino '.version'
    $ver = [string]$info.version
    if ((Test-Path -LiteralPath (Join-Path $destino $centinela)) -and (Test-Path -LiteralPath $marca) -and
        (([System.IO.File]::ReadAllText($marca).Trim()) -eq $ver)) { return }
    $zip = Join-Path $Descargas "$nombre-$ver.zip"
    $url = "$Servidor/launcher/$($info.url)"
    Set-Avance $tramo 0 "Descargando $etiqueta" ''
    Write-Log "Descargando $etiqueta $ver desde $url"
    $ok = (Test-Path -LiteralPath $zip) -and (Test-Sha $zip $info.sha256)
    if (-not $ok) {
        Save-Web $url $zip { param($hecho, $total, $vel)
            $f = if ($total -gt 0) { 0.9 * $hecho / $total } else { -1 }
            $d = if ($total -gt 0) { '{0} de {1}  ({2}/s)' -f (Format-Tam $hecho), (Format-Tam $total), (Format-Tam $vel) } else { Format-Tam $hecho }
            Set-Avance $tramo $f "Descargando $etiqueta" $d
        }
        if (-not (Test-Sha $zip $info.sha256)) { Remove-Item -LiteralPath $zip -Force; throw "La descarga de $etiqueta llegó dañada. Vuelve a intentarlo." }
    }
    Set-Avance $tramo 0.92 "Instalando $etiqueta" ''
    $tmp = "$destino.nuevo"
    if ($limpiar) {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
        Expand-Seguro $zip $tmp $null
        if (Test-Path -LiteralPath $destino) {
            try { Remove-Item -LiteralPath $destino -Recurse -Force }
            catch { throw "No pude reemplazar $etiqueta. Cierra Minecraft y vuelve a intentarlo." }
        }
        Move-Item -LiteralPath $tmp -Destination $destino
    } else {
        Expand-Seguro $zip $destino $null
    }
    [System.IO.File]::WriteAllText((Join-Path $destino '.version'), $ver, $Utf8)
    Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue
    Get-ChildItem -LiteralPath $Descargas -Filter "$nombre-*.zip" -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
}

# ------------------------------------------------------------------ archivos de configuracion de Freesm
function Set-IniKeys([string]$path, $pares) {
    $crlf = $false
    $lineas = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath $path) {
        $txt = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8)
        $crlf = $txt.Contains("`r`n")
        foreach ($l in ($txt -replace "`r`n", "`n").Split("`n")) { $lineas.Add($l) }
        while ($lineas.Count -gt 0 -and $lineas[$lineas.Count - 1] -eq '') { $lineas.RemoveAt($lineas.Count - 1) }
    }
    $gen = $lineas.IndexOf('[General]')
    if ($gen -lt 0) { $lineas.Insert(0, '[General]'); $gen = 0 }
    $fin = $lineas.Count
    for ($i = $gen + 1; $i -lt $lineas.Count; $i++) { if ($lineas[$i].StartsWith('[')) { $fin = $i; break } }
    foreach ($k in $pares.Keys) {
        $linea = "$k=$($pares[$k])"; $hallado = $false
        for ($i = $gen + 1; $i -lt $fin; $i++) {
            if ($lineas[$i].StartsWith("$k=")) { $lineas[$i] = $linea; $hallado = $true; break }
        }
        if (-not $hallado) { $lineas.Insert($fin, $linea); $fin++ }
    }
    $nl = if ($crlf) { "`r`n" } else { "`n" }
    [System.IO.File]::WriteAllText($path, (($lineas -join $nl) + $nl), $Utf8)
}

# Ventanas del motor del juego (Freesm): descargas, consola. Se esconden; el avance se ve en Pugcraft.
function Hide-VentanasDe([int]$procId) {
    if (-not $IsWin) { return }
    if (-not ('PugVentanas2' -as [type])) {
        Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class PugVentanas2 {
    delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc f, IntPtr l);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int c);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, System.Text.StringBuilder s, int n);
    public static string Ocultar(uint pid) {
        var t = new System.Collections.Generic.List<string>();
        EnumWindows((h, l) => { uint p; GetWindowThreadProcessId(h, out p); if (p == pid && IsWindowVisible(h)) { var s = new System.Text.StringBuilder(512); GetWindowText(h, s, 512); t.Add(s.ToString()); ShowWindow(h, 0); } return true; }, IntPtr.Zero);
        return string.Join("\n", t.ToArray());
    }
}
'@
    }
    $t = ''
    try { $t = [PugVentanas2]::Ocultar([uint32]$procId) } catch { }
    # un aviso o error de Freesm: escondido nadie lo contestaria, asi que se corta y se dice aqui
    foreach ($x in ($t -split "`n")) {
        if ($x -and -not $script:VistasFreesm.ContainsKey($x)) { $script:VistasFreesm[$x] = $true; Write-Log "Ventana de Freesm escondida: $x" }
        if ($x -match '(?i)error|fail|warning|memory|could not|unable|crash|setup|wizard') { $script:AvisoFreesm = $x.Trim() }
    }
}

# Por que se cerro Minecraft, en palabras del jugador, mirando el final de su registro.
function Get-MotivoCierre {
    $log = Join-Path $Mc 'logs\latest.log'
    $txt = ''
    try { $txt = (Get-Content -LiteralPath $log -Tail 400 -Encoding UTF8 -ErrorAction Stop) -join "`n" } catch { }
    if ($txt -match 'zip END header not found|Unrecognized archive|ZipException|invalid (LOC|CEN) header') { return 'Un archivo del modpack está dañado. Pulsa Reparar para descargarlo de nuevo.' }
    if ($txt -match 'OutOfMemoryError') { return 'Minecraft se quedó sin memoria. Sube la memoria en Ajustes y vuelve a jugar.' }
    if ($txt -match 'Missing or unsupported mandatory dependencies|requires .* or above') { return 'Falta un mod que otro necesita, o tiene la versión equivocada. Avisa al administrador.' }
    'Minecraft se cerró por un error. Pulsa Crear informe y envíaselo al administrador.'
}

# Se queda acompanando al juego: esconde las ventanas de Freesm y, si Minecraft se cierra con error, lo dice aqui.
function Watch-Juego($f) {
    $juego = $null
    $t0 = Get-Date
    while (-not $f.HasExited -and -not $juego) {
        Hide-VentanasDe $f.Id
        if ($script:AvisoFreesm) {
            try { $f.Kill() } catch { }
            Write-Log "Freesm se paró en un aviso: $($script:AvisoFreesm)"
            if ($script:AvisoFreesm -match '(?i)memory') { throw 'No hay memoria libre suficiente para abrir el juego. Cierra otros programas o baja la memoria del juego en Ajustes.' }
            throw "El motor del juego se detuvo con un aviso: $($script:AvisoFreesm). Pulsa Crear informe y envíaselo al administrador."
        }
        if (((Get-Date) - $t0).TotalSeconds -ge 3) {
            $j = @(Get-CimInstance Win32_Process -Filter "ParentProcessId=$($f.Id)" -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^javaw?\.exe$' -and $_.CommandLine -notmatch 'packwiz' })
            if ($j.Count) { $juego = Get-Process -Id $j[0].ProcessId -ErrorAction SilentlyContinue; if ($juego) { $null = $juego.Handle } }
        }
        # con sus ventanas escondidas, un aviso de Freesm podria dejarlo esperando para siempre
        if (((Get-Date) - $t0).TotalMinutes -ge 30) { try { $f.Kill() } catch { }; throw 'El juego tardó demasiado en abrirse. Revisa tu internet y pulsa Reparar.' }
        Start-Sleep -Milliseconds 250
    }
    if (-not $juego) {
        if ($f.HasExited) {
            # lo que dijo Freesm antes de cerrarse va al registro, para que salga en el informe
            $fl = Join-Path $FreesmDir 'logs\FreesmLauncher-0.log'
            try { foreach ($x in @(Get-Content -LiteralPath $fl -Tail 300 -Encoding UTF8 -ErrorAction Stop | Where-Object { $_ -match '(?i)critical|fatal|error|fail|warning: (?!QWindows)' } | Select-Object -Last 15)) { Write-Log ("Freesm: " + $x.Trim()) } } catch { }
            throw 'El juego no llegó a abrirse. Pulsa Reparar y vuelve a intentarlo.'
        }
        return
    }
    Write-Log "Minecraft abierto (pid $($juego.Id))"
    Set-Estado 'jugando' 'Minecraft está abierto' 100 'Puedes cerrar esta ventana; el juego sigue abierto.'
    $inicio = Get-Date
    while (-not $juego.HasExited) { Hide-VentanasDe $f.Id; Start-Sleep -Milliseconds 500 }
    $codigo = $null; try { $codigo = $juego.ExitCode } catch { }
    $min = [math]::Round(((Get-Date) - $inicio).TotalMinutes, 1)
    Write-Log "Minecraft se cerró (código $codigo, $min min)"
    # Freesm se cierra solo cuando acaba el juego; si se queda con alguna ventana escondida, se cierra aqui.
    for ($i = 0; $i -lt 20 -and -not $f.HasExited; $i++) { Hide-VentanasDe $f.Id; Start-Sleep -Milliseconds 250 }
    if (-not $f.HasExited) { try { $f.Kill() } catch { } }
    if ($codigo -and $codigo -ne 0) {
        $m = Get-MotivoCierre
        Write-Log "ERROR: $m"
        Set-Estado 'error' 'Minecraft se cerró' 0 '' $m
        exit 1
    }
    Set-Estado 'inactivo' '' 0
}

# Pone el servidor en la lista de Multijugador (servers.dat, formato NBT sin comprimir), sin tocar los
# servidores que el jugador ya tenga. El juego abre en el menu principal y el servidor ya esta ahi.
function Add-ServidorLista([string]$dir, [string]$nombre) {
    if (-not (Test-DirJuego $dir)) { return }
    New-Item -ItemType Directory -Force -Path $Mc | Out-Null
    $ruta = Join-Path $Mc 'servers.dat'
    $u8 = [System.Text.Encoding]::UTF8
    $cad = { param($s) $b = $u8.GetBytes($s); , ([byte[]](@([byte](($b.Length -shr 8) -band 255), [byte]($b.Length -band 255)) + $b)) }
    $entrada = [byte[]](@(8) + (& $cad 'name') + (& $cad $nombre) + @(8) + (& $cad 'ip') + (& $cad $dir) + @(0))
    $marca = [byte[]](@(8) + (& $cad 'ip') + (& $cad $dir))
    $cab = [byte[]](@(9) + (& $cad 'servers'))
    $buscar = { param([byte[]]$h, [byte[]]$n) for ($i = 0; $i -le $h.Length - $n.Length; $i++) { $ok = $true; for ($k = 0; $k -lt $n.Length; $k++) { if ($h[$i + $k] -ne $n[$k]) { $ok = $false; break } }; if ($ok) { return $i } }; -1 }
    $nuevo = $null
    if (Test-Path -LiteralPath $ruta) {
        $b = [System.IO.File]::ReadAllBytes($ruta)
        if ((& $buscar $b $marca) -ge 0) { return }
        $i = & $buscar $b $cab
        if ($i -ge 0 -and $b.Length -ge $i + 15) {
            $p = $i + $cab.Length
            $n = ([int]$b[$p + 1] -shl 24) -bor ([int]$b[$p + 2] -shl 16) -bor ([int]$b[$p + 3] -shl 8) -bor [int]$b[$p + 4]
            if ($b[$p] -eq 10 -or $n -eq 0) {
                $n++
                $l = New-Object System.Collections.Generic.List[byte]
                $l.AddRange([byte[]]$b[0..($p - 1)])
                $l.AddRange([byte[]]@(10, (($n -shr 24) -band 255), (($n -shr 16) -band 255), (($n -shr 8) -band 255), ($n -band 255)))
                $l.AddRange($entrada)
                if ($b.Length -gt $p + 5) { $l.AddRange([byte[]]$b[($p + 5)..($b.Length - 1)]) }
                $nuevo = $l.ToArray()
            }
        }
        if (-not $nuevo) { Copy-Item -LiteralPath $ruta -Destination "$ruta.antes" -Force }
    }
    if (-not $nuevo) { $nuevo = [byte[]](@(10, 0, 0) + $cab + @(10, 0, 0, 0, 1) + $entrada + @(0)) }
    [System.IO.File]::WriteAllBytes($ruta, $nuevo)
    Write-Log "Servidor $dir en la lista de Multijugador"
}

function Initialize-Freesm {
    $p = Join-Path $FreesmDir 'portable.txt'
    if (-not (Test-Path -LiteralPath $p)) { [System.IO.File]::WriteAllText($p, '', $Utf8) }
    # Ajustes para que Freesm no muestre asistentes ni busque actualizaciones por su cuenta.
    Set-IniKeys (Join-Path $FreesmDir 'freesmlauncher.cfg') ([ordered]@{
        ConfigVersion = '1.3'; Language = 'en_US'; IgnoreJavaWizard = 'true'; AutomaticJavaDownload = 'false'
        AutomaticJavaSwitch = 'false'; IgnoreJavaCompatibility = 'true'; InstanceDir = 'instances'; JavaDir = 'java'
        FlameKeyShouldBeFetchedOnStartup = 'false'; QuitAfterGameStop = 'true'
        # nada de consola: lo que pasa se ve en Pugcraft
        ShowConsole = 'false'; AutoCloseConsole = 'true'; ShowConsoleOnError = 'false'
        # sin preguntas que nadie veria (las ventanas de Freesm estan escondidas)
        LowMemWarning = 'false'
        # sin el asistente de primera vez (preguntaba si descargar Java y se quedaba escondido esperando)
        UserAskedAboutAutomaticJavaDownload = 'true'
        # datos de versiones del juego desde el servidor del modpack, si los publica (no depende de meta.freesmlauncher.org)
        MetaURLOverride = $(try { $null = Get-Web "$Servidor/meta/index.json" 10000; "$Servidor/meta/" } catch { '' })
    })
    Set-IniKeys (Join-Path $FreesmDir 'prismlauncher_update.cfg') ([ordered]@{ auto_check = 'false' })
}

function Initialize-Instancia($remoto) {
    New-Item -ItemType Directory -Force -Path $Mc | Out-Null
    $cfg = Join-Path $InstDir 'instance.cfg'
    $javaw = if ($IsWin) { Join-Path $JavaDir 'bin\javaw.exe' } else { Join-Path $JavaDir 'bin/java' }
    Set-IniKeys $cfg ([ordered]@{
        InstanceType = 'OneSix'; name = 'Pugcraft'; iconKey = 'default'
        # el modpack ya lo pone al dia Pugcraft antes de abrir Freesm: repetirlo al lanzar costaba otro minuto
        OverrideCommands = 'false'; PreLaunchCommand = ''
        OverrideMemory = 'true'; MinMemAlloc = '2048'; MaxMemAlloc = "$RamMB"
        OverrideJavaArgs = 'true'; JvmArgs = '-XX:+UseG1GC -XX:+UnlockExperimentalVMOptions -XX:MaxGCPauseMillis=40 -XX:G1NewSizePercent=30 -XX:G1ReservePercent=20'
        OverrideJavaLocation = 'true'; JavaPath = $javaw.Replace('\', '/'); AutomaticJava = 'false'; IgnoreJavaCompatibility = 'true'
        OverrideMiscellaneous = 'true'; QuitAfterGameStop = 'true'
        OverrideConsole = 'true'; ShowConsole = 'false'; AutoCloseConsole = 'true'; ShowConsoleOnError = 'false'
        LowMemWarning = 'false'
    })
    # Se reescribe también cuando el administrador cambió Minecraft o NeoForge: si no, el jugador se queda con la versión vieja.
    $mmc = Join-Path $InstDir 'mmc-pack.json'
    $actual = Read-JsonSafe $mmc
    $alDia = $false
    if ($actual -and $actual.components) {
        $mcV = ($actual.components | Where-Object { $_.uid -eq 'net.minecraft' } | Select-Object -First 1).version
        $nfV = ($actual.components | Where-Object { $_.uid -eq 'net.neoforged' } | Select-Object -First 1).version
        $alDia = ($mcV -eq [string]$remoto.minecraft) -and ($nfV -eq [string]$remoto.neoforge)
    }
    if (-not $alDia) {
        if ($actual) { Write-Log "Cambio de juego en la instancia: NeoForge $nfV -> $($remoto.neoforge), Minecraft $mcV -> $($remoto.minecraft)" }
        $j = @"
{
  "components": [
    { "uid": "org.lwjgl3", "version": "3.3.3", "dependencyOnly": true },
    { "uid": "net.minecraft", "version": "$($remoto.minecraft)", "important": true },
    { "uid": "net.neoforged", "version": "$($remoto.neoforge)" }
  ],
  "formatVersion": 1
}
"@
        [System.IO.File]::WriteAllText($mmc, $j, $Utf8)
    }
}

# Cuenta sin premium: mismo formato y mismo UUID que usa Freesm para las cuentas "Offline".
function Set-CuentaOffline([string]$nombre) {
    $path = Join-Path $FreesmDir 'accounts.json'
    $lista = New-Object System.Collections.ArrayList
    $existente = Read-JsonSafe $path
    if ($existente -and $existente.accounts) {
        foreach ($a in @($existente.accounts)) {
            $esMia = ($a.type -eq 'Offline' -and $a.profile.name -eq $nombre)
            if (-not $esMia) {
                $a | Add-Member -NotePropertyName active -NotePropertyValue $false -Force
                [void]$lista.Add($a)
            }
        }
    }
    $md5 = [System.Security.Cryptography.MD5]::Create().ComputeHash([System.Text.Encoding]::UTF8.GetBytes("OfflinePlayer:$nombre"))
    $md5[6] = ($md5[6] -band 0x0f) -bor 0x30; $md5[8] = ($md5[8] -band 0x3f) -bor 0x80
    $id = -join ($md5 | ForEach-Object { '{0:x2}' -f $_ })
    $tok = New-Object byte[] 16; [void][System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($tok)
    $cuenta = [ordered]@{
        active = $true
        entitlement = [ordered]@{ canPlayMinecraft = $true; ownsMinecraft = $true }
        profile = [ordered]@{ capes = @(); id = $id; name = $nombre; skin = [ordered]@{ id = ''; url = ''; variant = '' } }
        type = 'Offline'
        ygg = [ordered]@{
            extra = [ordered]@{ clientToken = (-join ($tok | ForEach-Object { '{0:x2}' -f $_ })); userName = $nombre }
            iat = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds(); token = '0'
        }
    }
    [void]$lista.Add($cuenta)
    Write-JsonAtomic $path ([ordered]@{ accounts = @($lista); formatVersion = 3 })
}

# ------------------------------------------------------------------ actualizacion del modpack
function Read-Nuevas([string]$path, $estado) {
    if (-not (Test-Path -LiteralPath $path)) { return @() }
    $fs = [System.IO.File]::Open($path, 'Open', 'Read', 'ReadWrite')
    try {
        [void]$fs.Seek($estado.pos, 'Begin')
        $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
        $t = $sr.ReadToEnd(); $estado.pos = $fs.Position
    } finally { $fs.Close() }
    $t = $estado.resto + $t
    $partes = $t -split "`r?`n"
    $estado.resto = $partes[$partes.Count - 1]
    if ($partes.Count -le 1) { return @() }
    $partes[0..($partes.Count - 2)]
}

function Invoke-Packwiz([string]$javaExe) {
    $salida = Join-Path $EstadoDir 'packwiz-salida.txt'; $errores = Join-Path $EstadoDir 'packwiz-errores.txt'
    foreach ($f in $salida, $errores) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force } }
    $a = "-jar `"$Mc$([System.IO.Path]::DirectorySeparatorChar)packwiz-installer-bootstrap.jar`" --bootstrap-no-update --bootstrap-main-jar `"$Mc$([System.IO.Path]::DirectorySeparatorChar)packwiz-installer.jar`" --pack-folder `"$Mc`" --multimc-folder `"$InstDir`" -g `"$Servidor/pack.toml`""
    $p = Start-Process -FilePath $javaExe -ArgumentList $a -WorkingDirectory $Mc -RedirectStandardOutput $salida -RedirectStandardError $errores -NoNewWindow -PassThru
    $null = $p.Handle
    $lector = @{ pos = 0L; resto = '' }; $ultimas = New-Object System.Collections.Generic.List[string]
    $n = 0; $total = 0; $inicio = Get-Date; $texto = 'Revisando archivos'
    while (-not $p.HasExited) {
        Start-Sleep -Milliseconds 300
        foreach ($l in (Read-Nuevas $salida $lector)) {
            $ultimas.Add($l)
            if ($l -match '^\((\d+)/(\d+)\)\s') { $n = [int]$Matches[1]; $total = [int]$Matches[2] }
            elseif ($l -match 'Validating|Comparing|Checking') { $texto = 'Revisando archivos' }
            elseif ($l -match 'Loading') { $texto = 'Leyendo la lista de archivos' }
        }
        if ($total -gt 1) {
            $seg = ((Get-Date) - $inicio).TotalSeconds
            $det = "$n de $total archivos"
            if ($n -gt 20 -and $seg -gt 5) {
                $resta = [int](($total - $n) * $seg / $n)
                if ($resta -ge 90) { $det += ('  (quedan unos {0} min)' -f [math]::Ceiling($resta / 60)) } elseif ($resta -gt 5) { $det += "  (quedan unos $resta s)" }
            }
            Set-Avance 'mods' ($n / $total) 'Descargando mods y archivos' $det
        } else { Set-Avance 'mods' -1 $texto '' }
    }
    $p.WaitForExit()
    foreach ($l in (Read-Nuevas $salida $lector)) { $ultimas.Add($l) }
    $codigo = $p.ExitCode
    $err = ''
    if (Test-Path -LiteralPath $errores) { $err = [System.IO.File]::ReadAllText($errores, [System.Text.Encoding]::UTF8).Trim() }
    foreach ($l in ($ultimas | Select-Object -Last 15)) { Write-Log "packwiz: $l" }
    if ($err) { Write-Log "packwiz (errores): $err" }
    [pscustomobject]@{ Codigo = $codigo; Ultimas = @($ultimas); Errores = $err }
}

function Update-Pack($remoto, $herr) {
    # los dos .jar del instalador viajan con el servidor; se copian a la instancia
    foreach ($j in @($herr.packwiz)) {
        $dest = Join-Path $Mc $j.nombre
        if (-not ((Test-Path -LiteralPath $dest) -and (Test-Sha $dest $j.sha256))) {
            Save-Web "$Servidor/launcher/$($j.url)" $dest { param($h, $t, $v) }
            if (-not (Test-Sha $dest $j.sha256)) { throw 'El instalador de mods llegó dañado. Vuelve a intentarlo.' }
        }
    }
    if ($Reparar) {
        $pj = Join-Path $Mc 'packwiz.json'
        if (Test-Path -LiteralPath $pj) { Remove-Item -LiteralPath $pj -Force }
        Write-Log 'Reparacion: se revisara cada archivo'
    }
    # misma version ya instalada entera: no hace falta revisar los ~12.000 archivos uno a uno (Reparar si lo hace)
    $ins = Read-JsonSafe (Join-Path $Datos 'instalado.json')
    if (-not $Reparar -and $ins -and [string]$ins.version -eq [string]$remoto.version -and [string]$ins.neoforge -eq [string]$remoto.neoforge -and
        (Test-Path -LiteralPath (Join-Path $Mc 'packwiz.json')) -and (Test-Path -LiteralPath (Join-Path $Mc 'mods'))) {
        Write-Log "Modpack $($remoto.version) ya instalado: no se revisan los archivos"
        return
    }
    $javaExe = if ($JavaPrueba) { $JavaPrueba } elseif ($IsWin) { Join-Path $JavaDir 'bin\java.exe' } else { Join-Path $JavaDir 'bin/java' }
    Set-Avance 'mods' -1 'Leyendo la lista de archivos' ''
    $r = $null
    for ($intento = 1; $intento -le 3; $intento++) {
        $r = Invoke-Packwiz $javaExe
        if ($r.Codigo -eq 0) { break }
        Write-Log "Instalador de mods termino con codigo $($r.Codigo) (intento $intento)"
        Start-Sleep -Seconds 2
    }
    if ($r.Codigo -ne 0) {
        $detalle = (($r.Ultimas | Select-Object -Last 3) -join ' / ')
        if ($r.Errores) { $detalle = ($r.Errores -split "`r?`n" | Select-Object -First 2) -join ' / ' }
        throw "No se pudieron descargar todos los archivos. $detalle"
    }
    $o = [ordered]@{ version = [string]$remoto.version; minecraft = [string]$remoto.minecraft; neoforge = [string]$remoto.neoforge
                     fecha = (Get-Date -Format 'yyyy-MM-dd HH:mm') }
    Write-JsonAtomic (Join-Path $Datos 'instalado.json') $o
}

# ------------------------------------------------------------------ programa principal
function Get-Remoto {
    $t = Get-Web "$Servidor/pack.toml"
    $r = @{ version = ''; minecraft = ''; neoforge = '' }
    if ($t -match '(?m)^version\s*=\s*"([^"]+)"') { $r.version = $Matches[1] }
    if ($t -match '(?m)^minecraft\s*=\s*"([^"]+)"') { $r.minecraft = $Matches[1] }
    if ($t -match '(?m)^neoforge\s*=\s*"([^"]+)"') { $r.neoforge = $Matches[1] }
    [pscustomobject]$r
}

try {
    Write-Log "---- inicio (tipo=$Tipo, nombre=$Nombre, reparar=$($Reparar.IsPresent), sinActualizar=$($SinActualizar.IsPresent))"
    $instalado = Read-JsonSafe (Join-Path $Datos 'instalado.json')
    if ($Tipo -eq 'offline' -and $Nombre -notmatch '^[A-Za-z0-9_]{3,16}$') { throw 'El nombre debe tener de 3 a 16 letras, números o guion bajo.' }

    Set-Avance 'servidor' 0 'Conectando con el servidor' ''
    $remoto = $null; $herr = $null; $sinRed = $false
    try {
        $remoto = Get-Remoto
        $herr = (Get-Web "$Servidor/launcher/herramientas.json") | ConvertFrom-Json
    } catch {
        Write-Log "Sin conexion con el servidor: $($_.Exception.Message)"
        if ($instalado -and (Test-Path -LiteralPath (Join-Path $FreesmDir 'freesmlauncher.exe'))) { $sinRed = $true }
        else { throw 'No se pudo conectar con el servidor. Revisa tu internet y que el servidor esté encendido.' }
    }

    if (-not $sinRed -and -not $SinActualizar) {
        Install-Herramienta 'java' $herr.java $JavaDir $(if ($IsWin) { 'bin\javaw.exe' } else { 'bin/java' }) 'java' 'Java' $true
        Install-Herramienta 'freesm' $herr.freesm $FreesmDir 'manifest.txt' 'freesm' 'el motor del juego' $false
        Initialize-Freesm
        Initialize-Instancia $remoto
        if ($Tipo -eq 'offline') { Set-CuentaOffline $Nombre }
        Update-Pack $remoto $herr
    } else {
        Initialize-Freesm
        if ($Tipo -eq 'offline') { Set-CuentaOffline $Nombre }
    }

    if ($Prueba) { Set-Estado 'listo' 'Todo listo (modo prueba: no se abre el juego)' 100; Write-Log 'Fin (prueba)'; exit 0 }

    Set-Avance 'lanzar' 0 'Abriendo Minecraft' 'La primera vez puede tardar unos minutos mientras se prepara el juego.'
    $exe = Join-Path $FreesmDir 'freesmlauncher.exe'
    if (-not (Test-Path -LiteralPath $exe)) { throw 'Falta el motor del juego. Pulsa Jugar para reinstalarlo.' }
    $argLine = "-d `"$FreesmDir`" -l $InstId"
    if ($Tipo -eq 'offline') { $argLine += " -a `"$Nombre`"" }
    try { Add-ServidorLista $Lista 'Pugcraft' } catch { Write-Log "No se pudo poner el servidor en la lista: $($_.Exception.Message)" }
    if ($Directo -and (Test-DirJuego $Lista)) { $argLine += " -s `"$Lista`"" }
    $f = Start-Process -FilePath $exe -ArgumentList $argLine -WorkingDirectory $FreesmDir -PassThru
    Write-Log "Freesm lanzado (pid $($f.Id))"
    Watch-Juego $f
} catch {
    $msg = $_.Exception.Message
    Write-Log "ERROR: $msg`r`n$($_.ScriptStackTrace)"
    Set-Estado 'error' 'Algo salió mal' 0 '' $msg
    exit 1
}
