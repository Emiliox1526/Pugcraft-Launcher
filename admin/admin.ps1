# Pugcraft - motor de administrador.
# Lo normal es usar la ventana (Administrador.exe). Desde consola tambien funciona:
#   admin.ps1                 menu sencillo
#   admin.ps1 cambios         muestra que se subiria, sin subir nada
#   admin.ps1 publicar        publica los cambios (pregunta que cambio)
#   admin.ps1 publicar -Mensaje "Nuevas armas" [-Version 1.2.0]
#   admin.ps1 jugadores       crea el .exe para tus amigos
#   admin.ps1 restaurar -Restaurar 1.0.0   vuelve a publicar una version guardada
#   admin.ps1 comunidad       publica anuncio, normas y enlaces, sin cambiar de version
#   admin.ps1 launcher        publica solo el launcher y sus herramientas
#   admin.ps1 servir          enciende el servidor local de pruebas
#   admin.ps1 local           modo de prueba: publica en una carpeta de este PC
#   admin.ps1 configurar      datos del VPS y clave SSH
#   admin.ps1 resubir         olvida lo publicado y vuelve a subir todo
# Compatible con Windows PowerShell 5.1.
param(
    [Parameter(Position = 0)][string]$Comando = '',
    [string]$Mensaje = '',
    [string]$Version = '',
    [string]$Restaurar = '',
    [int]$Puerto = 8080,
    [switch]$Auto,     # sin preguntas (lo usa la ventana)
    [switch]$Tarea,    # deja el avance en estado\tarea.json (lo usa la ventana)
    [switch]$Forzar
)
$ErrorActionPreference = 'Stop'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }
$Tool    = $PSScriptRoot
$Launcher = Join-Path (Split-Path -Parent $Tool) 'launcher'
$CfgPath = Join-Path $Tool 'admin-config.json'
$Estado  = Join-Path $Tool 'estado'
$HashDb  = Join-Path $Estado 'hashes.json'
$PubDb   = Join-Path $Estado 'publicado.json'
$LogPath = Join-Path $Estado 'changelog.txt'
$LauDb   = Join-Path $Estado 'launcher-publicado.json'
$LauHash = Join-Path $Estado 'launcher-hashes.json'
$ModsDb  = Join-Path $Estado 'mods.json'
$Copias  = Join-Path $Tool 'copias'
$TareaPath = Join-Path $Estado 'tarea.json'
$TareaLog  = Join-Path $Estado 'tarea.log'
$Utf8    = New-Object System.Text.UTF8Encoding $false
New-Item -ItemType Directory -Force -Path $Estado | Out-Null
. (Join-Path $Launcher 'app/servidor.ps1')    # Write-JsonAtomic, Read-JsonSafe, New-ProgramaJugador
$script:TareaNombre = $Comando

function Write-Text($path, [string]$text) {
    [System.IO.File]::WriteAllText($path, $text.Replace("`r`n", "`n"), $Utf8)
}

# ---------------------------------------------------------------- mensajes y avance
function Say([string]$t, [string]$color = '') {
    if ($color) { Write-Host $t -ForegroundColor $color } else { Write-Host $t }
    if ($Tarea) { try { [System.IO.File]::AppendAllText($TareaLog, $t + "`n", $Utf8) } catch { } }
}
function Set-Tarea([string]$texto, [double]$pct = -1) {
    if (-not $Tarea) { return }
    try {
        Write-JsonAtomic $TareaPath ([ordered]@{ nombre = $script:TareaNombre; activa = $true; texto = $texto; pct = [math]::Round($pct, 1)
            error = ''; pid = $PID; t = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() })
    } catch { }
}
function Stop-Tarea([string]$err = '', [string]$texto = '') {
    if (-not $Tarea) { return }
    try {
        Write-JsonAtomic $TareaPath ([ordered]@{ nombre = $script:TareaNombre; activa = $false; texto = $texto; pct = $(if ($err) { -1 } else { 100 })
            error = $err; pid = $PID; t = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() })
    } catch { }
}
function Read-Peticion {
    $p = Read-JsonSafe (Join-Path $Estado 'peticion.json')
    if ($p) {
        if ($p.mensaje) { $script:Mensaje = [string]$p.mensaje }
        if ($p.version) { $script:Version = [string]$p.version }
        if ($p.restaurar) { $script:Restaurar = [string]$p.restaurar }
        # se usa una sola vez: una peticion vieja no debe repetirse en la siguiente publicacion
        Remove-Item -LiteralPath (Join-Path $Estado 'peticion.json') -Force -ErrorAction SilentlyContinue
    }
}

# ---------------------------------------------------------------- configuracion
function New-DefaultConfig {
    [ordered]@{
        PackDir   = ''
        PackName  = 'Pugcraft'
        Mode      = 'local'
        LocalDir  = ''
        Version   = '1.0.0'
        Minecraft = '1.21.1'
        NeoForge  = '21.1.267'
        VpsHost   = ''
        VpsUser   = 'pugcraft'
        VpsPort   = 22
        RemoteDir = ''
        PublicUrl = ''
        KeyFile   = (Join-Path $HOME '.ssh\pugcraft_admin')
        FreesmDir = (Join-Path $Tool 'FreesmLauncher')
        RamMB     = 6144
        Include   = @('mods', 'config', 'defaultconfigs', 'resourcepacks', 'shaderpacks', 'options.txt')
        Exclude   = @('*.disabled', 'config/spark/*', '*.log', '*.bak')
        Preserve  = @('options.txt')
        CopiasMax = 5
        DiscordWebhook = ''
        Comunidad = [pscustomobject]@{ servidor = ''; aviso = ''; mantenimiento = $false; normas = ''; discord = ''; web = '' }
    }
}

function Get-Config {
    if (-not (Test-Path -LiteralPath $CfgPath)) {
        Write-Text $CfgPath ((New-DefaultConfig) | ConvertTo-Json -Depth 5)
    }
    $cfg = Get-Content -LiteralPath $CfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $def = New-DefaultConfig
    foreach ($k in $def.Keys) {
        if (-not ($cfg.PSObject.Properties.Name -contains $k)) { $cfg | Add-Member -NotePropertyName $k -NotePropertyValue $def[$k] }
    }
    $cfg
}

function Save-Config($cfg) { Write-Text $CfgPath ($cfg | ConvertTo-Json -Depth 5) }

function Reset-Publicado {
    foreach ($f in $PubDb, $LauDb) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force } }
}

function Assert-Vps($cfg) {
    foreach ($k in 'VpsHost', 'RemoteDir', 'PublicUrl') {
        if (-not $cfg.$k) { throw "Falta '$k'. Completa los datos del servidor en Ajustes." }
    }
    if (-not (Test-Path -LiteralPath $cfg.KeyFile)) { throw "No existe la clave $($cfg.KeyFile). Pulsa 'Crear clave y probar' en Ajustes." }
    foreach ($exe in 'ssh', 'scp', 'tar') {
        if (-not (Get-Command $exe -ErrorAction SilentlyContinue)) {
            throw "No encuentro '$exe'. Activa 'Cliente OpenSSH' en Configuración > Aplicaciones > Características opcionales."
        }
    }
}

function Read-Default($prompt, $current) {
    $v = Read-Host "$prompt [$current]"
    if ([string]::IsNullOrWhiteSpace($v)) { $current } else { $v.Trim() }
}

# Modo local: publica en una carpeta de este PC y la sirve "admin.ps1 servir" en 127.0.0.1:8080
function Set-ModoLocal {
    $cfg = Get-Config
    $secret = $null
    if ($cfg.PublicUrl -match '^http://127\.0\.0\.1:8080/([0-9a-f]{32})$') { $secret = $Matches[1] }
    if (-not $secret) { $secret = -join ((1..16) | ForEach-Object { '{0:x2}' -f (Get-Random -Maximum 256) }) }
    if ($cfg.Mode -ne 'local') { Reset-Publicado }
    $cfg | Add-Member -NotePropertyName Mode -NotePropertyValue 'local' -Force
    $cfg.LocalDir  = Join-Path (Join-Path $Tool 'web') $secret
    $cfg.PublicUrl = "http://127.0.0.1:8080/$secret"
    Save-Config $cfg
    New-Item -ItemType Directory -Force -Path $cfg.LocalDir | Out-Null
    Say "Modo local listo. Se publicará en: $($cfg.LocalDir)" 'Green'
}

function Invoke-Local {
    $cfg = Get-Config
    if (-not $Auto) {
        $cfg.PackDir = Read-Default 'Carpeta del modpack' $cfg.PackDir
        $cfg.RamMB   = [int](Read-Default 'RAM para los jugadores en MB' $cfg.RamMB)
        Save-Config $cfg
    }
    Set-ModoLocal
}

function Invoke-Configurar {
    $cfg = Get-Config
    if (-not (Get-Command ssh-keygen -ErrorAction SilentlyContinue)) {
        throw "No encuentro ssh-keygen. Activa 'Cliente OpenSSH' en Configuración > Aplicaciones > Características opcionales."
    }
    if (-not $Auto) {
        $cfg.PackDir   = Read-Default 'Carpeta del modpack' $cfg.PackDir
        $cfg.VpsHost   = Read-Default 'IP o dominio del VPS' $cfg.VpsHost
        $cfg.VpsPort   = [int](Read-Default 'Puerto SSH' $cfg.VpsPort)
        $cfg.RemoteDir = Read-Default 'Carpeta remota (la imprime instalar-vps.sh)' $cfg.RemoteDir
        $cfg.PublicUrl = (Read-Default 'URL pública (la imprime instalar-vps.sh)' $cfg.PublicUrl).TrimEnd('/')
        $cfg.RamMB     = [int](Read-Default 'RAM para los jugadores en MB' $cfg.RamMB)
    }
    if (-not (Test-Path -LiteralPath $cfg.KeyFile)) {
        New-Item -ItemType Directory -Force -Path (Split-Path $cfg.KeyFile) | Out-Null
        # cmd pasa bien la contrasena vacia ("") a ssh-keygen en cualquier version de PowerShell
        cmd /c "ssh-keygen -t ed25519 -f `"$($cfg.KeyFile)`" -N `"`" -C pugcraft-admin" | Out-Null
        Say "Clave SSH creada: $($cfg.KeyFile)" 'Green'
    }
    if ($cfg.Mode -ne 'vps') { Reset-Publicado }
    $cfg | Add-Member -NotePropertyName Mode -NotePropertyValue 'vps' -Force
    Save-Config $cfg
    Say ''
    Say 'Clave pública (pásala a instalar-vps.sh en el VPS):' 'Cyan'
    Say ((Get-Content -LiteralPath ($cfg.KeyFile + '.pub') -Raw).Trim())
    if ($cfg.VpsHost -and $cfg.RemoteDir) {
        Say ''; Say 'Probando conexión...'
        $r = & ssh -i $cfg.KeyFile -p $cfg.VpsPort -o StrictHostKeyChecking=accept-new -o BatchMode=yes "$($cfg.VpsUser)@$($cfg.VpsHost)" "test -w '$($cfg.RemoteDir)' && echo CONEXION_OK" 2>&1
        Say (($r | Out-String).Trim())
        if (($r | Out-String) -notmatch 'CONEXION_OK') { throw 'No se pudo conectar con el servidor. Revisa los datos y que la clave pública esté instalada.' }
        Say 'Conexión correcta.' 'Green'
    }
}

# ---------------------------------------------------------------- escaneo y hashes del modpack
function Get-PackFiles($cfg) {
    if (-not $cfg.PackDir) { throw 'Elige la carpeta del modpack en Ajustes.' }
    if (-not (Test-Path -LiteralPath $cfg.PackDir)) { throw "No existe la carpeta del modpack: $($cfg.PackDir). Elige otra en Ajustes." }
    $root = (Resolve-Path -LiteralPath $cfg.PackDir).ProviderPath.TrimEnd('\')
    $out = New-Object System.Collections.Generic.List[object]
    foreach ($inc in $cfg.Include) {
        $p = Join-Path $root $inc
        if (Test-Path -LiteralPath $p -PathType Leaf) { $items = @(Get-Item -LiteralPath $p -Force) }
        elseif (Test-Path -LiteralPath $p -PathType Container) { $items = @(Get-ChildItem -LiteralPath $p -Recurse -File -Force) }
        else { continue }
        foreach ($f in $items) {
            $rel = $f.FullName.Substring($root.Length + 1).Replace('\', '/')
            $skip = $false
            foreach ($ex in $cfg.Exclude) { if ($rel -like $ex) { $skip = $true; break } }
            if (-not $skip) { $out.Add([pscustomobject]@{ Rel = $rel; File = $f }) }
        }
    }
    [pscustomobject]@{ Root = $root; Files = $out }
}

function Read-Db($path) {
    $h = @{}
    if (Test-Path -LiteralPath $path) {
        $j = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($e in $j) { $h[$e.p] = $e }
    }
    $h
}

function Get-Hashes($scan) {
    $old = Read-Db $HashDb
    $new = @{}
    $n = 0; $total = $scan.Files.Count
    foreach ($x in $scan.Files) {
        $n++
        if ($n % 100 -eq 0) { Set-Tarea ('Revisando archivos ({0} de {1})' -f $n, $total) ($n * 15 / $total) }
        $size = $x.File.Length; $time = $x.File.LastWriteTimeUtc.Ticks
        $c = $old[$x.Rel]
        if ($c -and $c.s -eq $size -and $c.t -eq $time) { $h = $c.h }
        else { $h = (Get-FileHash -LiteralPath $x.File.FullName -Algorithm SHA256).Hash.ToLowerInvariant() }
        $new[$x.Rel] = [pscustomobject]@{ p = $x.Rel; s = $size; t = $time; h = $h }
    }
    Write-Text $HashDb (ConvertTo-Json -InputObject @($new.Values) -Compress)
    $new
}

function ConvertTo-TomlString([string]$s) {
    '"' + $s.Replace('\', '\\').Replace('"', '\"').Replace("`t", '\t') + '"'
}

function Get-Diff($cur) {
    $pub = Read-Db $PubDb
    $nuevos = @($cur.Keys | Where-Object { -not $pub.ContainsKey($_) } | Sort-Object)
    $modif  = @($cur.Keys | Where-Object { $pub.ContainsKey($_) -and $pub[$_].h -ne $cur[$_].h } | Sort-Object)
    $removed = @($pub.Keys | Where-Object { -not $cur.ContainsKey($_) } | Sort-Object)
    [pscustomobject]@{ Nuevos = $nuevos; Modificados = $modif; Changed = @($nuevos + $modif | Sort-Object); Removed = $removed }
}

function Show-Diff($diff, $cur) {
    $bytes = 0; foreach ($r in $diff.Changed) { $bytes += $cur[$r].s }
    Say ("Archivos nuevos o cambiados: {0} ({1:N1} MB)" -f $diff.Changed.Count, ($bytes / 1MB)) 'Cyan'
    $diff.Changed | Select-Object -First 25 | ForEach-Object { Say "  + $_" }
    if ($diff.Changed.Count -gt 25) { Say "  ... y $($diff.Changed.Count - 25) más" }
    Say "Archivos que se borrarán a los jugadores: $($diff.Removed.Count)" 'Yellow'
    $diff.Removed | Select-Object -First 25 | ForEach-Object { Say "  - $_" }
    if ($diff.Removed.Count -gt 25) { Say "  ... y $($diff.Removed.Count - 25) más" }
}

function Step-Version([string]$v) {
    $p = $v.Split('.'); while ($p.Count -lt 3) { $p += '0' }
    $p[2] = [string]([int]$p[2] + 1); $p -join '.'
}

# ---------------------------------------------------------------- launcher, Freesm y Java para los jugadores
function New-ZipDesdeLista([string]$zipPath, [string]$baseDir, $rels) {
    Add-Type -AssemblyName System.IO.Compression
    if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
    $fs = [System.IO.File]::Create($zipPath)
    $za = New-Object System.IO.Compression.ZipArchive($fs, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        $n = 0
        foreach ($r in $rels) {
            $n++
            $entry = $za.CreateEntry($r.Replace('\', '/'), [System.IO.Compression.CompressionLevel]::Optimal)
            $es = $entry.Open(); $in = [System.IO.File]::OpenRead((Join-Path $baseDir $r))
            try { $in.CopyTo($es) } finally { $in.Dispose(); $es.Dispose() }
            if ($n % 200 -eq 0) { Set-Tarea "Empaquetando ($n de $(@($rels).Count))" }
        }
    } finally { $za.Dispose(); $fs.Dispose() }
}

function Get-RelFiles([string]$dir) {
    $root = (Resolve-Path -LiteralPath $dir).ProviderPath.TrimEnd('\', '/')
    # GetFiles conserva la ruta tal cual; Get-ChildItem expande las cortas (C:\Users\NOMBRE~1) y cambia el largo
    @([System.IO.Directory]::GetFiles($root, '*', 'AllDirectories') | ForEach-Object { $_.Substring($root.Length + 1) })
}

# Descarga una herramienta desde su pagina oficial (origenes.json) y comprueba su SHA-256.
function Save-Origen([string]$clave, [string]$dest) {
    $o = (Get-Content -LiteralPath (Join-Path $Tool 'origenes.json') -Raw -Encoding UTF8 | ConvertFrom-Json).$clave
    if (-not $o) { throw "Falta '$clave' en origenes.json." }
    Set-Tarea "Descargando $($o.nombre)" -1; Say "Descargando $($o.nombre)..."
    $part = "$dest.part"
    $wc = New-Object System.Net.WebClient
    try { $wc.DownloadFile([string]$o.url, $part) }
    catch {
        Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue
        throw "No pude descargar $($o.nombre). Revisa tu internet y vuelve a intentarlo. ($($_.Exception.Message))"
    } finally { $wc.Dispose() }
    if ((Get-FileHash -LiteralPath $part -Algorithm SHA256).Hash -ne [string]$o.sha256) {
        Remove-Item -LiteralPath $part -Force
        throw "La descarga de $($o.nombre) no coincide con la esperada. Vuelve a intentarlo."
    }
    Move-Item -LiteralPath $part -Destination $dest -Force
}

# Copia un .zip quitando su carpeta superior (jdk-21.../bin/java.exe pasa a bin/java.exe).
function Convert-ZipSinRaiz([string]$origen, [string]$destino) {
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    if (Test-Path -LiteralPath $destino) { Remove-Item -LiteralPath $destino -Force }
    $in = [System.IO.Compression.ZipFile]::OpenRead($origen)
    $fs = [System.IO.File]::Create($destino)
    $out = New-Object System.IO.Compression.ZipArchive($fs, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($e in $in.Entries) {
            $i = $e.FullName.IndexOf('/')
            if ($i -lt 0 -or $e.FullName.EndsWith('/')) { continue }
            $n = $out.CreateEntry($e.FullName.Substring($i + 1), [System.IO.Compression.CompressionLevel]::Optimal)
            $a = $e.Open(); $b = $n.Open()
            try { $a.CopyTo($b) } finally { $b.Dispose(); $a.Dispose() }
        }
    } finally { $out.Dispose(); $fs.Dispose(); $in.Dispose() }
}

# Java que pide la version de Minecraft de Ajustes, segun los datos de versiones de Prism (21 si no se sabe).
function Get-JavaMayor($cfg) {
    try {
        $wc = New-Object System.Net.WebClient; $wc.Headers['User-Agent'] = 'Pugcraft-Launcher'
        $j = $wc.DownloadString("https://meta.prismlauncher.org/v1/net.minecraft/$([string]$cfg.Minecraft).json") | ConvertFrom-Json
        $m = @($j.compatibleJavaMajors | ForEach-Object { [int]$_ }) | Sort-Object -Descending | Select-Object -First 1
        if ($m) { return [int]$m }
    } catch { }
    if ([string]$cfg.Minecraft -match '^(2[6-9]|[3-9]\d)\.') { return 25 }
    21
}
function Get-JavaMayorDe([string]$dir) {
    $r = Join-Path $dir 'release'
    if (-not (Test-Path -LiteralPath $r)) { return 0 }
    $m = [regex]::Match([System.IO.File]::ReadAllText($r), 'JAVA_VERSION="(?:1\.)?(\d+)')
    if ($m.Success) { [int]$m.Groups[1].Value } else { 0 }
}

# Prepara bin\: usa el Freesm y el Java de este PC si existen; si no, los descarga.
function Initialize-Herramientas($cfg) {
    $bin = Join-Path $Tool 'bin'
    New-Item -ItemType Directory -Force -Path $bin | Out-Null
    $fz = Join-Path $bin 'freesm.zip'; $jz = Join-Path $bin 'java.zip'
    foreach ($j in 'packwiz-installer-bootstrap.jar', 'packwiz-installer.jar') {
        $jar = Join-Path $bin $j
        if (-not (Test-Path -LiteralPath $jar)) { Save-Origen $j $jar }
    }
    $fd = $cfg.FreesmDir
    if ($Forzar -or -not (Test-Path -LiteralPath $fz)) {
        if (Test-Path -LiteralPath (Join-Path $fd 'freesmlauncher.exe')) {
            Set-Tarea 'Empaquetando el motor del juego (Freesm)' -1; Say 'Empaquetando Freesm...'
            $lista = @()
            foreach ($l in (Get-Content -LiteralPath (Join-Path $fd 'manifest.txt') -Encoding UTF8)) {
                $r = $l.Trim()
                if ($r -and (Test-Path -LiteralPath (Join-Path $fd $r) -PathType Leaf)) { $lista += $r }
            }
            if ($lista.Count -lt 10) { throw 'El manifest.txt de Freesm no tiene archivos validos.' }
            New-ZipDesdeLista $fz $fd $lista
        } else { Save-Origen 'freesm' $fz }
    }
    # cada version de Minecraft pide su Java (1.21.1 el 21, la 26.x el 25): bin\java.version dice cual hay en java.zip
    $mayor = Get-JavaMayor $cfg
    $jv = Join-Path $bin 'java.version'
    $hay = if (Test-Path -LiteralPath $jv) { ([System.IO.File]::ReadAllText($jv)).Trim() } elseif (Test-Path -LiteralPath $jz) { '21' } else { '' }
    if ($Forzar -or -not (Test-Path -LiteralPath $jz) -or $hay -ne [string]$mayor) {
        $jd = @(Get-ChildItem -LiteralPath (Join-Path $fd 'java') -Directory -ErrorAction SilentlyContinue |
            Where-Object { (Test-Path -LiteralPath (Join-Path $_.FullName 'bin/javaw.exe')) -and (Get-JavaMayorDe $_.FullName) -eq $mayor }) | Select-Object -First 1
        if ($jd) {
            Set-Tarea "Empaquetando Java $mayor" -1; Say "Empaquetando Java $mayor..."
            New-ZipDesdeLista $jz $jd.FullName (Get-RelFiles $jd.FullName)
        } else {
            $clave = if ($mayor -eq 21) { 'java' } else { "java$mayor" }
            $tmp = Join-Path $bin 'java-descarga.zip'
            Save-Origen $clave $tmp
            Set-Tarea "Preparando Java $mayor" -1
            Convert-ZipSinRaiz $tmp $jz
            Remove-Item -LiteralPath $tmp -Force
        }
        [System.IO.File]::WriteAllText($jv, [string]$mayor)
    }
}

function Get-HashCache($path, $cache) {
    $f = Get-Item -LiteralPath $path
    $c = $cache[$path]
    if ($c -and $c.s -eq $f.Length -and $c.t -eq $f.LastWriteTimeUtc.Ticks) { return $c.h }
    $h = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
    $cache[$path] = [pscustomobject]@{ p = $path; s = $f.Length; t = $f.LastWriteTimeUtc.Ticks; h = $h }
    $h
}

# Prepara todo lo que va dentro de <servidor>/launcher y devuelve la lista de archivos con su hash.
function Get-LauncherFiles($cfg, [string]$stage) {
    Initialize-Herramientas $cfg
    $cache = Read-Db $LauHash
    $files = New-Object System.Collections.Generic.List[object]
    $bin = Join-Path $Tool 'bin'
    foreach ($n in 'freesm.zip', 'java.zip', 'packwiz-installer-bootstrap.jar', 'packwiz-installer.jar') {
        $p = Join-Path $bin $n
        $files.Add([pscustomobject]@{ Rel = "bin/$n"; Path = $p; H = (Get-HashCache $p $cache) })
    }
    # la aplicacion de los jugadores
    $appDir = Join-Path $Launcher 'app'
    $appFiles = @()
    foreach ($rel in (Get-RelFiles $appDir)) {
        $p = Join-Path $appDir $rel
        if ($rel -match '\.(tmp|part)$') { continue }
        $h = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()
        $r = $rel.Replace('\', '/')
        $files.Add([pscustomobject]@{ Rel = "app/$r"; Path = $p; H = $h })
        $appFiles += [ordered]@{ p = $r; h = $h }
    }
    Write-Text $LauHash (ConvertTo-Json -InputObject @($cache.Values) -Compress)
    # manifiestos generados
    New-Item -ItemType Directory -Force -Path (Join-Path $stage 'app') | Out-Null
    $mf = Join-Path $stage 'app/manifest.json'
    Write-Text $mf (ConvertTo-Json -InputObject ([ordered]@{ files = $appFiles }) -Depth 5)
    $files.Add([pscustomobject]@{ Rel = 'app/manifest.json'; Path = $mf; H = (Get-FileHash -LiteralPath $mf -Algorithm SHA256).Hash.ToLowerInvariant() })

    $herr = [ordered]@{
        java   = [ordered]@{ version = ($files | Where-Object { $_.Rel -eq 'bin/java.zip' }).H.Substring(0, 12); url = 'bin/java.zip'
                              sha256 = ($files | Where-Object { $_.Rel -eq 'bin/java.zip' }).H; size = (Get-Item -LiteralPath (Join-Path $bin 'java.zip')).Length }
        freesm = [ordered]@{ version = ($files | Where-Object { $_.Rel -eq 'bin/freesm.zip' }).H.Substring(0, 12); url = 'bin/freesm.zip'
                              sha256 = ($files | Where-Object { $_.Rel -eq 'bin/freesm.zip' }).H; size = (Get-Item -LiteralPath (Join-Path $bin 'freesm.zip')).Length }
        packwiz = @(
            foreach ($n in 'packwiz-installer-bootstrap.jar', 'packwiz-installer.jar') {
                [ordered]@{ nombre = $n; url = "bin/$n"; sha256 = ($files | Where-Object { $_.Rel -eq "bin/$n" }).H }
            })
    }
    $hf = Join-Path $stage 'herramientas.json'
    Write-Text $hf (ConvertTo-Json -InputObject $herr -Depth 6)
    $files.Add([pscustomobject]@{ Rel = 'herramientas.json'; Path = $hf; H = (Get-FileHash -LiteralPath $hf -Algorithm SHA256).Hash.ToLowerInvariant() })
    ,$files
}

function Publish-Launcher($cfg) {
    Set-Tarea 'Preparando el launcher de los jugadores' 86
    $stage = Join-Path $env:TEMP 'pugcraft-launcher'
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    New-Item -ItemType Directory -Path $stage | Out-Null
    $files = Get-LauncherFiles $cfg $stage
    $pub = Read-Db $LauDb
    $cambiados = @($files | Where-Object { -not $pub.ContainsKey($_.Rel) -or $pub[$_.Rel].h -ne $_.H })
    $actuales = @{}; foreach ($f in $files) { $actuales[$f.Rel] = $true }
    $borrados = @($pub.Keys | Where-Object { -not $actuales.ContainsKey($_) } | Sort-Object)
    if ($cambiados.Count -eq 0 -and $borrados.Count -eq 0) {
        Say 'El launcher de los jugadores ya está al día.'
        Remove-Item -LiteralPath $stage -Recurse -Force; return
    }
    $mb = 0; foreach ($c in $cambiados) { $mb += (Get-Item -LiteralPath $c.Path).Length }
    Say ("Launcher: {0} archivos para subir ({1:N0} MB), {2} para borrar." -f $cambiados.Count, ($mb / 1MB), $borrados.Count) 'Cyan'
    # lo que no es manifiesto va primero; los manifiestos al final
    $ultimos = @('app/manifest.json', 'herramientas.json')
    $primeros = @($cambiados | Where-Object { $ultimos -notcontains $_.Rel })
    $finales  = @($cambiados | Where-Object { $ultimos -contains $_.Rel })

    if ($cfg.Mode -eq 'local') {
        $dest = [System.IO.Path]::Combine([System.IO.Path]::GetFullPath($cfg.LocalDir), 'launcher')
        $n = 0
        foreach ($f in ($primeros + $finales)) {
            $n++
            Set-Tarea "Copiando launcher ($n de $($cambiados.Count))" (86 + 12 * $n / $cambiados.Count)
            $dst = [System.IO.Path]::Combine($dest, $f.Rel)
            [System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($dst)) | Out-Null
            [System.IO.File]::Copy($f.Path, $dst, $true)
        }
        foreach ($rel in $borrados) {
            if ($rel -match '\.\.') { continue }
            $dst = [System.IO.Path]::Combine($dest, $rel)
            if (Test-Path -LiteralPath $dst -PathType Leaf) { Remove-Item -LiteralPath $dst -Force }
        }
    } else {
        $tree = Join-Path $stage 'tree/launcher'
        foreach ($f in $cambiados) {
            $dst = [System.IO.Path]::Combine($tree, $f.Rel)
            [System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($dst)) | Out-Null
            [System.IO.File]::Copy($f.Path, $dst, $true)
        }
        Set-Tarea 'Subiendo el launcher al servidor' 90
        $tar = Join-Path $stage 'pugcraft-launcher.tar'
        & tar -cf $tar -C (Join-Path $stage 'tree') launcher
        if ($LASTEXITCODE -ne 0) { throw 'tar falló al empaquetar el launcher.' }
        $upload = @($tar)
        if ($borrados.Count -gt 0) {
            Write-Text (Join-Path $stage 'pugcraft-launcher-borrar.txt') (($borrados -join "`n") + "`n")
            $upload += (Join-Path $stage 'pugcraft-launcher-borrar.txt')
        }
        $d = $cfg.RemoteDir.TrimEnd('/')
        $apply = @"
set -e
D='$d'
cd ~
tar -xf pugcraft-launcher.tar -C "`$D"; rm -f pugcraft-launcher.tar
chmod -R a+rX "`$D/launcher"
if [ -f pugcraft-launcher-borrar.txt ]; then
  ( cd "`$D" && while IFS= read -r f; do
      case "`$f" in ''|/*|*..*) continue;; esac
      rm -f -- "launcher/`$f"
    done < ~/pugcraft-launcher-borrar.txt
    find launcher -mindepth 1 -type d -empty -delete )
  rm -f pugcraft-launcher-borrar.txt
fi
rm -f pugcraft-launcher-aplicar.sh
echo LAUNCHER_OK
"@
        Write-Text (Join-Path $stage 'pugcraft-launcher-aplicar.sh') $apply
        $upload += (Join-Path $stage 'pugcraft-launcher-aplicar.sh')
        $target = "$($cfg.VpsUser)@$($cfg.VpsHost)"
        & scp -i $cfg.KeyFile -P $cfg.VpsPort -o StrictHostKeyChecking=accept-new @upload "${target}:~/"
        if ($LASTEXITCODE -ne 0) { throw 'La subida del launcher falló.' }
        $res = & ssh -i $cfg.KeyFile -p $cfg.VpsPort $target 'sh ~/pugcraft-launcher-aplicar.sh'
        if ($LASTEXITCODE -ne 0 -or ($res -notcontains 'LAUNCHER_OK')) { throw "El VPS no confirmó la subida del launcher: $res" }
    }
    Write-Text $LauDb (ConvertTo-Json -InputObject @($files | ForEach-Object { [pscustomobject]@{ p = $_.Rel; h = $_.H } }) -Compress)
    Remove-Item -LiteralPath $stage -Recurse -Force
    Say 'Launcher de los jugadores publicado.' 'Green'
}

# un solo .exe para tus amigos: launcher + direccion del servidor
function Invoke-Jugadores {
    $script:TareaNombre = 'jugadores'
    $cfg = Get-Config
    if (-not $cfg.PublicUrl) { throw 'Falta la dirección del servidor. Activa el modo local o completa los datos del VPS en Ajustes.' }
    Set-Tarea 'Creando el programa para los jugadores' -1
    $exe = Join-Path $Tool "$($cfg.PackName).exe"
    New-ProgramaJugador $Launcher $cfg.PublicUrl $exe
    Say "Creado: $exe" 'Green'
    Say 'Pásaselo a tus amigos. Si cambias de servidor, vuelve a crearlo.'
}

# ---------------------------------------------------------------- nombres de los mods
function Read-ModJar([string]$path) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $r = @{ id = ''; n = ''; v = '' }
    $z = $null
    try {
        $z = [System.IO.Compression.ZipFile]::OpenRead($path)
        $leer = { param($nombre)
            $e = $z.GetEntry($nombre); if (-not $e) { return '' }
            $sr = New-Object System.IO.StreamReader($e.Open(), [System.Text.Encoding]::UTF8)
            try { $sr.ReadToEnd() } finally { $sr.Dispose() }
        }
        $t = & $leer 'META-INF/neoforge.mods.toml'
        if (-not $t) { $t = & $leer 'META-INF/mods.toml' }
        $i = $t.IndexOf('[[mods]]')
        if ($i -ge 0) {
            $t = $t.Substring($i + 8); $fin = $t.IndexOf("`n[["); if ($fin -ge 0) { $t = $t.Substring(0, $fin) }
            if ($t -match '(?m)^\s*modId\s*=\s*["'']([^"'']+)') { $r.id = $Matches[1] }
            if ($t -match '(?m)^\s*displayName\s*=\s*"([^"]+)"') { $r.n = $Matches[1] }
            if ($t -match '(?m)^\s*version\s*=\s*["'']([^"'']+)') { $r.v = $Matches[1] }
            if ($r.v -match '\$\{') { $r.v = ''; if ((& $leer 'META-INF/MANIFEST.MF') -match '(?m)^Implementation-Version:\s*(\S+)') { $r.v = $Matches[1] } }
        }
    } catch { } finally { if ($z) { $z.Dispose() } }
    $r
}

# Compara los mods publicados con los de ahora usando su nombre real. Tambien avisa de los repetidos.
function Get-ModsDiff([string]$root, $cur, [string]$publicado = '') {
    $pub = Read-Db $PubDb
    $cache = @{}
    if (Test-Path -LiteralPath $ModsDb) { foreach ($m in (Get-Content -LiteralPath $ModsDb -Raw -Encoding UTF8 | ConvertFrom-Json)) { $cache[$m.h] = $m } }
    $esMod = { param($p) $p -match '^mods/[^/]+\.jar$' }
    $info = { param($e)
        $m = $cache[$e.h]; $archivo = [System.IO.Path]::GetFileNameWithoutExtension($e.p)
        [pscustomobject]@{ p = $e.p; h = $e.h; id = $(if ($m -and $m.id) { $m.id } else { $archivo }); n = $(if ($m -and $m.n) { $m.n } else { $archivo }); v = $(if ($m) { $m.v } else { '' }) }
    }
    $uso = @{}
    foreach ($e in $cur.Values) {
        if (-not (& $esMod $e.p)) { continue }
        if (-not $cache.ContainsKey($e.h)) {
            $r = Read-ModJar ([System.IO.Path]::Combine($root, $e.p))
            $cache[$e.h] = [pscustomobject]@{ h = $e.h; id = $r.id; n = $r.n; v = $r.v }
        }
        $uso[$e.h] = $true
    }
    foreach ($e in $pub.Values) {
        $uso[$e.h] = $true
        # los mods que ya no estan en tu carpeta se leen de la copia guardada o de lo publicado en este PC
        if (-not (& $esMod $e.p) -or $cache.ContainsKey($e.h)) { continue }
        $f = Get-ObjetoPath $e.h
        if (-not [System.IO.File]::Exists($f) -and $publicado) { $f = [System.IO.Path]::Combine($publicado, $e.p) }
        if ([System.IO.File]::Exists($f)) {
            $r = Read-ModJar $f
            $cache[$e.h] = [pscustomobject]@{ h = $e.h; id = $r.id; n = $r.n; v = $r.v }
        }
    }
    Write-Text $ModsDb (ConvertTo-Json -InputObject @($cache.Values | Where-Object { $uso.ContainsKey($_.h) }) -Compress)
    $a = @{}; $b = @{}; $rep = @()
    foreach ($e in $pub.Values) { if (& $esMod $e.p) { $m = & $info $e; $a[$m.id] = $m } }
    foreach ($g in ($cur.Values | Where-Object { & $esMod $_.p } | ForEach-Object { & $info $_ } | Group-Object id)) {
        $b[$g.Name] = $g.Group[0]
        if ($g.Count -gt 1) { $rep += [ordered]@{ n = $g.Group[0].n; archivos = @($g.Group | ForEach-Object { [System.IO.Path]::GetFileName($_.p) } | Sort-Object) } }
    }
    $o = [ordered]@{ nuevos = @(); actualizados = @(); quitados = @(); repetidos = $rep; total = $b.Count }
    if ($a.Count -gt 0) {
        $o.nuevos = @($b.Values | Where-Object { -not $a.ContainsKey($_.id) } | Sort-Object n | ForEach-Object { [ordered]@{ n = $_.n; v = $_.v } })
        $o.quitados = @($a.Values | Where-Object { -not $b.ContainsKey($_.id) } | Sort-Object n | ForEach-Object { [ordered]@{ n = $_.n; v = $_.v } })
        $o.actualizados = @($b.Values | Where-Object { $a.ContainsKey($_.id) -and $a[$_.id].h -ne $_.h } | Sort-Object n | ForEach-Object { [ordered]@{ n = $_.n; de = $a[$_.id].v; v = $_.v } })
    }
    $o
}

# ---------------------------------------------------------------- copias para volver atras
# copias\objetos guarda cada archivo una sola vez (por su hash); copias\<version>.json dice cuales usa.
function Get-ObjetoPath([string]$h) { [System.IO.Path]::Combine($Copias, 'objetos', $h.Substring(0, 2), $h) }

function Save-Copia($cfg, [string]$version, [string]$root, $cur, [string]$mc, [string]$neo) {
    $max = [int]$cfg.CopiasMax
    if ($max -le 0) { return }
    try {
        $faltan = @($cur.Values | Where-Object { -not [System.IO.File]::Exists((Get-ObjetoPath $_.h)) })
        $bytes = 0L; foreach ($e in $faltan) { $bytes += $e.s }
        $disco = New-Object System.IO.DriveInfo ([System.IO.Path]::GetPathRoot([System.IO.Path]::GetFullPath($Copias)))
        if ($disco.AvailableFreeSpace -lt ($bytes + 2GB)) { Say 'Aviso: no hay espacio en el disco para guardar la copia de esta versión.' 'Yellow'; return }
        $n = 0
        foreach ($e in $faltan) {
            $n++; if ($n % 100 -eq 0) { Set-Tarea ('Guardando una copia para poder volver atrás ({0} de {1})' -f $n, $faltan.Count) (80 + 5 * $n / $faltan.Count) }
            $o = Get-ObjetoPath $e.h
            if ([System.IO.File]::Exists($o)) { continue }
            [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($o))
            [System.IO.File]::Copy([System.IO.Path]::Combine($root, $e.p), "$o.tmp", $true); [System.IO.File]::Move("$o.tmp", $o)
        }
        [void][System.IO.Directory]::CreateDirectory($Copias)
        Write-Text (Join-Path $Copias "$version.json") (ConvertTo-Json -Compress -Depth 4 -InputObject ([ordered]@{ version = $version; fecha = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
            minecraft = $mc; neoforge = $neo; files = @($cur.Values | ForEach-Object { [ordered]@{ p = $_.p; h = $_.h; s = $_.s } }) }))
        # borra las versiones viejas y los archivos que ya no usa ninguna
        $todas = @(Get-ChildItem -LiteralPath $Copias -Filter *.json | Sort-Object LastWriteTimeUtc -Descending)
        $viejas = @($todas | Select-Object -Skip $max)
        if ($viejas.Count -gt 0) {
            $viejas | Remove-Item -Force
            $uso = @{}
            foreach ($f in ($todas | Select-Object -First $max)) { foreach ($e in (Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json).files) { $uso[$e.h] = $true } }
            Get-ChildItem -LiteralPath (Join-Path $Copias 'objetos') -Recurse -File | Where-Object { -not $uso.ContainsKey($_.Name) } | Remove-Item -Force
        }
    } catch { Say "Aviso: no se pudo guardar la copia de esta versión ($($_.Exception.Message))" 'Yellow' }
}

# Minecraft y NeoForge de la última versión publicada, sacados de su copia (solo se lee el principio del archivo).
function Get-VersionesPublicadas($cfg) {
    $f = Join-Path $Copias "$([string]$cfg.Version).json"
    if (-not (Test-Path -LiteralPath $f)) { return $null }
    $r = New-Object System.IO.StreamReader($f, [System.Text.Encoding]::UTF8)
    try { $buf = New-Object char[] 1024; $n = $r.Read($buf, 0, 1024); $ini = New-Object string($buf, 0, $n) } finally { $r.Dispose() }
    $o = @{ minecraft = ''; neoforge = '' }
    if ($ini -match '"minecraft"\s*:\s*"([^"]*)"') { $o.minecraft = $Matches[1] }
    if ($ini -match '"neoforge"\s*:\s*"([^"]*)"') { $o.neoforge = $Matches[1] }
    if (-not $o.neoforge) { return $null }
    [pscustomobject]$o
}

function Read-Copia([string]$version) {
    if ($version -notmatch '^\d+(\.\d+){1,3}$') { throw "Versión no válida: $version" }
    $f = Join-Path $Copias "$version.json"
    if (-not (Test-Path -LiteralPath $f)) { throw "No hay una copia guardada de la versión $version." }
    $j = Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json
    $cur = @{}
    foreach ($e in $j.files) {
        if (-not [System.IO.File]::Exists((Get-ObjetoPath $e.h))) { throw "La copia de la versión $version está incompleta (falta $($e.p))." }
        $cur[$e.p] = $e
    }
    [pscustomobject]@{ Datos = $j; Cur = $cur }
}

# ---------------------------------------------------------------- comunidad y avisos
function Publish-Comunidad($cfg) {
    $c = $cfg.Comunidad
    # mods publicados, para la pestana Mods de los jugadores
    $mods = @(); $cache = @{}
    if (Test-Path -LiteralPath $ModsDb) { foreach ($m in (Get-Content -LiteralPath $ModsDb -Raw -Encoding UTF8 | ConvertFrom-Json)) { $cache[$m.h] = $m } }
    foreach ($e in (Read-Db $PubDb).Values) {
        if ($e.p -notmatch '^mods/[^/]+\.jar$') { continue }
        $m = $cache[$e.h]
        $mods += [pscustomobject]@{ n = $(if ($m -and $m.n) { [string]$m.n } else { [System.IO.Path]::GetFileNameWithoutExtension($e.p) }); v = $(if ($m) { [string]$m.v } else { '' }) }
    }
    $o = [ordered]@{ servidor = [string]$c.servidor; aviso = [string]$c.aviso; mantenimiento = [bool]$c.mantenimiento; normas = [string]$c.normas
                     discord = [string]$c.discord; web = [string]$c.web; ramMB = [int]$cfg.RamMB
                     mods = @($mods | Sort-Object n) }
    $f = Join-Path $env:TEMP 'pugcraft-comunidad.json'
    Write-Text $f (ConvertTo-Json -InputObject $o -Depth 4 -Compress)
    try {
        if ($cfg.Mode -eq 'local') {
            [void][System.IO.Directory]::CreateDirectory($cfg.LocalDir)
            [System.IO.File]::Copy($f, (Join-Path $cfg.LocalDir 'comunidad.json'), $true)
        } else {
            $target = "$($cfg.VpsUser)@$($cfg.VpsHost)"; $d = $cfg.RemoteDir.TrimEnd('/')
            & scp -i $cfg.KeyFile -P $cfg.VpsPort -o StrictHostKeyChecking=accept-new $f "${target}:~/"
            if ($LASTEXITCODE -ne 0) { throw 'No se pudo subir la información de la comunidad.' }
            $res = & ssh -i $cfg.KeyFile -p $cfg.VpsPort $target "chmod a+r pugcraft-comunidad.json && mv -f pugcraft-comunidad.json '$d/comunidad.json' && echo COMUNIDAD_OK"
            if ($res -notcontains 'COMUNIDAD_OK') { throw "El VPS no confirmó el cambio: $res" }
        }
    } finally { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
}

function Invoke-Comunidad {
    $script:TareaNombre = 'comunidad'
    $cfg = Get-Config
    if ($cfg.Mode -eq 'local') { if (-not $cfg.LocalDir) { throw 'Primero elige dónde se publica, en Ajustes.' } } else { Assert-Vps $cfg }
    Set-Tarea 'Publicando para la comunidad' -1
    Publish-Comunidad $cfg
    Say 'Comunidad actualizada. Tus jugadores lo verán en menos de un minuto si tienen el launcher abierto.' 'Green'
}

function Send-Discord($cfg, [string]$version, [string]$texto) {
    if (-not $cfg.DiscordWebhook) { return }
    if ($cfg.Mode -eq 'local') { Say 'No se avisó en Discord porque estás en modo de prueba.'; return }
    $c = "**$($cfg.PackName) $version**`n$texto"; if ($c.Length -gt 1800) { $c = $c.Substring(0, 1800) + '…' }
    $json = ConvertTo-Json -InputObject ([ordered]@{ content = $c; allowed_mentions = @{ parse = @() } }) -Depth 4
    try {
        [void](Invoke-RestMethod -Uri $cfg.DiscordWebhook -Method Post -ContentType 'application/json; charset=utf-8' -Body ([System.Text.Encoding]::UTF8.GetBytes($json)) -TimeoutSec 15)
        Say 'Aviso enviado a Discord.'
    } catch { Say 'Aviso: no se pudo avisar en Discord. Revisa el webhook en Comunidad.' 'Yellow' }
}

# ---------------------------------------------------------------- servidor local de pruebas
# Sirve admin\web solo en este PC (127.0.0.1).
function Invoke-Servir {
    $root = Join-Path $Tool 'web'
    New-Item -ItemType Directory -Force -Path $root | Out-Null
    $root = [System.IO.Path]::GetFullPath($root) + '\'
    $l = New-Object System.Net.HttpListener
    $l.Prefixes.Add("http://127.0.0.1:$Puerto/")
    # una descarga atascada (un jugador con mala conexion) no debe dejar esperando a los demas: Windows corta
    # a quien no recibe nada en 2 minutos y cada descarga va en su propio hilo
    $l.TimeoutManager.IdleConnection = [TimeSpan]::FromSeconds(120)
    $l.TimeoutManager.HeaderWait = [TimeSpan]::FromSeconds(30)
    try { $l.Start() } catch { throw "No pude abrir el puerto $Puerto. Puede que ya esté encendido." }
    Say "Servidor de prueba encendido en el puerto $Puerto. Ctrl+C para cerrar." 'Green'
    $atender = {
        param($l, $root)
        while ($l.IsListening) {
            try { $ctx = $l.GetContext() } catch { break }
            $res = $ctx.Response
            try {
                $path = [System.IO.Path]::GetFullPath($root + $ctx.Request.Url.LocalPath.TrimStart('/').Replace('/', '\'))
                if (-not $path.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase) -or -not [System.IO.File]::Exists($path)) { $res.StatusCode = 404 }
                else {
                    $fs = New-Object System.IO.FileStream($path, 'Open', 'Read', 'ReadWrite, Delete')
                    try { $res.ContentType = 'application/octet-stream'; $res.ContentLength64 = $fs.Length; $fs.CopyTo($res.OutputStream) } finally { $fs.Dispose() }
                }
            } catch { try { $res.StatusCode = 500 } catch { } }
            finally { try { $res.Close() } catch { try { $res.Abort() } catch { } } }
        }
    }
    $hilos = 16
    $pool = [runspacefactory]::CreateRunspacePool(1, $hilos)
    $pool.Open()
    $tareas = @(for ($k = 0; $k -lt $hilos; $k++) {
        $ps = [powershell]::Create(); $ps.RunspacePool = $pool
        [void]$ps.AddScript($atender).AddArgument($l).AddArgument($root)
        [pscustomobject]@{ ps = $ps; h = $ps.BeginInvoke() }
    })
    try {
        while ($l.IsListening) {
            Start-Sleep -Seconds 5
            # si un hilo terminara por un error, se abre otro
            foreach ($t in $tareas) {
                if ($t.h.IsCompleted -and $l.IsListening) {
                    try { $t.ps.EndInvoke($t.h) } catch { }
                    $t.ps.Commands.Clear()
                    [void]$t.ps.AddScript($atender).AddArgument($l).AddArgument($root)
                    $t.h = $t.ps.BeginInvoke()
                }
            }
        }
    } finally {
        try { $l.Stop() } catch { }
        foreach ($t in $tareas) { try { $t.ps.Dispose() } catch { } }
        $pool.Dispose()
    }
}

# ---------------------------------------------------------------- comandos del modpack
function Publish-Local($cfg, $scan, $diff, $stage) {
    $dest = [System.IO.Path]::GetFullPath($cfg.LocalDir)
    [System.IO.Directory]::CreateDirectory($dest) | Out-Null
    Say 'Copiando a la carpeta local...'
    $n = 0; $tot = [math]::Max(1, $diff.Changed.Count)
    foreach ($rel in $diff.Changed) {
        $n++
        if ($n % 50 -eq 0) { Set-Tarea ('Copiando archivos ({0} de {1})' -f $n, $diff.Changed.Count) (25 + 55 * $n / $tot) }
        $src = [System.IO.Path]::Combine($scan.Root, $rel)
        $dst = [System.IO.Path]::Combine($dest, $rel)
        [System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($dst)) | Out-Null
        [System.IO.File]::Copy($src, $dst, $true)
    }
    foreach ($rel in $diff.Removed) {
        if ($rel -match '\.\.' -or $rel -eq 'index.toml' -or $rel -eq 'pack.toml') { continue }
        $dst = [System.IO.Path]::Combine($dest, $rel)
        if (Test-Path -LiteralPath $dst -PathType Leaf) { Remove-Item -LiteralPath $dst -Force }
    }
    Get-ChildItem -LiteralPath $dest -Directory -Recurse -Force | Sort-Object { $_.FullName.Length } -Descending |
        Where-Object { $_.Name -ne 'launcher' -and @(Get-ChildItem -LiteralPath $_.FullName -Force).Count -eq 0 } | Remove-Item -Force
    # el indice y el pack van al final: hasta entonces los jugadores siguen viendo la version anterior
    [System.IO.File]::Copy((Join-Path $stage 'pugcraft-index.toml'), (Join-Path $dest 'index.toml'), $true)
    [System.IO.File]::Copy((Join-Path $stage 'pugcraft-pack.toml'), (Join-Path $dest 'pack.toml'), $true)
    [System.IO.File]::Copy((Join-Path $stage 'pugcraft-changelog.txt'), (Join-Path $dest 'changelog.txt'), $true)
}

function Get-CambiosResumen($cfg, $scan, $cur, $diff) {
    $bytes = 0; foreach ($r in $diff.Changed) { $bytes += $cur[$r].s }
    $lista = @($diff.Changed | ForEach-Object { [ordered]@{ p = $_; s = $cur[$_].s; nuevo = ($diff.Nuevos -contains $_) } } | Select-Object -First 400)
    # cambio de Minecraft o NeoForge en Ajustes: también hay que publicar
    $juego = ''
    $antes = Get-VersionesPublicadas $cfg
    if ($antes) {
        $p = @()
        if ($antes.minecraft -ne [string]$cfg.Minecraft) { $p += "Minecraft $($antes.minecraft) → $($cfg.Minecraft)" }
        if ($antes.neoforge -ne [string]$cfg.NeoForge) { $p += "NeoForge $($antes.neoforge) → $($cfg.NeoForge)" }
        $juego = $p -join ' · '
    }
    [ordered]@{
        juego = $juego
        fecha = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); version = $cfg.Version; siguiente = (Step-Version $cfg.Version)
        total = $diff.Changed.Count; bytes = $bytes; cambiados = $lista
        totalBorrados = $diff.Removed.Count; borrados = @($diff.Removed | Select-Object -First 400)
        archivosModpack = $scan.Files.Count; mods = (Get-ModsDiff $scan.Root $cur $(if ($cfg.Mode -eq 'local') { $cfg.LocalDir }))
    }
}

function Invoke-Cambios {
    $script:TareaNombre = 'cambios'
    Set-Tarea 'Revisando archivos' 0
    $cfg = Get-Config
    $scan = Get-PackFiles $cfg
    $cur = Get-Hashes $scan
    $diff = Get-Diff $cur
    Show-Diff $diff $cur
    if ($Tarea) {
        Set-Tarea 'Leyendo los mods' 90
        $r = Get-CambiosResumen $cfg $scan $cur $diff
        Write-JsonAtomic (Join-Path $Estado 'cambios.json') $r
    }
}

function Invoke-Publicar {
    $script:TareaNombre = 'publicar'
    if ($Auto) { Read-Peticion }
    $cfg = Get-Config
    if ($cfg.Mode -eq 'local') {
        if (-not $cfg.LocalDir -or -not $cfg.PublicUrl) { throw 'El modo local no está configurado. Actívalo en Ajustes.' }
    } else { Assert-Vps $cfg }
    Set-Tarea 'Revisando archivos' 0
    $mc = [string]$cfg.Minecraft; $neo = [string]$cfg.NeoForge; $copia = $null
    if ($Restaurar) {
        # se publica desde la copia guardada; la carpeta del modpack no se toca
        $copia = Read-Copia $Restaurar
        $cur = $copia.Cur; $mc = [string]$copia.Datos.minecraft; $neo = [string]$copia.Datos.neoforge
        $arbol = Join-Path $env:TEMP 'pugcraft-restaurar'
        if (Test-Path -LiteralPath $arbol) { Remove-Item -LiteralPath $arbol -Recurse -Force }
        $diff = Get-Diff $cur
        foreach ($rel in $diff.Changed) {
            $dst = [System.IO.Path]::Combine($arbol, $rel)
            [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($dst))
            [System.IO.File]::Copy((Get-ObjetoPath $cur[$rel].h), $dst, $true)
        }
        $scan = [pscustomobject]@{ Root = $arbol }
        if (-not $Mensaje) { $script:Mensaje = "Volvemos a la versión $Restaurar." }
    } else {
        $scan = Get-PackFiles $cfg
        $cur = Get-Hashes $scan
        $diff = Get-Diff $cur
    }
    Show-Diff $diff $cur
    # Cambiar Minecraft o NeoForge en Ajustes también es un cambio, aunque los archivos sean los mismos.
    $antes = Get-VersionesPublicadas $cfg
    $cambiaJuego = $antes -and ($antes.minecraft -ne $mc -or $antes.neoforge -ne $neo)
    if ($cambiaJuego) { Say "Cambia el juego: Minecraft $($antes.minecraft) / NeoForge $($antes.neoforge) -> Minecraft $mc / NeoForge $neo" 'Yellow' }
    if ($diff.Changed.Count -eq 0 -and $diff.Removed.Count -eq 0 -and -not $Version -and -not $cambiaJuego -and $antes) {
        Say $(if ($Restaurar) { "Tus jugadores ya tienen los archivos de la versión $Restaurar." } else { 'No hay cambios en el modpack.' }) 'Green'
        Publish-Comunidad $cfg
        Publish-Launcher $cfg
        return
    }
    $newVersion = if ($Version) { $Version } else { Step-Version $cfg.Version }
    if ($newVersion -notmatch '^\d+(\.\d+){1,3}$') { throw "Versión no válida: $newVersion (usa números separados por puntos, por ejemplo 1.2.0)." }
    $msg = $Mensaje
    if (-not $msg) {
        if ($Auto) { throw 'Escribe qué cambió en esta versión.' }
        $msg = Read-Host "Qué cambió en la versión $newVersion"
    }
    if (-not $Auto) {
        $ok = Read-Host "Publicar la versión $newVersion a todos los jugadores? (s/n)"
        if ($ok -notmatch '^[sSyY]') { Say 'Cancelado.'; return }
    }

    Set-Tarea 'Preparando la lista de archivos' 16
    $preserve = @{}; foreach ($p in $cfg.Preserve) { $preserve[$p] = $true }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("hash-format = `"sha256`"`n")
    foreach ($rel in ($cur.Keys | Sort-Object)) {
        [void]$sb.Append("`n[[files]]`nfile = $(ConvertTo-TomlString $rel)`nhash = `"$($cur[$rel].h)`"`n")
        if ($preserve.ContainsKey($rel)) { [void]$sb.Append("preserve = true`n") }
    }
    $stage = Join-Path $env:TEMP 'pugcraft-publicar'
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    New-Item -ItemType Directory -Path $stage | Out-Null
    $indexPath = Join-Path $stage 'pugcraft-index.toml'
    Write-Text $indexPath $sb.ToString()
    $indexHash = (Get-FileHash -LiteralPath $indexPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $pack = "name = $(ConvertTo-TomlString $cfg.PackName)`nversion = $(ConvertTo-TomlString $newVersion)`npack-format = `"packwiz:1.1.0`"`n`n[index]`nfile = `"index.toml`"`nhash-format = `"sha256`"`nhash = `"$indexHash`"`n`n[versions]`nminecraft = $(ConvertTo-TomlString $mc)`nneoforge = $(ConvertTo-TomlString $neo)`n"
    Write-Text (Join-Path $stage 'pugcraft-pack.toml') $pack

    # changelog (el mensaje puede tener varias lineas)
    $msgLimpio = (($msg -replace "`r", '') -split "`n" | ForEach-Object { $_.TrimEnd() } | Where-Object { $_ -ne '' }) -join "`n"
    $entry = "== $newVersion  ($(Get-Date -Format 'yyyy-MM-dd HH:mm'))`n$msgLimpio`n+$($diff.Changed.Count) archivos cambiados, -$($diff.Removed.Count) borrados`n`n"
    $prev = if (Test-Path -LiteralPath $LogPath) { [System.IO.File]::ReadAllText($LogPath) } else { '' }
    Write-Text (Join-Path $stage 'pugcraft-changelog.txt') ($entry + $prev)

    Set-Tarea 'Subiendo los cambios' 25
    if ($cfg.Mode -eq 'local') {
        Publish-Meta $cfg
        Publish-Local $cfg $scan $diff $stage
    } else {
        $upload = @()
        if ($diff.Changed.Count -gt 0) {
            $list = Join-Path $stage 'lista.txt'
            Write-Text $list (($diff.Changed -join "`n") + "`n")
            Say 'Empaquetando archivos...'; Set-Tarea 'Empaquetando archivos' 30
            & tar -cf (Join-Path $stage 'pugcraft-upload.tar') -C $scan.Root -T $list
            if ($LASTEXITCODE -ne 0) { throw 'tar falló al empaquetar los archivos.' }
            $upload += (Join-Path $stage 'pugcraft-upload.tar')
        }
        if ($diff.Removed.Count -gt 0) {
            Write-Text (Join-Path $stage 'pugcraft-borrar.txt') (($diff.Removed -join "`n") + "`n")
            $upload += (Join-Path $stage 'pugcraft-borrar.txt')
        }
        $d = $cfg.RemoteDir.TrimEnd('/')
        $apply = @"
set -e
D='$d'
cd ~
if [ -f pugcraft-upload.tar ]; then tar -xf pugcraft-upload.tar -C "`$D"; rm -f pugcraft-upload.tar; fi
chmod -R a+rX "`$D"
mv -f pugcraft-index.toml "`$D/index.toml"
mv -f pugcraft-pack.toml "`$D/pack.toml"
mv -f pugcraft-changelog.txt "`$D/changelog.txt"
chmod a+r "`$D/index.toml" "`$D/pack.toml" "`$D/changelog.txt"
if [ -f pugcraft-borrar.txt ]; then
  ( cd "`$D" && while IFS= read -r f; do
      case "`$f" in ''|/*|*..*|index.toml|pack.toml|comunidad.json|launcher/*) continue;; esac
      rm -f -- "`$f"
    done < ~/pugcraft-borrar.txt
    find . -mindepth 1 -type d -empty -delete )
  rm -f pugcraft-borrar.txt
fi
rm -f pugcraft-aplicar.sh
echo PUBLICADO_OK
"@
        Write-Text (Join-Path $stage 'pugcraft-aplicar.sh') $apply
        $upload += (Join-Path $stage 'pugcraft-index.toml'), (Join-Path $stage 'pugcraft-pack.toml'),
                   (Join-Path $stage 'pugcraft-changelog.txt'), (Join-Path $stage 'pugcraft-aplicar.sh')
        $target = "$($cfg.VpsUser)@$($cfg.VpsHost)"
        Say 'Subiendo al VPS...'; Set-Tarea 'Subiendo al servidor' 40
        & scp -i $cfg.KeyFile -P $cfg.VpsPort -o StrictHostKeyChecking=accept-new @upload "${target}:~/"
        if ($LASTEXITCODE -ne 0) { throw 'La subida falló. No se cambió nada para los jugadores.' }
        $res = & ssh -i $cfg.KeyFile -p $cfg.VpsPort $target 'sh ~/pugcraft-aplicar.sh'
        if ($LASTEXITCODE -ne 0 -or ($res -notcontains 'PUBLICADO_OK')) { throw "El VPS no confirmó la publicación: $res" }
    }

    Write-Text $PubDb (ConvertTo-Json -InputObject @($cur.Values | ForEach-Object { [pscustomobject]@{ p = $_.p; h = $_.h } }) -Compress)
    Write-Text $LogPath ($entry + $prev)
    $cfg.Version = $newVersion; Save-Config $cfg
    Remove-Item -LiteralPath $stage -Recurse -Force
    Say "Versión $newVersion publicada. Tus amigos la recibirán al darle a Jugar." 'Green'

    Publish-Comunidad $cfg
    if ($copia) {
        Remove-Item -LiteralPath $arbol -Recurse -Force -ErrorAction SilentlyContinue
        Say 'Tu carpeta del modpack sigue igual. Corrígela antes de volver a publicar.' 'Yellow'
        Write-Text (Join-Path $Copias "$newVersion.json") (ConvertTo-Json -InputObject ([ordered]@{ version = $newVersion; fecha = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); minecraft = $mc; neoforge = $neo; files = $copia.Datos.files }) -Compress -Depth 4)
    } else { Save-Copia $cfg $newVersion $scan.Root $cur $mc $neo }
    Publish-Launcher $cfg
    Send-Discord $cfg $newVersion $msgLimpio

    if ($cfg.Mode -ne 'local') {
        try {
            $remote = (Invoke-WebRequest -UseBasicParsing -Uri "$($cfg.PublicUrl)/pack.toml" -TimeoutSec 15).Content
            if ($remote -match [regex]::Escape("version = `"$newVersion`"")) { Say 'Comprobado: la URL pública ya sirve la nueva versión.' 'Green' }
            else { Say 'Aviso: la URL pública no muestra aún la nueva versión. Revisa PublicUrl.' 'Yellow' }
        } catch { Say "Aviso: no pude leer $($cfg.PublicUrl)/pack.toml ($($_.Exception.Message))" 'Yellow' }
    }
}

function Invoke-Resubir {
    if (-not $Auto) {
        $ok = Read-Host 'Esto vuelve a subir TODO en la próxima publicación. Seguir? (s/n)'
        if ($ok -notmatch '^[sSyY]') { return }
    }
    Reset-Publicado
    Say 'Listo. En la próxima publicación se sube todo otra vez.'
}

# Copia de los datos de versiones que Freesm baja de meta.freesmlauncher.org (solo Minecraft, NeoForge y LWJGL
# de este modpack). Los jugadores los leen de aqui: si ese servidor esta caido o no llega desde su red,
# el juego se abre igual. Solo en modo local; si falla, los jugadores siguen usando el servidor de Freesm.
function Publish-Meta($cfg) {
    if ($cfg.Mode -ne 'local' -or -not $cfg.LocalDir) { return }
    $base = 'https://meta.freesmlauncher.org/v1/'
    $dest = Join-Path ([System.IO.Path]::GetFullPath($cfg.LocalDir)) 'meta'
    $tmp = "$dest.nuevo"
    try {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
        $wc = New-Object System.Net.WebClient; $wc.Headers['User-Agent'] = 'Pugcraft-Launcher'
        $bajar = {
            param($rel)
            $b = $wc.DownloadData($base + $rel)
            $f = Join-Path $tmp $rel.Replace('/', '\')
            [System.IO.Directory]::CreateDirectory((Split-Path -Parent $f)) | Out-Null
            [System.IO.File]::WriteAllBytes($f, $b)
            [System.Text.Encoding]::UTF8.GetString($b)
        }
        $null = & $bajar 'index.json'
        foreach ($u in 'net.minecraft', 'net.neoforged', 'org.lwjgl3') { $null = & $bajar "$u/index.json" }
        $mc = (& $bajar "net.minecraft/$($cfg.Minecraft).json") | ConvertFrom-Json
        $null = & $bajar "net.neoforged/$($cfg.NeoForge).json"
        foreach ($r in @($mc.requires)) { if ($r.uid -eq 'org.lwjgl3' -and $r.suggests) { $null = & $bajar "org.lwjgl3/$($r.suggests).json" } }
        if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force }
        Move-Item -LiteralPath $tmp -Destination $dest
        Say 'Datos de versiones del juego copiados para los jugadores.'
    } catch {
        Say "No se pudieron copiar los datos de versiones del juego ($($_.Exception.Message)). Los jugadores usarán los de Freesm." 'Yellow'
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-Launcher {
    $script:TareaNombre = 'launcher'
    $cfg = Get-Config
    if ($cfg.Mode -eq 'local') { if (-not $cfg.LocalDir) { throw 'El modo local no está configurado.' } } else { Assert-Vps $cfg }
    Publish-Meta $cfg
    Publish-Launcher $cfg
}

function Show-Menu {
    while ($true) {
        $cfg = Get-Config
        Write-Host ''
        Write-Host "=== $($cfg.PackName) admin  (versión publicada: $($cfg.Version), modo: $($cfg.Mode)) ===" -ForegroundColor Cyan
        Write-Host '1) Ver cambios sin publicar'
        Write-Host '2) Publicar actualización'
        Write-Host '3) Crear el programa para los jugadores'
        Write-Host '4) Modo local de prueba'
        Write-Host '5) Configurar VPS y clave'
        Write-Host '6) Volver a una versión anterior'
        Write-Host '7) Salir'
        $op = Read-Host 'Opción'
        if ($op -eq '7') { return }
        try {
            switch ($op) {
                '1' { Invoke-Cambios } '2' { Invoke-Publicar } '3' { Invoke-Jugadores }
                '4' { Invoke-Local } '5' { Invoke-Configurar }
                '6' { $script:Restaurar = Read-Host 'Versión a la que quieres volver'; try { Invoke-Publicar } finally { $script:Restaurar = ''; $script:Mensaje = '' } } default { }
            }
        } catch { Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red }
    }
}

try {
    if ($Comando -eq 'servir') { Invoke-Servir; exit 0 }
    if ($Tarea) { if (Test-Path -LiteralPath $TareaLog) { Remove-Item -LiteralPath $TareaLog -Force } }
    switch ($Comando.ToLowerInvariant()) {
        ''           { Show-Menu }
        'configurar' { Invoke-Configurar }
        'cambios'    { Invoke-Cambios }
        'publicar'   { Invoke-Publicar }
        'jugadores'  { Invoke-Jugadores }
        'instancia'  { Invoke-Jugadores }
        'launcher'   { Invoke-Launcher }
        'comunidad'  { Invoke-Comunidad }
        'restaurar'  { if (-not $Restaurar -and -not $Auto) { $script:Restaurar = Read-Host 'Versión a la que quieres volver' }; Invoke-Publicar }
        'local'      { Invoke-Local }
        'resubir'    { Invoke-Resubir }
        default      { Write-Host "Comando desconocido: $Comando" }
    }
    Stop-Tarea '' 'Listo'
} catch {
    Say "ERROR: $($_.Exception.Message)" 'Red'
    Stop-Tarea $_.Exception.Message 'Algo salió mal'
    exit 1
}
