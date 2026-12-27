# iniciar.ps1 - servidor de Minecraft de Pugcraft.
# Antes de abrirlo copia del modpack publicado los mods y la configuracion nuevos (sin los que solo
# sirven en el juego del jugador). Mientras esta abierto, mira cada minuto si publicaste otra version:
# avisa en el chat, se cierra, se actualiza y vuelve a abrirse solo.
# Si un mod de jugador lo hace fallar al arrancar, lo aparta (solo-cliente.txt) y vuelve a intentarlo.
param([switch]$SoloActualizar)
$ErrorActionPreference = 'Stop'
$Raiz = $PSScriptRoot
Set-Location -LiteralPath $Raiz
[Environment]::CurrentDirectory = $Raiz
$Utf8 = New-Object System.Text.UTF8Encoding $false
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }
$Host.UI.RawUI.WindowTitle = 'Servidor de Pugcraft'

$ConfPath   = Join-Path $Raiz 'servidor.json'
$EstadoPath = Join-Path $Raiz 'sincronizado.json'
$ListaPath  = Join-Path $Raiz 'solo-cliente.txt'
$Mods       = Join-Path $Raiz 'mods'
$Apartados  = Join-Path $Raiz 'mods-solo-cliente'
$Carpetas   = @('mods/', 'config/', 'defaultconfigs/')   # lo que se copia del modpack

function Say([string]$m, [string]$c = 'Gray') { Write-Host ("[{0:HH:mm:ss}] {1}" -f (Get-Date), $m) -ForegroundColor $c }

function Read-Json([string]$p) { if (Test-Path -LiteralPath $p) { [System.IO.File]::ReadAllText($p, [System.Text.Encoding]::UTF8) | ConvertFrom-Json } }
function Save-Json([string]$p, $o) { [System.IO.File]::WriteAllText($p, (ConvertTo-Json -InputObject $o -Depth 6), $Utf8) }

function Get-Bytes([string]$url, [int]$ms = 20000) {
    $rq = [System.Net.HttpWebRequest]::Create("$url$(if ($url.Contains('?')) { '&' } else { '?' })_=$([DateTime]::UtcNow.Ticks)")
    $rq.Timeout = $ms; $rq.ReadWriteTimeout = $ms; $rq.UserAgent = 'Pugcraft-Servidor'
    $rs = $rq.GetResponse()
    try { $m = New-Object System.IO.MemoryStream; $rs.GetResponseStream().CopyTo($m); , $m.ToArray() } finally { $rs.Close() }
}
function Get-Texto([string]$url) { [System.Text.Encoding]::UTF8.GetString((Get-Bytes $url)) }
function Get-Sha([byte[]]$b) { -join ([System.Security.Cryptography.SHA256]::Create().ComputeHash($b) | ForEach-Object { $_.ToString('x2') }) }
function Get-ShaArchivo([string]$p) { (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant() }
function Get-Valor([string]$toml, [string]$clave) { $m = [regex]::Match($toml, "(?m)^\s*$clave\s*=\s*""([^""]*)"""); if ($m.Success) { $m.Groups[1].Value } else { '' } }

# ---------------------------------------------------------------- configuracion
$Conf = Read-Json $ConfPath
if (-not $Conf -or -not $Conf.url) {
    Say 'Falta la dirección del modpack (la misma que usa el launcher).' 'Yellow'
    $u = (Read-Host 'Pega la dirección').Trim().TrimEnd('/')
    if ($u -notmatch '^https?://\S+$') { throw 'Esa dirección no es válida.' }
    $Conf = [pscustomobject]@{ url = $u }
    Save-Json $ConfPath $Conf
}
$Url = ([string]$Conf.url).TrimEnd('/')
$Java = @([string]$Conf.java, (Join-Path $env:LOCALAPPDATA 'Pugcraft\java\bin\java.exe')) | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1
if (-not $Java) { $Java = 'java' }

# ---------------------------------------------------------------- mods que solo sirven al jugador
function Get-SoloCliente {
    if (-not (Test-Path -LiteralPath $ListaPath)) { return @() }
    @(Get-Content -LiteralPath $ListaPath -Encoding UTF8 | ForEach-Object { ($_ -replace '#.*$', '').Trim().ToLowerInvariant() } | Where-Object { $_ })
}

# Nombre del mod y si su propio archivo dice que es solo para el juego del jugador.
function Get-InfoMod([string]$jar) {
    $r = @{ id = ''; cliente = $false }
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $z = [System.IO.Compression.ZipFile]::OpenRead($jar)
        try {
            $e = $z.GetEntry('META-INF/neoforge.mods.toml'); if (-not $e) { $e = $z.GetEntry('META-INF/mods.toml') }
            if ($e) {
                $sr = New-Object System.IO.StreamReader($e.Open()); $t = $sr.ReadToEnd(); $sr.Close()
                $m = [regex]::Match($t, '(?s)\[\[mods\]\].*?modId\s*=\s*"([\w\-]+)"')
                if ($m.Success) { $r.id = $m.Groups[1].Value.ToLowerInvariant() }
                if ($t -match 'displayTest\s*=\s*"IGNORE_ALL_VERSION"' -or $t -match 'clientSideOnly\s*=\s*true') { $r.cliente = $true }
            } elseif ($e = $z.GetEntry('fabric.mod.json')) {
                $sr = New-Object System.IO.StreamReader($e.Open()); $t = $sr.ReadToEnd(); $sr.Close()
                if ($t -match '"environment"\s*:\s*"client"') { $r.cliente = $true }
            }
        } finally { $z.Dispose() }
    } catch { }
    $r
}

# Mods que segun su pagina de Modrinth no hacen nada en un servidor (solo graficos, menus, sonidos...):
# no se cargan en el servidor. Se pregunta una vez por archivo y se guarda en modrinth-lados.json.
$script:SinUso = @{}
function Update-SinUso {
    $script:SinUso = @{}
    $cfg = Read-Json (Join-Path $Raiz 'servidor.json')
    # por defecto el servidor lleva los mismos mods que el juego de los jugadores (ver pugcraft-servidor.py)
    if (-not $cfg -or $cfg.todosLosMods -or -not $cfg.quitarModsDeCliente) { return }
    $cachePath = Join-Path $Raiz 'modrinth-lados.json'
    $cache = @{}
    $c = Read-Json $cachePath
    if ($c) { foreach ($pr in $c.PSObject.Properties) { $cache[$pr.Name] = [string]$pr.Value } }
    $jars = @(Get-ChildItem -LiteralPath $Mods, $Apartados -Filter '*.jar' -File -ErrorAction SilentlyContinue)
    $porHash = @{}
    foreach ($j in $jars) { $porHash[(Get-FileHash -LiteralPath $j.FullName -Algorithm SHA1).Hash.ToLowerInvariant()] = $j.Name }
    $faltan = @($porHash.Keys | Where-Object { -not $cache.ContainsKey($_) })
    if ($faltan.Count) {
        try {
            $h = @{ 'User-Agent' = 'pugcraft-launcher' }
            $body = @{ hashes = $faltan; algorithm = 'sha1' } | ConvertTo-Json
            $vers = Invoke-RestMethod -Method Post -Uri 'https://api.modrinth.com/v2/version_files' -Body $body -ContentType 'application/json' -Headers $h -TimeoutSec 30
            $proy = @{}
            foreach ($pr in $vers.PSObject.Properties) { $proy[$pr.Name] = $pr.Value.project_id }
            $ids = @($proy.Values | Select-Object -Unique)
            $lado = @{}
            for ($i = 0; $i -lt $ids.Count; $i += 100) {
                $parte = $ids[$i..([math]::Min($i + 99, $ids.Count - 1))]
                $u = 'https://api.modrinth.com/v2/projects?ids=' + [uri]::EscapeDataString((ConvertTo-Json @($parte) -Compress))
                foreach ($x in (Invoke-RestMethod -Uri $u -Headers $h -TimeoutSec 30)) { $lado[$x.id] = $x.server_side }
            }
            # lo que Modrinth no conoce se guarda como desconocido y se queda en el servidor
            foreach ($k in $faltan) { $cache[$k] = if ($proy.ContainsKey($k) -and $lado.ContainsKey($proy[$k])) { [string]$lado[$proy[$k]] } else { 'desconocido' } }
            Save-Json $cachePath $cache
        } catch { Say "No se pudo preguntar a Modrinth qué mods sirven en el servidor ($($_.Exception.Message)); se dejan todos." 'Yellow' }
    }
    $cambio = $false
    foreach ($k in $porHash.Keys) {
        if ($cache[$k] -ne 'unsupported') { continue }
        # si abre un canal de red, el juego del jugador lo exige tambien en el servidor para dejarle entrar
        if (-not $cache.ContainsKey("red:$k")) {
            $j = $jars | Where-Object { $_.Name -eq $porHash[$k] } | Select-Object -First 1
            $cache["red:$k"] = [string](Test-UsaRed $j.FullName); $cambio = $true
        }
        if ($cache["red:$k"] -ne 'True') { $script:SinUso[$porHash[$k].ToLowerInvariant()] = $true }
    }
    if ($cambio) { Save-Json $cachePath $cache }
}

function Test-UsaRed([string]$jar) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    try {
        $z = [System.IO.Compression.ZipFile]::OpenRead($jar)
        try {
            foreach ($e in $z.Entries) {
                if (-not $e.FullName.EndsWith('.class')) { continue }
                $s = $e.Open(); $ms = New-Object System.IO.MemoryStream
                try { $s.CopyTo($ms) } finally { $s.Dispose() }
                $txt = [System.Text.Encoding]::ASCII.GetString($ms.ToArray())
                if ($txt.Contains('PayloadRegistrar') -or $txt.Contains('RegisterPayloadHandlersEvent')) { return $true }
            }
        } finally { $z.Dispose() }
    } catch { }
    $false
}

function Test-SoloCliente([string]$jar, $lista) {
    $nombre = [System.IO.Path]::GetFileName($jar).ToLowerInvariant()
    if ($script:SinUso.ContainsKey($nombre)) { return $true }
    $i = Get-InfoMod $jar
    foreach ($x in $lista) { if (($i.id -and $i.id -eq $x) -or $nombre.StartsWith($x)) { return $true } }
    $false
}

# ---------------------------------------------------------------- copiar el modpack publicado
function Sync-Pack {
    $pack = Get-Texto "$Url/pack.toml"
    $version = Get-Valor $pack 'version'
    $mc = Get-Valor $pack 'minecraft'; $neo = Get-Valor $pack 'neoforge'
    Install-NeoForge $neo
    $indexNombre = ([regex]::Match($pack, '(?ms)^\[index\].*?^\s*file\s*=\s*"([^"]+)"')).Groups[1].Value
    if (-not $indexNombre) { $indexNombre = 'index.toml' }
    $index = Get-Texto "$Url/$indexNombre"
    $remoto = [ordered]@{}
    foreach ($b in [regex]::Matches($index, '(?ms)^\[\[files\]\](.*?)(?=^\[\[files\]\]|\z)')) {
        $f = Get-Valor $b.Groups[1].Value 'file'; $h = (Get-Valor $b.Groups[1].Value 'hash').ToLowerInvariant()
        if (-not $f -or -not $h) { continue }
        if ($f -match '(^|/)\.\.(/|$)' -or $f -match '^[/\\]' -or $f -match ':') { continue }
        if (-not ($Carpetas | Where-Object { $f.StartsWith($_) })) { continue }
        $remoto[$f] = $h
    }
    $est = Read-Json $EstadoPath
    $antes = @{}
    if ($est -and $est.archivos) { foreach ($p in $est.archivos.PSObject.Properties) { $antes[$p.Name] = [string]$p.Value } }
    $lista = Get-SoloCliente
    $nuevos = 0; $quitados = 0; $nApart = 0
    New-Item -ItemType Directory -Force -Path $Apartados | Out-Null
    foreach ($f in $remoto.Keys) {
        $h = $remoto[$f]
        $dest = Join-Path $Raiz ($f.Replace('/', '\'))
        $aparte = if ($f.StartsWith('mods/')) { Join-Path $Apartados ([System.IO.Path]::GetFileName($f)) } else { '' }
        $esta = if (Test-Path -LiteralPath $dest) { $dest } elseif ($aparte -and (Test-Path -LiteralPath $aparte)) { $aparte } else { '' }
        # ya esta y no cambio en el modpack: se respeta (asi tus cambios en config no se pierden)
        if ($esta -and $antes[$f] -eq $h) { continue }
        if ($esta -and -not $antes.ContainsKey($f) -and (Get-ShaArchivo $esta) -eq $h) { continue }
        $bytes = Get-Bytes "$Url/$f" 60000
        if ((Get-Sha $bytes) -ne $h) { Say "No coincide la descarga de $f; se deja para la próxima." 'Yellow'; $remoto[$f] = $antes[$f]; continue }
        if ($esta) { Remove-Item -LiteralPath $esta -Force }
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dest) | Out-Null
        [System.IO.File]::WriteAllBytes($dest, $bytes)
        $nuevos++
    }
    # lo que ya no esta en el modpack (solo lo que puso este programa)
    foreach ($f in $antes.Keys) {
        if ($remoto.Contains($f)) { continue }
        foreach ($p in @((Join-Path $Raiz ($f.Replace('/', '\'))), $(if ($f.StartsWith('mods/')) { Join-Path $Apartados ([System.IO.Path]::GetFileName($f)) }))) {
            if ($p -and (Test-Path -LiteralPath $p)) { Remove-Item -LiteralPath $p -Force; $quitados++ }
        }
    }
    # mods que no estan en el modpack (de antes o puestos a mano): el juego de los jugadores no los tiene,
    # asi que no dejarian entrar a nadie. Se guardan aparte, no se borran.
    $enPack = @{}
    foreach ($f in $remoto.Keys) { if ($f.StartsWith('mods/')) { $enPack[[System.IO.Path]::GetFileName($f)] = $true } }
    $nFuera = 0
    if ($enPack.Count) {
        $fuera = Join-Path $Raiz 'mods-fuera-del-modpack'
        foreach ($jar in @(Get-ChildItem -LiteralPath $Mods -Filter '*.jar' -File -ErrorAction SilentlyContinue)) {
            if ($enPack.ContainsKey($jar.Name)) { continue }
            New-Item -ItemType Directory -Force -Path $fuera | Out-Null
            Move-Item -LiteralPath $jar.FullName -Destination (Join-Path $fuera $jar.Name) -Force; $nFuera++
            Say "Fuera del servidor (no está en el modpack): $($jar.Name)" 'Yellow'
        }
    }
    Update-SinUso
    # los apartados que ya no estan en la lista vuelven (todo igual que en el juego, salvo lo que lo tumba)
    foreach ($jar in @(Get-ChildItem -LiteralPath $Apartados -Filter '*.jar' -File -ErrorAction SilentlyContinue)) {
        if ($enPack.ContainsKey($jar.Name) -and -not (Test-SoloCliente $jar.FullName $lista)) { Move-Item -LiteralPath $jar.FullName -Destination (Join-Path $Mods $jar.Name) -Force }
    }
    # los mods que no dejan arrancar el servidor, fuera de su carpeta
    foreach ($jar in @(Get-ChildItem -LiteralPath $Mods -Filter '*.jar' -File -ErrorAction SilentlyContinue)) {
        if (Test-SoloCliente $jar.FullName $lista) { Move-Item -LiteralPath $jar.FullName -Destination (Join-Path $Apartados $jar.Name) -Force; $nApart++ }
    }
    Save-Json $EstadoPath ([ordered]@{ version = $version; minecraft = $mc; neoforge = $neo; archivos = $remoto })
    $det = @(); if ($nuevos) { $det += "$nuevos archivos nuevos" }; if ($quitados) { $det += "$quitados quitados" }; if ($nApart) { $det += "$nApart mods de jugador apartados" }; if ($nFuera) { $det += "$nFuera mods que no son del modpack apartados" }
    Say ("Modpack {0}{1}" -f $version, $(if ($det) { ': ' + ($det -join ', ') } else { ', ya estaba al día' })) 'Green'
    $version
}

function Get-VersionRemota { try { Get-Valor (Get-Texto "$Url/pack.toml") 'version' } catch { '' } }

# ---------------------------------------------------------------- NeoForge
function Get-ArgsFile([string]$neo) { Join-Path $Raiz "libraries\net\neoforged\neoforge\$neo\win_args.txt" }
function Install-NeoForge([string]$neo) {
    if (-not $neo -or (Test-Path -LiteralPath (Get-ArgsFile $neo))) { return }
    Say "Instalando NeoForge $neo (solo la primera vez o cuando cambia)..." 'Cyan'
    $jar = Join-Path $Raiz 'neoforge-installer.jar'
    [System.IO.File]::WriteAllBytes($jar, (Get-Bytes "https://maven.neoforged.net/releases/net/neoforged/neoforge/$neo/neoforge-$neo-installer.jar" 120000))
    & $Java -jar $jar --installServer $Raiz | Out-File -LiteralPath (Join-Path $Raiz 'instalacion.log') -Encoding utf8
    Remove-Item -LiteralPath $jar, "$jar.log" -Force -ErrorAction SilentlyContinue
    foreach ($f in 'run.bat', 'run.sh') { Remove-Item -LiteralPath (Join-Path $Raiz $f) -Force -ErrorAction SilentlyContinue }
    if (-not (Test-Path -LiteralPath (Get-ArgsFile $neo))) { throw "No se pudo instalar NeoForge $neo. Mira instalacion.log." }
}

# ---------------------------------------------------------------- consola remota (para avisar y cerrar)
function Get-Propiedades {
    $p = Join-Path $Raiz 'server.properties'
    $l = if (Test-Path -LiteralPath $p) { @(Get-Content -LiteralPath $p -Encoding UTF8) } else { @() }
    $d = [ordered]@{}; foreach ($x in $l) { if ($x -match '^\s*([^#=][^=]*)=(.*)$') { $d[$Matches[1].Trim()] = $Matches[2] } }
    $d
}
function Initialize-Rcon {
    $p = Join-Path $Raiz 'server.properties'
    $d = Get-Propiedades
    $cambio = $false
    if ($d['enable-rcon'] -ne 'true') { $d['enable-rcon'] = 'true'; $cambio = $true }
    if (-not $d['rcon.port']) { $d['rcon.port'] = '25575'; $cambio = $true }
    if (-not $d['rcon.password']) { $d['rcon.password'] = [guid]::NewGuid().ToString('N'); $cambio = $true }
    if ($d['broadcast-rcon-to-ops'] -ne 'false') { $d['broadcast-rcon-to-ops'] = 'false'; $cambio = $true }
    if ($cambio) { [System.IO.File]::WriteAllLines($p, [string[]]@($d.Keys | ForEach-Object { "$_=$($d[$_])" }), $Utf8) }
    $script:Rcon = @{ puerto = [int]$d['rcon.port']; clave = [string]$d['rcon.password'] }
}
function Send-Rcon([string]$cmd) {
    $c = New-Object System.Net.Sockets.TcpClient
    try {
        $c.Connect('127.0.0.1', $script:Rcon.puerto); $s = $c.GetStream(); $s.ReadTimeout = 5000
        $enviar = {
            param($id, $tipo, $txt)
            $b = [System.Text.Encoding]::UTF8.GetBytes($txt)
            $m = New-Object System.IO.MemoryStream; $w = New-Object System.IO.BinaryWriter($m)
            $w.Write([int](10 + $b.Length)); $w.Write([int]$id); $w.Write([int]$tipo); $w.Write($b); $w.Write([byte]0); $w.Write([byte]0)
            $a = $m.ToArray(); $s.Write($a, 0, $a.Length)
            $r = New-Object System.IO.BinaryReader($s); $n = $r.ReadInt32(); $rid = $r.ReadInt32(); [void]$r.ReadBytes($n - 4); $rid
        }
        if ((& $enviar 1 3 $script:Rcon.clave) -eq -1) { throw 'Clave de rcon rechazada' }
        [void](& $enviar 2 2 $cmd)
        $true
    } catch { $false } finally { $c.Close() }
}

# ---------------------------------------------------------------- arranque que no se deja tumbar por un mod de jugador
function Find-JarDeMod([string]$id) {
    foreach ($jar in @(Get-ChildItem -LiteralPath $Mods -Filter '*.jar' -File)) { if ((Get-InfoMod $jar.FullName).id -eq $id.ToLowerInvariant()) { return $jar } }
    $null
}

function Get-ModsQueFallan([datetime]$desde) {
    $ids = @()
    $textos = @()
    foreach ($f in 'logs\latest.log', 'logs\errores-consola.txt') { $p = Join-Path $Raiz $f; if ((Test-Path -LiteralPath $p) -and (Get-Item -LiteralPath $p).LastWriteTime -ge $desde) { $textos += [System.IO.File]::ReadAllText($p) } }
    foreach ($t in $textos) {
        $l = $t -split "`r?`n"
        for ($i = 0; $i -lt $l.Count; $i++) {
            # la clase del juego que no existe en un servidor: el primer mod de la traza es el culpable
            if ($l[$i] -match '^\s*(Caused by|java\.lang|Exception)' -and $l[$i] -match 'invalid dist DEDICATED_SERVER|ClassNotFoundException: net\.minecraft\.client|NoClassDefFoundError: (net/minecraft/client|org/lwjgl)') {
                foreach ($x in $l[($i + 1)..([math]::Min($i + 80, $l.Count - 1))]) {
                    if ($x -match 'at (?:TRANSFORMER|LAYER [A-Z]+)/([\w\-]+?)(?:_service)?@' -and @('minecraft', 'neoforge', 'fml_loader', 'cpw.mods.modlauncher') -notcontains $Matches[1]) { $ids += $Matches[1].ToLowerInvariant(); break }
                }
            }
        }
        $ids += [regex]::Matches($t, 'Failed to create mod instance\. ModID: ([\w\-]+)') | ForEach-Object { $_.Groups[1].Value.ToLowerInvariant() }
        # una libreria de juego que el servidor no tiene (p. ej. org.lwjgl.zstd): el mod que la trae
        foreach ($m in [regex]::Matches($t, 'Module \S+ not found, required by (\S+)')) {
            $tok = $m.Groups[1].Value.Split('.')[-1].ToLowerInvariant()
            foreach ($jar in @(Get-ChildItem -LiteralPath $Mods -Filter '*.jar' -File)) {
                try { $z = [System.IO.Compression.ZipFile]::OpenRead($jar.FullName); try { if ($z.Entries | Where-Object { $_.FullName -match "$tok.*\.jar$" }) { $ids += $jar.Name.ToLowerInvariant() } } finally { $z.Dispose() } } catch { }
            }
        }
    }
    foreach ($cr in @(Get-ChildItem -LiteralPath (Join-Path $Raiz 'crash-reports') -Filter '*.txt' -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $desde })) {
        $t = [System.IO.File]::ReadAllText($cr.FullName)
        if ($t -notmatch 'invalid dist DEDICATED_SERVER') { continue }   # solo fallos de mods de jugador
        $ids += [regex]::Matches($t, 'Failure message: .*?\(([\w\-]+)\) has failed to load correctly') | ForEach-Object { $_.Groups[1].Value.ToLowerInvariant() }
    }
    $log = Join-Path $Raiz 'logs\latest.log'
    if (Test-Path -LiteralPath $log) {
        $t = [System.IO.File]::ReadAllText($log)
        foreach ($c in ([regex]::Matches($t, 'Failed to load class (\S+)') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)) {
            $ruta = $c.Replace('.', '/') + '.class'
            foreach ($jar in @(Get-ChildItem -LiteralPath $Mods -Filter '*.jar' -File)) {
                try {
                    $z = [System.IO.Compression.ZipFile]::OpenRead($jar.FullName)
                    try { if ($z.GetEntry($ruta)) { $i = Get-InfoMod $jar.FullName; $ids += $(if ($i.id) { $i.id } else { $jar.Name.ToLowerInvariant() }) } } finally { $z.Dispose() }
                } catch { }
            }
        }
    }
    # se guardan como modId si el mod lo tiene, si no por el nombre del archivo
    @($ids | Select-Object -Unique)
}

function Test-Listo { $log = Join-Path $Raiz 'logs\latest.log'; (Test-Path -LiteralPath $log) -and ([System.IO.File]::ReadAllText($log) -match 'Done \(') }

# ---------------------------------------------------------------- principal
$version = ''
$intentos = 0
$caidas = @()
while ($true) {
    try { $version = Sync-Pack } catch { Say "No se pudo actualizar desde el modpack: $($_.Exception.Message). Se abre con lo que ya hay." 'Yellow' }
    if ($SoloActualizar) { return }
    $est = Read-Json $EstadoPath
    $neo = if ($est) { [string]$est.neoforge } else { '' }
    $argsFile = if ($neo) { Get-ArgsFile $neo } else { @(Get-ChildItem -Path (Join-Path $Raiz 'libraries\net\neoforged\neoforge\*\win_args.txt') -ErrorAction SilentlyContinue | Select-Object -Last 1).FullName }
    if (-not $argsFile -or -not (Test-Path -LiteralPath $argsFile)) { throw 'Falta NeoForge. Revisa la dirección del modpack en servidor.json.' }
    Initialize-Rcon
    $rel = $argsFile.Substring($Raiz.Length + 1).Replace('\', '/')
    Say "Abriendo el servidor (modpack $version). Escribe stop para apagarlo." 'Cyan'
    $t0 = Get-Date
    New-Item -ItemType Directory -Force -Path (Join-Path $Raiz 'logs') | Out-Null
    $p = Start-Process -FilePath $Java -ArgumentList "@user_jvm_args.txt @$rel nogui" -WorkingDirectory $Raiz -NoNewWindow -PassThru -RedirectStandardError (Join-Path $Raiz 'logs\errores-consola.txt')
    $motivo = ''; $mirada = Get-Date
    while (-not $p.HasExited) {
        Start-Sleep -Seconds 2
        if (((Get-Date) - $mirada).TotalSeconds -lt 60 -or -not $version) { continue }
        $mirada = Get-Date
        $v = Get-VersionRemota
        if ($v -and $v -ne $version) {
            Say "Publicaste la versión $v. El servidor se reinicia en 60 segundos para actualizarse." 'Cyan'
            if (Send-Rcon "say Nueva versión del modpack ($v). El servidor se reinicia en 1 minuto; actualiza el launcher y vuelve a entrar.") {
                Start-Sleep -Seconds 50
                [void](Send-Rcon 'say Reiniciando...'); Start-Sleep -Seconds 10
                [void](Send-Rcon 'stop')
                $motivo = 'actualizar'
                if (-not $p.WaitForExit(120000)) { $p.Kill() }
            } else { Say 'No pude avisar al servidor; se actualizará la próxima vez que lo abras.' 'Yellow'; $version = $v }
        }
    }
    if ($motivo -eq 'actualizar') { $intentos = 0; continue }
    if (-not (Test-Listo)) {
        $malos = Get-ModsQueFallan $t0
        if ($malos.Count -and $intentos -lt 8) {
            $intentos++
            Say ("Estos mods son solo para el juego del jugador y no dejan arrancar el servidor: {0}. Se apartan y se vuelve a intentar." -f ($malos -join ', ')) 'Yellow'
            Add-Content -LiteralPath $ListaPath -Value ($malos | ForEach-Object { "$_    # apartado solo al fallar el $(Get-Date -Format yyyy-MM-dd)" }) -Encoding UTF8
            continue
        }
        Say 'El servidor no llegó a arrancar. Mira la carpeta logs (o crash-reports).' 'Red'
        break
    }
    # se cayo estando en marcha (crash o congelado): se vuelve a abrir solo, salvo que caiga sin parar
    $informe = @(Get-ChildItem -LiteralPath (Join-Path $Raiz 'crash-reports') -Filter '*.txt' -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $t0 })
    if ($informe.Count -or $p.ExitCode -ne 0) {
        $caidas = @($caidas | Where-Object { ((Get-Date) - $_).TotalMinutes -lt 30 }) + (Get-Date)
        $donde = if ($informe.Count) { " Informe: crash-reports\$($informe[-1].Name)" } else { '' }
        if ($caidas.Count -ge 4) { Say "El servidor se ha caído 4 veces en 30 minutos; se deja apagado para que lo revises.$donde" 'Red'; break }
        Say "El servidor se cayó. Se vuelve a abrir en 10 segundos.$donde" 'Yellow'
        Start-Sleep -Seconds 10; continue
    }
    break
}
