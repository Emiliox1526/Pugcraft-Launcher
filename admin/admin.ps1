# Spiced Cider - motor de administrador.
# Lo normal es usar la ventana (ADMIN.bat). Desde consola tambien funciona:
#   admin.ps1                 menu sencillo
#   admin.ps1 cambios         muestra que se subiria, sin subir nada
#   admin.ps1 publicar        publica los cambios (pregunta que cambio)
#   admin.ps1 publicar -Mensaje "Nuevas armas" [-Version 1.2.0]
#   admin.ps1 jugadores       crea el .zip para tus amigos
#   admin.ps1 launcher        publica solo el launcher y sus herramientas
#   admin.ps1 local           modo de prueba: publica en una carpeta de este PC
#   admin.ps1 configurar      datos del VPS y clave SSH
#   admin.ps1 resubir         olvida lo publicado y vuelve a subir todo
# Compatible con Windows PowerShell 5.1.
param(
    [Parameter(Position = 0)][string]$Comando = '',
    [string]$Mensaje = '',
    [string]$Version = '',
    [switch]$Auto,     # sin preguntas (lo usa la ventana)
    [switch]$Tarea,    # deja el avance en estado\tarea.json (lo usa la ventana)
    [switch]$Forzar
)
$ErrorActionPreference = 'Stop'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }
$Tool    = $PSScriptRoot
$CfgPath = Join-Path $Tool 'admin-config.json'
$Estado  = Join-Path $Tool 'estado'
$HashDb  = Join-Path $Estado 'hashes.json'
$PubDb   = Join-Path $Estado 'publicado.json'
$LogPath = Join-Path $Estado 'changelog.txt'
$LauDb   = Join-Path $Estado 'launcher-publicado.json'
$LauHash = Join-Path $Estado 'launcher-hashes.json'
$TareaPath = Join-Path $Estado 'tarea.json'
$TareaLog  = Join-Path $Estado 'tarea.log'
$Utf8    = New-Object System.Text.UTF8Encoding $false
New-Item -ItemType Directory -Force -Path $Estado | Out-Null
. (Join-Path $Tool 'jugadores/app/servidor.ps1')    # Write-JsonAtomic, Read-JsonSafe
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
    }
}

# ---------------------------------------------------------------- configuracion
function New-DefaultConfig {
    [ordered]@{
        PackDir   = (Join-Path $env:APPDATA 'ModrinthApp\profiles\Spiced Cider (1)')
        PackName  = 'Spiced Cider'
        Mode      = 'local'
        LocalDir  = ''
        Version   = '1.0.0'
        Minecraft = '1.21.1'
        NeoForge  = '21.1.267'
        VpsHost   = ''
        VpsUser   = 'cider'
        VpsPort   = 22
        RemoteDir = ''
        PublicUrl = ''
        KeyFile   = (Join-Path $HOME '.ssh\cider_admin')
        FreesmDir = (Join-Path $Tool 'FreesmLauncher')
        RamMB     = 6144
        Include   = @('mods', 'config', 'defaultconfigs', 'resourcepacks', 'shaderpacks', 'options.txt')
        Exclude   = @('*.disabled', 'config/spark/*', '*.log', '*.bak')
        Preserve  = @('options.txt')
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

# Modo local: publica en una carpeta de este PC y la sirve serve.ps1 en 127.0.0.1:8080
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
        cmd /c "ssh-keygen -t ed25519 -f `"$($cfg.KeyFile)`" -N `"`" -C cider-admin" | Out-Null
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
    if (-not (Test-Path -LiteralPath $cfg.PackDir)) { throw "No existe la carpeta del modpack: $($cfg.PackDir)" }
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
    if ($Forzar -or -not (Test-Path -LiteralPath $jz)) {
        $jd = @(Get-ChildItem -LiteralPath (Join-Path $fd 'java') -Directory -ErrorAction SilentlyContinue |
            Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'bin/javaw.exe') }) | Select-Object -First 1
        if ($jd) {
            Set-Tarea 'Empaquetando Java' -1; Say 'Empaquetando Java...'
            New-ZipDesdeLista $jz $jd.FullName (Get-RelFiles $jd.FullName)
        } else {
            $tmp = Join-Path $bin 'java-descarga.zip'
            Save-Origen 'java' $tmp
            Set-Tarea 'Preparando Java' -1
            Convert-ZipSinRaiz $tmp $jz
            Remove-Item -LiteralPath $tmp -Force
        }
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
    $appDir = Join-Path $Tool 'jugadores/app'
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
    $stage = Join-Path $env:TEMP 'cider-launcher'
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
        $tar = Join-Path $stage 'cider-launcher.tar'
        & tar -cf $tar -C (Join-Path $stage 'tree') launcher
        if ($LASTEXITCODE -ne 0) { throw 'tar falló al empaquetar el launcher.' }
        $upload = @($tar)
        if ($borrados.Count -gt 0) {
            Write-Text (Join-Path $stage 'cider-launcher-borrar.txt') (($borrados -join "`n") + "`n")
            $upload += (Join-Path $stage 'cider-launcher-borrar.txt')
        }
        $d = $cfg.RemoteDir.TrimEnd('/')
        $apply = @"
set -e
D='$d'
cd ~
tar -xf cider-launcher.tar -C "`$D"; rm -f cider-launcher.tar
chmod -R a+rX "`$D/launcher"
if [ -f cider-launcher-borrar.txt ]; then
  ( cd "`$D" && while IFS= read -r f; do
      case "`$f" in ''|/*|*..*) continue;; esac
      rm -f -- "launcher/`$f"
    done < ~/cider-launcher-borrar.txt
    find launcher -mindepth 1 -type d -empty -delete )
  rm -f cider-launcher-borrar.txt
fi
rm -f cider-launcher-aplicar.sh
echo LAUNCHER_OK
"@
        Write-Text (Join-Path $stage 'cider-launcher-aplicar.sh') $apply
        $upload += (Join-Path $stage 'cider-launcher-aplicar.sh')
        $target = "$($cfg.VpsUser)@$($cfg.VpsHost)"
        & scp -i $cfg.KeyFile -P $cfg.VpsPort -o StrictHostKeyChecking=accept-new @upload "${target}:~/"
        if ($LASTEXITCODE -ne 0) { throw 'La subida del launcher falló.' }
        $res = & ssh -i $cfg.KeyFile -p $cfg.VpsPort $target 'sh ~/cider-launcher-aplicar.sh'
        if ($LASTEXITCODE -ne 0 -or ($res -notcontains 'LAUNCHER_OK')) { throw "El VPS no confirmó la subida del launcher: $res" }
    }
    Write-Text $LauDb (ConvertTo-Json -InputObject @($files | ForEach-Object { [pscustomobject]@{ p = $_.Rel; h = $_.H } }) -Compress)
    Remove-Item -LiteralPath $stage -Recurse -Force
    Say 'Launcher de los jugadores publicado.' 'Green'
}

# .zip pequeno para tus amigos: bat + arranque + direccion del servidor + app
function Invoke-Jugadores {
    $script:TareaNombre = 'jugadores'
    $cfg = Get-Config
    if (-not $cfg.PublicUrl) { throw 'Falta la dirección del servidor. Activa el modo local o completa los datos del VPS en Ajustes.' }
    $src = Join-Path $Tool 'jugadores'
    foreach ($f in 'Spiced Cider.bat', 'arranque.ps1', 'app/launcher.ps1') {
        if (-not (Test-Path -LiteralPath (Join-Path $src $f))) { throw "Falta jugadores\$f" }
    }
    Set-Tarea 'Creando el paquete para los jugadores' -1
    $stage = Join-Path $env:TEMP 'cider-jugadores'
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    New-Item -ItemType Directory -Path $stage | Out-Null
    foreach ($f in 'Spiced Cider.bat', 'arranque.ps1') { Copy-Item -LiteralPath (Join-Path $src $f) -Destination $stage }
    Copy-Item -LiteralPath (Join-Path $src 'app') -Destination (Join-Path $stage 'app') -Recurse
    Write-Text (Join-Path $stage 'servidor.json') (ConvertTo-Json -InputObject ([ordered]@{ url = $cfg.PublicUrl.TrimEnd('/') }))
    $leeme = @"
SPICED CIDER

1. Extrae esta carpeta completa en cualquier sitio (por ejemplo, Documentos).
2. Abre "Spiced Cider.bat".
   Si Windows muestra "Windows protegió su PC", pulsa "Más información" y luego "Ejecutar de todas formas".
3. Escribe tu nombre de jugador y pulsa Jugar.

La primera vez se descarga todo y tarda un rato. Después, cada vez que pulses Jugar se
descargan solas las novedades antes de abrir el juego.

Los datos del juego se guardan en %LOCALAPPDATA%\SpicedCider. Puedes borrar esta carpeta
cuando quieras: no se pierde nada. Se crea un acceso directo "Spiced Cider" en el escritorio.
"@
    Write-Text (Join-Path $stage 'LEEME.txt') ($leeme.Replace("`r`n", "`n"))
    $rels = Get-RelFiles $stage
    $zip = Join-Path $Tool "$($cfg.PackName) - jugadores.zip"
    New-ZipDesdeLista $zip $stage $rels
    Remove-Item -LiteralPath $stage -Recurse -Force
    Say "Creado: $zip" 'Green'
    Say 'Pásaselo a tus amigos. Si cambias de servidor, vuelve a crearlo.'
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
    [System.IO.File]::Copy((Join-Path $stage 'cider-index.toml'), (Join-Path $dest 'index.toml'), $true)
    [System.IO.File]::Copy((Join-Path $stage 'cider-pack.toml'), (Join-Path $dest 'pack.toml'), $true)
    [System.IO.File]::Copy((Join-Path $stage 'cider-changelog.txt'), (Join-Path $dest 'changelog.txt'), $true)
}

function Get-CambiosResumen {
    $cfg = Get-Config
    $scan = Get-PackFiles $cfg
    $cur = Get-Hashes $scan
    $diff = Get-Diff $cur
    $bytes = 0; foreach ($r in $diff.Changed) { $bytes += $cur[$r].s }
    $lista = @($diff.Changed | ForEach-Object { [ordered]@{ p = $_; s = $cur[$_].s; nuevo = ($diff.Nuevos -contains $_) } } | Select-Object -First 400)
    [ordered]@{
        fecha = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); version = $cfg.Version; siguiente = (Step-Version $cfg.Version)
        total = $diff.Changed.Count; bytes = $bytes; cambiados = $lista
        totalBorrados = $diff.Removed.Count; borrados = @($diff.Removed | Select-Object -First 400)
        archivosModpack = $scan.Files.Count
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
        $r = Get-CambiosResumen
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
    $scan = Get-PackFiles $cfg
    $cur = Get-Hashes $scan
    $diff = Get-Diff $cur
    Show-Diff $diff $cur
    if ($diff.Changed.Count -eq 0 -and $diff.Removed.Count -eq 0 -and -not $Version) {
        Say 'No hay cambios en el modpack.' 'Green'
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
    $stage = Join-Path $env:TEMP 'cider-publicar'
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    New-Item -ItemType Directory -Path $stage | Out-Null
    $indexPath = Join-Path $stage 'cider-index.toml'
    Write-Text $indexPath $sb.ToString()
    $indexHash = (Get-FileHash -LiteralPath $indexPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $pack = "name = $(ConvertTo-TomlString $cfg.PackName)`nversion = $(ConvertTo-TomlString $newVersion)`npack-format = `"packwiz:1.1.0`"`n`n[index]`nfile = `"index.toml`"`nhash-format = `"sha256`"`nhash = `"$indexHash`"`n`n[versions]`nminecraft = $(ConvertTo-TomlString $cfg.Minecraft)`nneoforge = $(ConvertTo-TomlString $cfg.NeoForge)`n"
    Write-Text (Join-Path $stage 'cider-pack.toml') $pack

    # changelog (el mensaje puede tener varias lineas)
    $msgLimpio = (($msg -replace "`r", '') -split "`n" | ForEach-Object { $_.TrimEnd() } | Where-Object { $_ -ne '' }) -join "`n"
    $entry = "== $newVersion  ($(Get-Date -Format 'yyyy-MM-dd HH:mm'))`n$msgLimpio`n+$($diff.Changed.Count) archivos cambiados, -$($diff.Removed.Count) borrados`n`n"
    $prev = if (Test-Path -LiteralPath $LogPath) { [System.IO.File]::ReadAllText($LogPath) } else { '' }
    Write-Text (Join-Path $stage 'cider-changelog.txt') ($entry + $prev)

    Set-Tarea 'Subiendo los cambios' 25
    if ($cfg.Mode -eq 'local') {
        Publish-Local $cfg $scan $diff $stage
    } else {
        $upload = @()
        if ($diff.Changed.Count -gt 0) {
            $list = Join-Path $stage 'lista.txt'
            Write-Text $list (($diff.Changed -join "`n") + "`n")
            Say 'Empaquetando archivos...'; Set-Tarea 'Empaquetando archivos' 30
            & tar -cf (Join-Path $stage 'cider-upload.tar') -C $scan.Root -T $list
            if ($LASTEXITCODE -ne 0) { throw 'tar falló al empaquetar los archivos.' }
            $upload += (Join-Path $stage 'cider-upload.tar')
        }
        if ($diff.Removed.Count -gt 0) {
            Write-Text (Join-Path $stage 'cider-borrar.txt') (($diff.Removed -join "`n") + "`n")
            $upload += (Join-Path $stage 'cider-borrar.txt')
        }
        $d = $cfg.RemoteDir.TrimEnd('/')
        $apply = @"
set -e
D='$d'
cd ~
if [ -f cider-upload.tar ]; then tar -xf cider-upload.tar -C "`$D"; rm -f cider-upload.tar; fi
chmod -R a+rX "`$D"
mv -f cider-index.toml "`$D/index.toml"
mv -f cider-pack.toml "`$D/pack.toml"
mv -f cider-changelog.txt "`$D/changelog.txt"
chmod a+r "`$D/index.toml" "`$D/pack.toml" "`$D/changelog.txt"
if [ -f cider-borrar.txt ]; then
  ( cd "`$D" && while IFS= read -r f; do
      case "`$f" in ''|/*|*..*|index.toml|pack.toml|launcher/*) continue;; esac
      rm -f -- "`$f"
    done < ~/cider-borrar.txt
    find . -mindepth 1 -type d -empty -delete )
  rm -f cider-borrar.txt
fi
rm -f cider-aplicar.sh
echo PUBLICADO_OK
"@
        Write-Text (Join-Path $stage 'cider-aplicar.sh') $apply
        $upload += (Join-Path $stage 'cider-index.toml'), (Join-Path $stage 'cider-pack.toml'),
                   (Join-Path $stage 'cider-changelog.txt'), (Join-Path $stage 'cider-aplicar.sh')
        $target = "$($cfg.VpsUser)@$($cfg.VpsHost)"
        Say 'Subiendo al VPS...'; Set-Tarea 'Subiendo al servidor' 40
        & scp -i $cfg.KeyFile -P $cfg.VpsPort -o StrictHostKeyChecking=accept-new @upload "${target}:~/"
        if ($LASTEXITCODE -ne 0) { throw 'La subida falló. No se cambió nada para los jugadores.' }
        $res = & ssh -i $cfg.KeyFile -p $cfg.VpsPort $target 'sh ~/cider-aplicar.sh'
        if ($LASTEXITCODE -ne 0 -or ($res -notcontains 'PUBLICADO_OK')) { throw "El VPS no confirmó la publicación: $res" }
    }

    Write-Text $PubDb (ConvertTo-Json -InputObject @($cur.Values | ForEach-Object { [pscustomobject]@{ p = $_.p; h = $_.h } }) -Compress)
    Write-Text $LogPath ($entry + $prev)
    $cfg.Version = $newVersion; Save-Config $cfg
    Remove-Item -LiteralPath $stage -Recurse -Force
    Say "Versión $newVersion publicada. Tus amigos la recibirán al darle a Jugar." 'Green'

    Publish-Launcher $cfg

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

function Invoke-Launcher {
    $script:TareaNombre = 'launcher'
    $cfg = Get-Config
    if ($cfg.Mode -eq 'local') { if (-not $cfg.LocalDir) { throw 'El modo local no está configurado.' } } else { Assert-Vps $cfg }
    Publish-Launcher $cfg
}

function Show-Menu {
    while ($true) {
        $cfg = Get-Config
        Write-Host ''
        Write-Host "=== $($cfg.PackName) admin  (versión publicada: $($cfg.Version), modo: $($cfg.Mode)) ===" -ForegroundColor Cyan
        Write-Host '1) Ver cambios sin publicar'
        Write-Host '2) Publicar actualización'
        Write-Host '3) Crear paquete para jugadores'
        Write-Host '4) Modo local de prueba'
        Write-Host '5) Configurar VPS y clave'
        Write-Host '6) Salir'
        $op = Read-Host 'Opción'
        if ($op -eq '6') { return }
        try {
            switch ($op) {
                '1' { Invoke-Cambios } '2' { Invoke-Publicar } '3' { Invoke-Jugadores }
                '4' { Invoke-Local } '5' { Invoke-Configurar } default { }
            }
        } catch { Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red }
    }
}

try {
    if ($Tarea) { if (Test-Path -LiteralPath $TareaLog) { Remove-Item -LiteralPath $TareaLog -Force } }
    switch ($Comando.ToLowerInvariant()) {
        ''           { Show-Menu }
        'configurar' { Invoke-Configurar }
        'cambios'    { Invoke-Cambios }
        'publicar'   { Invoke-Publicar }
        'jugadores'  { Invoke-Jugadores }
        'instancia'  { Invoke-Jugadores }
        'launcher'   { Invoke-Launcher }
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
