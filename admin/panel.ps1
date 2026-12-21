# panel.ps1 - ventana de administrador de Pugcraft.
# Abre una ventana con botones (Publicar, Historial, Jugadores, Ajustes). El trabajo pesado
# lo hace admin.ps1 en segundo plano; esta ventana solo lo lanza y muestra el avance.
# Compatible con Windows PowerShell 5.1.
param(
    [switch]$SinVentana,
    [switch]$Incrustado,     # lo abre el launcher de jugadores: se muestra en su ventana
    [int]$PuertoBase = 47900
)
$ErrorActionPreference = 'Stop'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }
$Tool  = $PSScriptRoot
$App   = [System.IO.Path]::Combine((Split-Path -Parent $Tool), 'launcher', 'app')
$IsWin = ($env:OS -eq 'Windows_NT')
$PSExe = (Get-Process -Id $PID).Path
$Utf8  = New-Object System.Text.UTF8Encoding $false
. (Join-Path $App 'servidor.ps1')

$AdminPs1  = Join-Path $Tool 'admin.ps1'
$CfgPath   = Join-Path $Tool 'admin-config.json'
$Estado    = Join-Path $Tool 'estado'
$TareaPath = Join-Path $Estado 'tarea.json'
$TareaLog  = Join-Path $Estado 'tarea.log'
$TareaErr  = Join-Path $Estado 'tarea-error.txt'
$CambiosPath = Join-Path $Estado 'cambios.json'
$LogPath   = Join-Path $Estado 'changelog.txt'
$LauDb     = Join-Path $Estado 'launcher-publicado.json'
$ServePid  = Join-Path $Estado 'serve.pid'
$Copias    = Join-Path $Tool 'copias'
$PanelJson = Join-Path $Estado 'panel.json'
New-Item -ItemType Directory -Force -Path $Estado | Out-Null

$script:ArrancadoEn = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
$script:TareaPid = 0
$script:PruebaPid = 0
$script:Latido = Get-Date

# ------------------------------------------------------------------ configuracion
function Get-AdminCfg {
    $d = [ordered]@{
        PackDir = ''; PackName = 'Pugcraft'; Mode = 'local'
        LocalDir = ''; Version = '1.0.0'; VpsHost = ''; VpsUser = 'pugcraft'; VpsPort = 22; RemoteDir = ''; PublicUrl = ''
        KeyFile = (Join-Path $HOME '.ssh\pugcraft_admin'); FreesmDir = (Join-Path $Tool 'FreesmLauncher')
        Minecraft = '1.21.1'; NeoForge = '21.1.267'; RamMB = 6144; CopiasMax = 5; DiscordWebhook = ''; Comunidad = $null
    }
    $c = Read-JsonSafe $CfgPath
    if ($c) {
        foreach ($k in @($d.Keys)) {
            if (($c.PSObject.Properties.Name -contains $k) -and $null -ne $c.$k -and "$($c.$k)" -ne '') { $d[$k] = $c.$k }
        }
    }
    [pscustomobject]$d
}

function Save-AdminCfg([hashtable]$cambios) {
    $raw = Read-JsonSafe $CfgPath
    if (-not $raw) { $raw = [pscustomobject](Get-AdminCfg) }
    foreach ($k in $cambios.Keys) { $raw | Add-Member -NotePropertyName $k -NotePropertyValue $cambios[$k] -Force }
    [System.IO.File]::WriteAllText($CfgPath, ((ConvertTo-Json -InputObject $raw -Depth 6).Replace("`r`n", "`n")), $Utf8)
}

function Test-Puerto([int]$puerto) {
    $c = New-Object System.Net.Sockets.TcpClient
    try {
        $ar = $c.BeginConnect('127.0.0.1', $puerto, $null, $null)
        return ($ar.AsyncWaitHandle.WaitOne(300) -and $c.Connected)
    } catch { return $false } finally { try { $c.Close() } catch { } }
}

function Get-PuertoLocal($cfg) {
    if ([string]$cfg.PublicUrl -match '^http://127\.0\.0\.1:(\d+)(/|$)') { return [int]$Matches[1] }
    0
}

function Get-DatosPrueba {
    if ($env:LOCALAPPDATA) {
        $v = Join-Path $env:LOCALAPPDATA 'SpicedCiderPrueba'; $n = Join-Path $env:LOCALAPPDATA 'PugcraftPrueba'
        if ((Test-Path -LiteralPath $v) -and -not (Test-Path -LiteralPath $n)) { try { [System.IO.Directory]::Move($v, $n) } catch { return $v } }
    }
    if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'PugcraftPrueba' } else { Join-Path $Estado 'prueba-jugador' }
}

function Get-ProgramaPath($cfg) { Join-Path $Tool "$($cfg.PackName).exe" }

# ------------------------------------------------------------------ tareas (admin.ps1 en segundo plano)
function Get-TareaUi {
    $r = [ordered]@{ nombre = ''; activa = $false; texto = ''; pct = -1; error = ''; t = 0; reciente = $false; log = @() }
    $t = Read-JsonSafe $TareaPath
    if ($t) {
        if ($t.activa) {
            $id = if ($script:TareaPid) { $script:TareaPid } else { [int]$t.pid }
            if (-not (Test-Vivo $id)) {
                Start-Sleep -Milliseconds 200
                $t2 = Read-JsonSafe $TareaPath
                if ($t2 -and -not $t2.activa) { $t = $t2 }
                else {
                    $detalle = ''
                    if (Test-Path -LiteralPath $TareaErr) {
                        $detalle = ([System.IO.File]::ReadAllText($TareaErr, $Utf8)).Trim()
                        if ($detalle.Length -gt 400) { $detalle = $detalle.Substring(0, 400) }
                    }
                    $msg = 'El proceso se detuvo antes de terminar.'
                    if ($detalle) { $msg += ' ' + $detalle }
                    Write-JsonAtomic $TareaPath ([ordered]@{ nombre = [string]$t.nombre; activa = $false; texto = 'Algo salió mal'; pct = -1
                        error = $msg; pid = 0; t = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() })
                    $t = Read-JsonSafe $TareaPath
                }
            }
        }
        $r.nombre = [string]$t.nombre; $r.activa = [bool]$t.activa; $r.texto = [string]$t.texto; $r.pct = $t.pct
        $r.error = [string]$t.error; $r.t = [int64]$t.t; $r.reciente = ([int64]$t.t -ge $script:ArrancadoEn)
        if (Test-Path -LiteralPath $TareaLog) {
            try {
                $lineas = @([System.IO.File]::ReadAllLines($TareaLog, $Utf8))
                $r.log = @($lineas | Select-Object -Last 16)
            } catch { }
        }
    }
    $r
}

function Start-Admin([string]$cmd, [string]$extra = '') {
    $t = Get-TareaUi
    if ($t.activa) { throw 'Ya hay una tarea en marcha. Espera a que termine.' }
    foreach ($f in $TareaLog, $TareaErr) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue } }
    Write-JsonAtomic $TareaPath ([ordered]@{ nombre = $cmd; activa = $true; texto = 'Empezando'; pct = -1; error = ''; pid = 0
        t = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() })
    $opc = if ($IsWin) { '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden' } else { '-NoProfile' }
    $a = "$opc -File `"$AdminPs1`" $cmd -Auto -Tarea $extra"
    $sp = @{ FilePath = $PSExe; ArgumentList = $a; PassThru = $true; RedirectStandardError = $TareaErr }
    if ($IsWin) { $sp.WindowStyle = 'Hidden' }
    $p = Start-Process @sp
    $script:TareaPid = $p.Id
}

# ------------------------------------------------------------------ servidor local de pruebas
function Start-ServidorLocal {
    $cfg = Get-AdminCfg
    $puerto = Get-PuertoLocal $cfg
    if ($puerto -le 0) { throw 'El modo de prueba no está activado. Actívalo en Ajustes.' }
    if (Test-Puerto $puerto) { return }
    $opc = if ($IsWin) { '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden' } else { '-NoProfile' }
    $sp = @{ FilePath = $PSExe; ArgumentList = "$opc -File `"$AdminPs1`" servir -Puerto $puerto"; PassThru = $true }
    if ($IsWin) { $sp.WindowStyle = 'Hidden' }
    $p = Start-Process @sp
    [System.IO.File]::WriteAllText($ServePid, [string]$p.Id, $Utf8)
    for ($i = 0; $i -lt 20; $i++) { if (Test-Puerto $puerto) { return }; Start-Sleep -Milliseconds 250 }
    throw 'No se pudo encender el servidor de prueba. Puede que otro programa use el puerto.'
}

function Get-ServePid {
    if (-not (Test-Path -LiteralPath $ServePid)) { return 0 }
    try { return [int]([System.IO.File]::ReadAllText($ServePid).Trim()) } catch { return 0 }
}

function Stop-ServidorLocal {
    $id = Get-ServePid
    if ($id -and (Test-Vivo $id)) {
        if ($IsWin) { & taskkill.exe /PID $id /T /F 2>&1 | Out-Null } else { Stop-Process -Id $id -Force -ErrorAction SilentlyContinue }
        $puerto = Get-PuertoLocal (Get-AdminCfg)
        for ($i = 0; $i -lt 16 -and $puerto -gt 0 -and (Test-Puerto $puerto); $i++) { Start-Sleep -Milliseconds 250 }
    }
    Remove-Item -LiteralPath $ServePid -Force -ErrorAction SilentlyContinue
}

# ------------------------------------------------------------------ historial
function Get-Historial {
    if (-not (Test-Path -LiteralPath $LogPath)) { return @() }
    foreach ($v in (ConvertFrom-Changelog ([System.IO.File]::ReadAllText($LogPath, $Utf8)))) {
        $v.copia = ($v.version -match '^[\d.]+$' -and (Test-Path -LiteralPath (Join-Path $Copias "$($v.version).json")))
        $v
    }
}

# ------------------------------------------------------------------ estado para la ventana
function Get-CambiosResumen {
    $c = Read-JsonSafe $CambiosPath
    if (-not $c) { return $null }
    @{ fecha = [string]$c.fecha; version = [string]$c.version; siguiente = [string]$c.siguiente; total = [int]$c.total
       bytes = [int64]$c.bytes; totalBorrados = [int]$c.totalBorrados; archivosModpack = [int]$c.archivosModpack; mods = $c.mods
       juego = [string]$c.juego }
}

function Get-EstadoUi {
    $cfg = Get-AdminCfg
    $local = ($cfg.Mode -eq 'local')
    $configurado = if ($local) { [bool]($cfg.LocalDir -and $cfg.PublicUrl) } else { [bool]($cfg.VpsHost -and $cfg.RemoteDir -and $cfg.PublicUrl) }
    $puerto = if ($local) { Get-PuertoLocal $cfg } else { 0 }
    $servidor = @{ activo = $false; propio = $false; puerto = $puerto }
    if ($local -and $puerto -gt 0) {
        $servidor.activo = (Test-Puerto $puerto)
        $sp = Get-ServePid; $servidor.propio = ($servidor.activo -and $sp -gt 0 -and (Test-Vivo $sp))
    }
    $zip = Get-ProgramaPath $cfg
    $zipInfo = @{ existe = $false; ruta = $zip; kb = 0; fecha = '' }
    if (Test-Path -LiteralPath $zip) {
        $f = Get-Item -LiteralPath $zip
        $zipInfo = @{ existe = $true; ruta = $zip; kb = [math]::Round($f.Length / 1KB); fecha = $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm') }
    }
    $lau = @{ publicado = (Test-Path -LiteralPath $LauDb); fecha = '' }
    if ($lau.publicado) { $lau.fecha = (Get-Item -LiteralPath $LauDb).LastWriteTime.ToString('yyyy-MM-dd HH:mm') }
    $pub = ''
    $pk = [string]$cfg.KeyFile + '.pub'
    if (Test-Path -LiteralPath $pk) { try { $pub = ([System.IO.File]::ReadAllText($pk)).Trim() } catch { } }
    $com = [ordered]@{ servidor = ''; aviso = ''; mantenimiento = $false; normas = ''; discord = ''; web = '' }
    if ($cfg.Comunidad) { foreach ($k in @($com.Keys)) { if ($null -ne $cfg.Comunidad.$k) { $com[$k] = $cfg.Comunidad.$k } } }
    $prueba = $false
    if ($script:PruebaPid -and (Test-Vivo $script:PruebaPid)) { $prueba = $true }
    @{
        modo = [string]$cfg.Mode; configurado = $configurado; otraCopia = [string](Get-OtraCopia); version = [string]$cfg.Version; nombre = [string]$cfg.PackName
        packDir = [string]$cfg.PackDir; packOk = [bool]($cfg.PackDir -and (Test-Path -LiteralPath ([string]$cfg.PackDir)))
        publicUrl = [string]$cfg.PublicUrl
        ajustes = @{ packDir = [string]$cfg.PackDir; vpsHost = [string]$cfg.VpsHost; vpsUser = [string]$cfg.VpsUser; vpsPort = [int]$cfg.VpsPort
                     remoteDir = [string]$cfg.RemoteDir; publicUrl = [string]$cfg.PublicUrl; freesmDir = [string]$cfg.FreesmDir
                     minecraft = [string]$cfg.Minecraft; neoforge = [string]$cfg.NeoForge; ramMB = [int]$cfg.RamMB; copiasMax = [int]$cfg.CopiasMax }
        comunidad = $com; discordAviso = [bool]$cfg.DiscordWebhook; juego = (Get-ServidorJuego ([string]$com.servidor))
        freesmOk = (Test-Path -LiteralPath (Join-Path ([string]$cfg.FreesmDir) 'freesmlauncher.exe'))
        claveExiste = (Test-Path -LiteralPath ([string]$cfg.KeyFile)); clavePublica = $pub
        servidor = $servidor; zip = $zipInfo; launcher = $lau; pruebaAbierta = $prueba
        tarea = (Get-TareaUi); cambios = (Get-CambiosResumen)
    }
}

function Set-Ajustes($c) {
    $nuevo = @{}
    if ($null -ne $c.packDir) {
        $p = ([string]$c.packDir).Trim().Trim('"')
        if (-not $p) { throw 'Indica la carpeta del modpack.' }
        $nuevo.PackDir = $p
    }
    if ($null -ne $c.freesmDir) { $nuevo.FreesmDir = ([string]$c.freesmDir).Trim().Trim('"') }
    foreach ($par in @(@('vpsHost', 'VpsHost'), @('vpsUser', 'VpsUser'), @('remoteDir', 'RemoteDir'))) {
        if ($null -ne $c.($par[0])) { $nuevo[$par[1]] = ([string]$c.($par[0])).Trim() }
    }
    if ($null -ne $c.publicUrl) {
        $u = ([string]$c.publicUrl).Trim().TrimEnd('/')
        if ($u -and $u -notmatch '^https?://[^\s]+$') { throw 'La dirección pública debe empezar por http:// o https://' }
        $nuevo.PublicUrl = $u
    }
    if ($null -ne $c.vpsPort) {
        $n = 0
        if (-not [int]::TryParse([string]$c.vpsPort, [ref]$n) -or $n -lt 1 -or $n -gt 65535) { throw 'El puerto SSH debe ser un número entre 1 y 65535.' }
        $nuevo.VpsPort = $n
    }
    foreach ($par in @(@('minecraft', 'Minecraft'), @('neoforge', 'NeoForge'))) {
        if ($null -eq $c.($par[0])) { continue }
        $v = ([string]$c.($par[0])).Trim()
        if ($v -notmatch '^\d+(\.\d+)+(-[A-Za-z0-9.]+)?$') { throw "La versión de $($par[1]) no es válida. Ejemplo: $(if ($par[1] -eq 'Minecraft') { '1.21.1' } else { '21.1.267' })" }
        $nuevo[$par[1]] = $v
    }
    if ($null -ne $c.ramMB) {
        $n = 0; if (-not [int]::TryParse([string]$c.ramMB, [ref]$n) -or $n -lt 2048 -or $n -gt 32768) { throw 'La memoria recomendada no es válida.' }
        $nuevo.RamMB = $n
    }
    if ($null -ne $c.copiasMax) {
        $n = 0; if (-not [int]::TryParse([string]$c.copiasMax, [ref]$n) -or $n -lt 0 -or $n -gt 50) { throw 'Las versiones guardadas deben ser un número entre 0 y 50.' }
        $nuevo.CopiasMax = $n
    }
    if ($nuevo.ContainsKey('VpsHost') -and $nuevo.VpsHost -notmatch '^[A-Za-z0-9.\-:\[\]]*$') { throw 'La IP o el dominio del VPS no es válido.' }
    if ($nuevo.ContainsKey('VpsUser') -and $nuevo.VpsUser -notmatch '^[A-Za-z0-9_.\-]*$') { throw 'El usuario del VPS no es válido.' }
    if ($nuevo.ContainsKey('RemoteDir') -and $nuevo.RemoteDir -notmatch '^[A-Za-z0-9_./\-]*$') { throw 'La carpeta remota solo puede tener letras, números y / . _ -' }
    Save-AdminCfg $nuevo
}

function Set-Comunidad($c) {
    $o = [ordered]@{}
    foreach ($k in 'servidor', 'aviso', 'normas', 'discord', 'web') { $o[$k] = ([string]$c.$k).Trim() }
    $o.mantenimiento = [bool]$c.mantenimiento
    if ($o.servidor -and -not (Test-DirJuego $o.servidor)) { throw 'La dirección del servidor no es válida. Ejemplo: play.midominio.com o 203.0.113.10:25565' }
    if ($o.discord -and $o.discord -notmatch '^https://[^\s"]+$') { throw 'La invitación de Discord debe empezar por https://' }
    if ($o.web -and $o.web -notmatch '^https?://[^\s"]+$') { throw 'La página web debe empezar por http:// o https://' }
    if ($o.aviso.Length -gt 300) { throw 'El anuncio es demasiado largo (máximo 300 letras).' }
    if ($o.normas.Length -gt 4000) { throw 'Las normas son demasiado largas (máximo 4000 letras).' }
    $n = @{ Comunidad = [pscustomobject]$o }
    if ($null -ne $c.webhook) {
        $w = ([string]$c.webhook).Trim()
        if ($w -and $w -notmatch '^https://([a-z]+\.)?discord(app)?\.com/api/webhooks/\d+/[A-Za-z0-9_\-]+$') { throw 'Ese webhook de Discord no es válido. Debe empezar por https://discord.com/api/webhooks/' }
        $n.DiscordWebhook = $w
    }
    Save-AdminCfg $n
}

# Carpetas de modpacks que ya hay en este PC, para no tener que escribir la ruta.
function Get-Perfiles {
    $bases = @()
    if ($env:APPDATA) { $bases += (Join-Path $env:APPDATA 'ModrinthApp\profiles'), (Join-Path $env:APPDATA 'PrismLauncher\instances') }
    if ($env:USERPROFILE) { $bases += (Join-Path $env:USERPROFILE 'curseforge\minecraft\Instances') }
    foreach ($b in $bases) {
        if (-not (Test-Path -LiteralPath $b)) { continue }
        foreach ($d in Get-ChildItem -LiteralPath $b -Directory) {
            foreach ($p in $d.FullName, (Join-Path $d.FullName '.minecraft'), (Join-Path $d.FullName 'minecraft')) {
                if (Test-Path -LiteralPath (Join-Path $p 'mods')) { @{ nombre = $d.Name; ruta = $p }; break }
            }
        }
    }
}

# Primera vez: si en este PC hay un solo modpack se usa ese; si hay varios, se elige en Ajustes.
# La 1.4.0 proponia una carpeta 'Pugcraft' que nadie habia elegido: si no existe, cuenta como vacia.
function Initialize-PackDir {
    $dir = [string](Get-AdminCfg).PackDir
    $inventada = $env:APPDATA -and $dir -eq (Join-Path $env:APPDATA 'ModrinthApp\profiles\Pugcraft') -and -not (Test-Path -LiteralPath $dir)
    if ($dir -and -not $inventada) { return }
    $p = @(Get-Perfiles)
    $nueva = if ($p.Count -eq 1) { [string]$p[0].ruta } else { '' }
    if ($nueva -ne $dir) { Save-AdminCfg @{ PackDir = $nueva } }
}

# ------------------------------------------------------------------ contrasena
# No se guarda la contrasena: solo su huella PBKDF2-SHA256 con sal aleatoria, en admin-config.json.
# Cada ventana que entra recibe una sesion; sin ella la API solo deja ver si hay que crear o escribir la contrasena.
$script:Sesiones = @{}
$script:Fallos = 0
$IterClave = 210000

function Get-Huella([string]$clave, [byte[]]$sal, [int]$iter) {
    $kdf = New-Object System.Security.Cryptography.Rfc2898DeriveBytes($clave, $sal, $iter, [System.Security.Cryptography.HashAlgorithmName]::SHA256)
    try { $kdf.GetBytes(32) } finally { $kdf.Dispose() }
}

function Get-ClaveGuardada {
    $c = Read-JsonSafe $CfgPath
    if ($c -and $c.Clave -and $c.Clave.hash -and $c.Clave.sal) { return $c.Clave }
    $null
}

function Set-Clave([string]$clave) {
    if ($clave.Length -lt 6) { throw 'La contraseña necesita al menos 6 caracteres.' }
    $sal = New-Object byte[] 16
    (New-Object System.Security.Cryptography.RNGCryptoServiceProvider).GetBytes($sal)
    $h = Get-Huella $clave $sal $IterClave
    Save-AdminCfg @{ Clave = [ordered]@{ tipo = 'pbkdf2-sha256'; iter = $IterClave; sal = [Convert]::ToBase64String($sal); hash = [Convert]::ToBase64String($h) } }
}

function Test-Clave([string]$clave) {
    $g = Get-ClaveGuardada
    if (-not $g) { return $false }
    $h = Get-Huella $clave ([Convert]::FromBase64String([string]$g.sal)) ([int]$g.iter)
    $esperado = [Convert]::FromBase64String([string]$g.hash)
    $dif = $h.Length -bxor $esperado.Length
    for ($i = 0; $i -lt [math]::Min($h.Length, $esperado.Length); $i++) { $dif = $dif -bor ($h[$i] -bxor $esperado[$i]) }
    $dif -eq 0
}

function New-Sesion {
    $s = New-PugToken
    $script:Sesiones[$s] = $true
    $script:Fallos = 0
    @{ ok = $true; sesion = $s }
}

function Invoke-Candado([string]$ruta, $cuerpo, $cabeceras) {
    switch ($ruta) {
        'clave' { return @{ hay = [bool](Get-ClaveGuardada) } }
        'crear-clave' {
            if (Get-ClaveGuardada) { throw 'Ya hay una contraseña. Escríbela para entrar.' }
            $c = [string]$cuerpo.clave
            if ($c -ne [string]$cuerpo.repetir) { throw 'Las dos contraseñas no coinciden.' }
            Set-Clave $c
            return (New-Sesion)
        }
        'entrar' {
            # cada fallo tarda mas en responder, para que no se pueda probar a ciegas
            if (Test-Clave ([string]$cuerpo.clave)) { return (New-Sesion) }
            $script:Fallos++
            Start-Sleep -Milliseconds ([math]::Min(10000, 700 * $script:Fallos))
            throw 'Contraseña incorrecta.'
        }
    }
    $s = $null; if ($cabeceras) { $s = [string]$cabeceras['X-Sesion'] }
    if ($s -and $script:Sesiones.ContainsKey($s)) { return $null }
    @{ bloqueado = $true; error = 'Escribe la contraseña del administrador.' }
}

# Otra carpeta del panel en este PC, ya configurada, cuando esta no lo esta (pasa al descargar otra vez la release).
function Get-OtraCopia {
    if (-not $env:LOCALAPPDATA) { return $null }
    if ([string](Get-AdminCfg).PublicUrl) { return $null }
    $a = Read-JsonSafe (Join-Path $env:LOCALAPPDATA 'Pugcraft\admin.json')
    if (-not $a -or -not $a.ruta) { return $null }
    $otra = [string]$a.ruta
    if ([System.IO.Path]::GetFullPath($otra).TrimEnd('\') -eq [System.IO.Path]::GetFullPath($Tool).TrimEnd('\')) { return $null }
    $c = Read-JsonSafe (Join-Path $otra 'admin-config.json')
    if ($c -and [string]$c.PublicUrl -and (Test-Path -LiteralPath (Join-Path $otra 'panel.ps1'))) { return $otra }
    $null
}

function Test-Conexion {
    $cfg = Get-AdminCfg
    $url = ([string]$cfg.PublicUrl).TrimEnd('/')
    if (-not $url) { throw 'Falta la dirección pública del servidor.' }
    $r = @{ ok = $false; version = ''; launcher = $false; ms = 0; error = '' }
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $wc = New-Object System.Net.WebClient
        $wc.Encoding = $Utf8
        $txt = $wc.DownloadString("$url/pack.toml?_=$([DateTime]::UtcNow.Ticks)")
        if ($txt -match '(?m)^version\s*=\s*"([^"]+)"') { $r.version = $Matches[1] }
        $r.ok = $true
    } catch { $r.error = 'No se pudo leer ' + $url + '/pack.toml. ' + $_.Exception.Message }
    if ($r.ok) {
        try { [void]$wc.DownloadString("$url/launcher/herramientas.json?_=$([DateTime]::UtcNow.Ticks)"); $r.launcher = $true } catch { }
    }
    $r.ms = [int]$sw.ElapsedMilliseconds
    $r
}

function Open-Carpeta([string]$ruta, [bool]$seleccionar = $false) {
    if (-not $IsWin) { return }
    if ($seleccionar -and (Test-Path -LiteralPath $ruta -PathType Leaf)) { Start-Process -FilePath 'explorer.exe' -ArgumentList "/select,`"$ruta`"" }
    elseif (Test-Path -LiteralPath $ruta) { Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$ruta`"" }
    else { throw 'Esa carpeta todavía no existe.' }
}

# ------------------------------------------------------------------ API de la ventana
$Api = {
    param($metodo, $ruta, $cuerpo, $query, $cabeceras)
    if ($ruta -ne 'latido' -and $ruta -ne 'salir') {
        $bloqueo = Invoke-Candado $ruta $cuerpo $cabeceras
        if ($null -ne $bloqueo) { return $bloqueo }
    }
    switch ($ruta) {
        'cambiar-clave' {
            if (-not (Test-Clave ([string]$cuerpo.actual))) { Start-Sleep -Milliseconds 700; throw 'La contraseña actual no es correcta.' }
            if ([string]$cuerpo.nueva -ne [string]$cuerpo.repetir) { throw 'Las dos contraseñas nuevas no coinciden.' }
            Set-Clave ([string]$cuerpo.nueva)
            return @{ ok = $true }
        }
        'estado'   { return (Get-EstadoUi) }
        'latido'   { $script:Latido = Get-Date; return @{ ok = $true } }
        'historial' { return @{ versiones = @(Get-Historial) } }
        'cambios'  {
            $c = Read-JsonSafe $CambiosPath
            if (-not $c) { return @{ cambiados = @(); borrados = @() } }
            return @{ cambiados = @($c.cambiados); borrados = @($c.borrados) }
        }
        'escanear' { Start-Admin 'cambios'; return (Get-EstadoUi) }
        'publicar' {
            $msg = if ($cuerpo -and $cuerpo.mensaje) { ([string]$cuerpo.mensaje).Trim() } else { '' }
            if ($msg.Length -lt 3) { throw 'Escribe qué cambió en esta versión.' }
            $ver = if ($cuerpo -and $cuerpo.version) { ([string]$cuerpo.version).Trim() } else { '' }
            if ($ver -and $ver -notmatch '^\d+(\.\d+){1,3}$') { throw 'El número de versión solo puede tener números separados por puntos, por ejemplo 1.2.0' }
            $cfg = Get-AdminCfg
            $ok = if ($cfg.Mode -eq 'local') { [bool]($cfg.LocalDir -and $cfg.PublicUrl) } else { [bool]($cfg.VpsHost -and $cfg.RemoteDir -and $cfg.PublicUrl) }
            if (-not $ok) { throw 'Primero elige dónde se publica (Ajustes).' }
            Write-JsonAtomic (Join-Path $Estado 'peticion.json') ([ordered]@{ mensaje = $msg; version = $ver })
            Start-Admin 'publicar'
            return (Get-EstadoUi)
        }
        'restaurar' {
            $ver = [string]$cuerpo.version
            if ($ver -notmatch '^\d+(\.\d+){1,3}$') { throw 'Versión no válida.' }
            Write-JsonAtomic (Join-Path $Estado 'peticion.json') ([ordered]@{ mensaje = ''; version = ''; restaurar = $ver })
            Start-Admin 'restaurar'
            return (Get-EstadoUi)
        }
        'comunidad' { Set-Comunidad $cuerpo; Start-Admin 'comunidad'; return (Get-EstadoUi) }
        'perfiles' { return @{ perfiles = @(Get-Perfiles) } }
        'launcher' { Start-Admin 'launcher'; return (Get-EstadoUi) }
        'launcher-forzar' { Start-Admin 'launcher' '-Forzar'; return (Get-EstadoUi) }
        'jugadores-zip' { Start-Admin 'jugadores'; return (Get-EstadoUi) }
        'resubir' { Start-Admin 'resubir'; return (Get-EstadoUi) }
        'config'   { Set-Ajustes $cuerpo; return (Get-EstadoUi) }
        'modo' {
            $m = [string]$cuerpo.modo
            if ($m -eq 'local') { Start-Admin 'local' }
            elseif ($m -eq 'vps') {
                if ($cuerpo.PSObject.Properties.Name -contains 'vpsHost') { Set-Ajustes $cuerpo }
                $c = Get-AdminCfg
                if (-not $c.VpsHost -or -not $c.RemoteDir -or -not $c.PublicUrl) { throw 'Completa la IP, la carpeta remota y la dirección pública del servidor.' }
                Start-Admin 'configurar'
            } else { throw 'Modo no válido.' }
            return (Get-EstadoUi)
        }
        'servidor' {
            if ([string]$cuerpo.accion -eq 'encender') { Start-ServidorLocal } else { Stop-ServidorLocal }
            return (Get-EstadoUi)
        }
        'probar-conexion' { return (Test-Conexion) }
        'probar' {
            if ($script:PruebaPid -and (Test-Vivo $script:PruebaPid)) { return @{ ok = $true; yaAbierto = $true } }
            $cfg = Get-AdminCfg
            if (-not $cfg.PublicUrl) { throw 'Primero elige dónde se publica (Ajustes).' }
            if ($cfg.Mode -eq 'local') { Start-ServidorLocal }
            $datos = Get-DatosPrueba
            New-Item -ItemType Directory -Force -Path $datos | Out-Null
            $cp = Join-Path $datos 'config.json'
            if (-not (Test-Path -LiteralPath $cp)) {
                Write-JsonAtomic $cp ([ordered]@{ nombre = ''; tipo = 'offline'; ramMB = 6144; acceso = $true })
            }
            $launcher = Join-Path $App 'launcher.ps1'
            $opc = if ($IsWin) { '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden' } else { '-NoProfile' }
            $sp = @{ FilePath = $PSExe; ArgumentList = "$opc -File `"$launcher`" -Servidor `"$($cfg.PublicUrl)`" -Datos `"$datos`""; PassThru = $true }
            if ($IsWin) { $sp.WindowStyle = 'Hidden' }
            $p = Start-Process @sp
            $script:PruebaPid = $p.Id
            return @{ ok = $true }
        }
        'usar-otra' {
            $otra = Get-OtraCopia
            if (-not $otra) { throw 'No hay otra carpeta configurada.' }
            $exe = Join-Path (Split-Path -Parent $otra) 'Administrador.exe'
            if (Test-Path -LiteralPath $exe) { Start-Process -FilePath $exe | Out-Null }
            else { Start-Process -FilePath $PSExe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$(Join-Path $otra 'panel.ps1')`"" -WindowStyle Hidden | Out-Null }
            $script:PugStop = $true
            return @{ ok = $true }
        }
        'abrir' {
            $cfg = Get-AdminCfg
            switch ([string]$cuerpo.que) {
                'zip'     { Open-Carpeta (Get-ProgramaPath $cfg) $true }
                'modpack' { Open-Carpeta ([string]$cfg.PackDir) }
                'admin'   { Open-Carpeta $Tool }
                'prueba'  { Open-Carpeta (Get-DatosPrueba) }
                default   { throw 'No sé abrir eso.' }
            }
            return @{ ok = $true }
        }
        'salir' { $script:PugStop = $true; return @{ ok = $true } }
        default { throw "Ruta desconocida: $ruta" }
    }
}

# ------------------------------------------------------------------ arranque
$mutex = $null
if (-not $SinVentana) {
    $mutex = New-Object System.Threading.Mutex($false, 'Local\PugcraftAdminPanel')
    $tengo = $false
    try { $tengo = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $tengo = $true }
    if (-not $tengo) {
        # ya esta abierto (por ejemplo dentro del launcher): se muestra ese mismo panel
        $p = Read-JsonSafe $PanelJson
        if (-not $Incrustado -and $p -and $p.url -and (Test-Vivo ([int]$p.pid))) { [void](Open-Ventana ([string]$p.url) 1180 780 (Join-Path $Estado 'ventana')) }
        exit 0
    }
    # el launcher de jugadores de este PC busca aqui el panel para ofrecer el boton Administrar
    if ($env:LOCALAPPDATA) {
        # una copia recien descargada y sin configurar no le quita el sitio a la que ya funciona
        try { if (-not (Get-OtraCopia)) { Write-JsonAtomic (Join-Path $env:LOCALAPPDATA 'Pugcraft\admin.json') @{ ruta = $Tool } } } catch { }
    }
}
try {
    try { Initialize-PackDir } catch { }
    $token = New-PugToken
    $srv = New-PugListener $PuertoBase
    $url = "http://127.0.0.1:$($srv.Port)/"
    if ($SinVentana) { Write-Host "URL=$url TOKEN=$token" }
    $ventana = $null; $abierta = Get-Date
    if (-not $SinVentana) { Write-JsonAtomic $PanelJson @{ pid = $PID; url = $url } }
    if (-not $SinVentana -and -not $Incrustado) { $ventana = Open-Ventana $url 1180 780 (Join-Path $Estado 'ventana') }
    $tick = {
        if ($SinVentana) { return }
        $seg = ((Get-Date) - $abierta).TotalSeconds
        $viva = ($ventana -and -not $ventana.HasExited)
        if ($ventana -and $ventana.HasExited -and $seg -gt 8) { $script:PugStop = $true; return }
        if (-not $viva -and ((Get-Date) - $script:Latido).TotalSeconds -gt 60 -and $seg -gt 60) { $script:PugStop = $true }
    }
    try {
        Start-PugLoop -Srv $srv -UiDir (Join-Path $App 'ui') -Inicio (Join-Path $Tool 'panel.html') -Api $Api -Token $token -OnTick $tick
    } finally {
        try { $srv.Listener.Stop() } catch { }
        $p = Read-JsonSafe $PanelJson
        if ($p -and [int]$p.pid -eq $PID) { Remove-Item -LiteralPath $PanelJson -Force -ErrorAction SilentlyContinue }
    }
} catch {
    $msg = $_.Exception.Message
    try { [System.IO.File]::AppendAllText((Join-Path $Estado 'panel-error.txt'), ("{0:yyyy-MM-dd HH:mm:ss}  {1}`r`n" -f (Get-Date), $msg), $Utf8) } catch { }
    if ($IsWin -and -not $SinVentana -and -not $Incrustado) {
        try {
            Add-Type -AssemblyName System.Windows.Forms
            [void][System.Windows.Forms.MessageBox]::Show("No se pudo abrir el panel.`r`n`r`n$msg", 'Pugcraft - administrador', 'OK', 'Error')
        } catch { }
    } else { throw }
} finally {
    if ($mutex) { try { $mutex.ReleaseMutex() } catch { } }
}
