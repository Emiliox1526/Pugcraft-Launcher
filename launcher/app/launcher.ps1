# launcher.ps1 - ventana de Pugcraft para jugadores.
# Levanta un servidor local en 127.0.0.1, abre la ventana y atiende sus peticiones.
# La instalacion, la actualizacion y el arranque del juego los hace trabajador.ps1.
param(
    [string]$Servidor = '',
    [string]$Datos = '',
    [switch]$SinVentana,
    [int]$PuertoBase = 47800,
    [switch]$Prueba,
    [string]$JavaPrueba = ''
)
$ErrorActionPreference = 'Stop'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }
$App  = $PSScriptRoot
$Raiz = Split-Path -Parent $App
. (Join-Path $App 'servidor.ps1')
$Utf8  = New-Object System.Text.UTF8Encoding $false
$IsWin = ($env:OS -eq 'Windows_NT')
$PSExe = (Get-Process -Id $PID).Path

if (-not $Servidor) {
    $sj = Join-Path $Raiz 'servidor.json'
    if (Test-Path -LiteralPath $sj) { $Servidor = [string]((Get-Content -LiteralPath $sj -Raw -Encoding UTF8 | ConvertFrom-Json).url) }
}
if (-not $Servidor) { throw 'Falta la direccion del servidor (servidor.json).' }
$Servidor = $Servidor.TrimEnd('/')
# una instalacion hecha con el nombre anterior (SpicedCider) sigue en su carpeta hasta que se abra Pugcraft.exe
$viejo = Join-Path $env:LOCALAPPDATA 'SpicedCider'
$DatosPropios = -not $Datos     # instalacion normal de este PC (no la de prueba del panel)
if (-not $Datos) { $Datos = if ((Split-Path -Parent $Raiz) -eq $viejo) { $viejo } else { Join-Path $env:LOCALAPPDATA 'Pugcraft' } }

$EstadoDir     = Join-Path $Datos 'estado'
$TrabajoPath   = Join-Path $EstadoDir 'trabajo.json'
$InstaladoPath = Join-Path $Datos 'instalado.json'
$ConfigPath    = Join-Path $Datos 'config.json'
$FreesmDir     = Join-Path $Datos 'freesm'
$Mc            = Join-Path (Join-Path (Join-Path $FreesmDir 'instances') (Get-InstId $FreesmDir)) '.minecraft'
New-Item -ItemType Directory -Force -Path $EstadoDir | Out-Null

# ------------------------------------------------------------------ configuracion del jugador
$script:RamTotalMB = 0
try { $script:RamTotalMB = [int]((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1MB) } catch { }

# La memoria que recomienda el administrador, sin pasar de la mitad de la del PC.
function Get-RamSugerida {
    $r = 6144
    if ($script:Comunidad -and [int]$script:Comunidad.ramMB -ge 2048) { $r = [int]$script:Comunidad.ramMB }
    if ($script:RamTotalMB -gt 0) { $r = [math]::Min($r, [math]::Max(4096, [int][math]::Floor($script:RamTotalMB / 2048 + 0.3) * 1024)) }
    $r
}
function Get-Cfg {
    $c = Read-JsonSafe $ConfigPath
    $r = [ordered]@{ nombre = ''; tipo = 'offline'; ramMB = (Get-RamSugerida); acceso = $false; directo = $false }
    if ($c) { foreach ($k in @($r.Keys)) { if ($c.PSObject.Properties.Name -contains $k) { $r[$k] = $c.$k } } }
    [pscustomobject]$r
}
function Save-Cfg($c) { Write-JsonAtomic $ConfigPath $c }

# ------------------------------------------------------------------ datos del servidor (en segundo plano)
$script:Tareas = @{ pack = $null; log = $null; com = $null }
$ComunidadPath = Join-Path $EstadoDir 'comunidad.json'
$script:Comunidad = Read-JsonSafe $ComunidadPath
$script:Remoto = $null; $script:Novedades = @(); $script:ServidorOk = $null; $script:RemotoT0 = [datetime]::MinValue

function Start-Descarga([string]$ruta) {
    $wc = New-Object System.Net.WebClient
    $wc.Encoding = [System.Text.Encoding]::UTF8
    $wc.Headers.Add('User-Agent', 'Pugcraft-Launcher')
    $script:Clientes[$ruta] = @{ wc = $wc; t0 = Get-Date }
    $wc.DownloadStringTaskAsync([uri]("$Servidor/$ruta" + '?_=' + [DateTime]::UtcNow.Ticks))
}
$script:Clientes = @{}

# Servidor de prueba del administrador (modo local, 127.0.0.1): si el launcher lo usa y esta apagado,
# lo enciende el mismo, asi lo que se publica en el panel llega al launcher sin abrir el panel antes.
$script:PuertoLocal = 0
if ($Servidor -match '^http://127\.0\.0\.1:(\d+)(/|$)') { $script:PuertoLocal = [int]$Matches[1] }
$script:EncendidoT0 = [datetime]::MinValue

function Test-PuertoLocal([int]$p) {
    $c = New-Object System.Net.Sockets.TcpClient
    try { $ar = $c.BeginConnect('127.0.0.1', $p, $null, $null); return ($ar.AsyncWaitHandle.WaitOne(300) -and $c.Connected) }
    catch { return $false } finally { try { $c.Close() } catch { } }
}

function Start-ServidorPrueba {
    # modo local con una direccion publica delante (p. ej. Tailscale Funnel): el servidor de 127.0.0.1:8080 tambien hace falta
    if ($script:PuertoLocal -eq 0 -and -not $script:MiradoModo) {
        $script:MiradoModo = $true
        $ad = Get-AdminRuta
        if ($ad) { $ac = Read-JsonSafe (Join-Path $ad 'admin-config.json'); if ($ac -and $ac.Mode -eq 'local') { $script:PuertoLocal = 8080 } }
    }
    if ($script:PuertoLocal -le 0 -or ((Get-Date) - $script:EncendidoT0).TotalSeconds -lt 20) { return }
    $script:EncendidoT0 = Get-Date
    $dir = Get-AdminRuta
    if (-not $dir) { return }
    if (Test-PuertoLocal $script:PuertoLocal) {
        # encendido pero sin el modpack: es el servidor de otra copia del panel (otra carpeta descargada)
        $patron = 'admin\.ps1"? servir -Puerto ' + $script:PuertoLocal + '\b'
        $mio = [System.IO.Path]::GetFullPath((Join-Path $dir 'admin.ps1'))
        $otros = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -match $patron -and $_.CommandLine -notlike "*$mio*" })
        if (-not $otros.Count) { return }
        foreach ($o in $otros) { Stop-Process -Id $o.ProcessId -Force -ErrorAction SilentlyContinue }
        for ($i = 0; $i -lt 12 -and (Test-PuertoLocal $script:PuertoLocal); $i++) { Start-Sleep -Milliseconds 250 }
    }
    $opc = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden'
    try {
        $p = Start-Process -FilePath $PSExe -ArgumentList "$opc -File `"$(Join-Path $dir 'admin.ps1')`" servir -Puerto $($script:PuertoLocal)" -WindowStyle Hidden -PassThru
        # el panel lo reconoce como suyo y puede apagarlo
        [System.IO.File]::WriteAllText((Join-Path $dir 'estado\serve.pid'), [string]$p.Id, (New-Object System.Text.UTF8Encoding $false))
        for ($i = 0; $i -lt 20 -and -not (Test-PuertoLocal $script:PuertoLocal); $i++) { Start-Sleep -Milliseconds 250 }
    } catch { }
}

function Update-Remoto {
    foreach ($k in @('pack', 'log', 'com')) {
        $t = $script:Tareas[$k]
        # WebClient no tiene limite de espera: una descarga colgada (red caida al encender el PC, el tunel
        # reconectando...) dejaba el launcher en "sin conexion" hasta cerrarlo. A los 20 s se da por fallida.
        $ruta = @{ pack = 'pack.toml'; log = 'changelog.txt'; com = 'comunidad.json' }[$k]
        if ($t -and -not $t.IsCompleted -and $script:Clientes[$ruta] -and ((Get-Date) - $script:Clientes[$ruta].t0).TotalSeconds -gt 20) {
            try { $script:Clientes[$ruta].wc.CancelAsync() } catch { }
            $script:Tareas[$k] = $null
            if ($k -eq 'pack') { $script:ServidorOk = $false }
            continue
        }
        if ($t -and $t.IsCompleted) {
            $ok = (-not $t.IsFaulted) -and (-not $t.IsCanceled)
            if ($k -eq 'pack') {
                $script:ServidorOk = $ok
                if ($ok) {
                    $r = @{ version = ''; minecraft = ''; neoforge = '' }
                    $txt = [string]$t.Result
                    if ($txt -match '(?m)^version\s*=\s*"([^"]+)"') { $r.version = $Matches[1] }
                    if ($txt -match '(?m)^minecraft\s*=\s*"([^"]+)"') { $r.minecraft = $Matches[1] }
                    $script:Remoto = $r
                }
            } elseif ($ok -and $k -eq 'log') { $script:Novedades = ConvertFrom-Changelog ([string]$t.Result) 15 }
            elseif ($ok) {
                try { $script:Comunidad = [string]$t.Result | ConvertFrom-Json; Write-JsonAtomic $ComunidadPath $script:Comunidad } catch { }
            }
            $script:Tareas[$k] = $null
        }
    }
    $libre = (-not $script:Tareas.pack) -and (-not $script:Tareas.log) -and (-not $script:Tareas.com)
    # con el servidor de prueba en este PC se mira cada pocos segundos: asi se ve al momento lo que publicas
    $cada = if ($script:PuertoLocal -gt 0) { 4 } elseif ($script:ServidorOk -eq $false) { 15 } else { 60 }
    if ($libre -and $script:ServidorOk -eq $false) { Start-ServidorPrueba }
    if ($libre -and (((Get-Date) - $script:RemotoT0).TotalSeconds -gt $cada)) {
        $script:RemotoT0 = Get-Date
        try { $script:Tareas.pack = Start-Descarga 'pack.toml'; $script:Tareas.log = Start-Descarga 'changelog.txt'; $script:Tareas.com = Start-Descarga 'comunidad.json' }
        catch { $script:ServidorOk = $false }
    }
}

# ------------------------------------------------------------------ procesos
function Test-Freesm {
    if ($Prueba) { return $true }
    $exe = (Join-Path $FreesmDir 'freesmlauncher.exe')
    foreach ($p in @(Get-Process -Name 'freesmlauncher' -ErrorAction SilentlyContinue)) {
        try { if ($p.Path -eq $exe) { return $true } } catch { }
    }
    $false
}

function Stop-Arbol($id) {
    if (-not $id) { return }
    if ($IsWin) { & taskkill.exe /PID $id /T /F 2>&1 | Out-Null }
    else { Stop-Process -Id ([int]$id) -Force -ErrorAction SilentlyContinue }
}

function Start-Trabajo([bool]$reparar, [bool]$sinActualizar) {
    $cfg = Get-Cfg
    $opc = if ($IsWin) { '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden' } else { '-NoProfile' }
    $a = "$opc -File `"$App$([System.IO.Path]::DirectorySeparatorChar)trabajador.ps1`" -Servidor `"$Servidor`" -Datos `"$Datos`" -Nombre `"$($cfg.nombre)`" -Tipo $($cfg.tipo) -RamMB $($cfg.ramMB)"
    $dirJuego = [string](Get-Com 'servidor')
    if (Test-DirJuego $dirJuego) {
        $a += " -Lista `"$dirJuego`""   # el servidor queda en la lista de Multijugador
        if ($cfg.directo) { $a += ' -Directo' }
    }
    if ($reparar) { $a += ' -Reparar' }
    if ($sinActualizar) { $a += ' -SinActualizar' }
    if ($Prueba) { $a += ' -Prueba' }
    if ($JavaPrueba) { $a += " -JavaPrueba `"$JavaPrueba`"" }
    Write-JsonAtomic $TrabajoPath ([ordered]@{ fase = 'preparando'; texto = 'Empezando'; pct = 0; detalle = ''; error = ''
        pid = $PID; t = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() })
    $sp = @{ FilePath = $PSExe; ArgumentList = $a; PassThru = $true }
    if ($IsWin) { $sp.WindowStyle = 'Hidden' }
    [void](Start-Process @sp)
}

# ------------------------------------------------------------------ comunidad e informe
function Get-Com([string]$k) { if ($script:Comunidad) { $script:Comunidad.$k } }

function Get-ComunidadUi {
    $dir = [string](Get-Com 'servidor')
    @{
        servidor = $dir; estado = (Get-ServidorJuego $dir)
        aviso = [string](Get-Com 'aviso'); mantenimiento = [bool](Get-Com 'mantenimiento'); normas = [string](Get-Com 'normas')
        discord = ([string](Get-Com 'discord') -match '^https://'); web = ([string](Get-Com 'web') -match '^https?://')
    }
}

# La lista de mods llega con los datos del servidor; si falta, se usan los archivos instalados.
function Get-ModsUi {
    $l = @(Get-Com 'mods' | Where-Object { $_ -and $_.n })
    if ($l.Count -eq 0) {
        $l = @(Get-ChildItem -LiteralPath (Join-Path $Mc 'mods') -Filter *.jar -ErrorAction SilentlyContinue | ForEach-Object { @{ n = $_.BaseName; v = '' } })
    }
    @{ mods = @($l) }
}

function Get-CapturasUi {
    $l = @(Get-ChildItem -LiteralPath (Join-Path $Mc 'screenshots') -Filter *.png -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 60)
    @{ capturas = @($l | ForEach-Object { @{ n = $_.Name; f = $_.LastWriteTime.ToString('yyyy-MM-dd HH:mm') } }) }
}

# Miniatura de una captura, dentro de la respuesta (asi no se sirve ninguna carpeta del juego).
function Get-Miniatura([string]$f) {
    Add-Type -AssemblyName System.Drawing
    $img = [System.Drawing.Image]::FromFile($f)
    try {
        $an = 420; $al = [math]::Max(1, [int]($img.Height * $an / $img.Width))
        $bm = New-Object System.Drawing.Bitmap $an, $al
        $g = [System.Drawing.Graphics]::FromImage($bm); $ms = New-Object System.IO.MemoryStream
        try {
            $g.DrawImage($img, 0, 0, $an, $al); $bm.Save($ms, [System.Drawing.Imaging.ImageFormat]::Jpeg)
            'data:image/jpeg;base64,' + [Convert]::ToBase64String($ms.ToArray())
        } finally { $g.Dispose(); $bm.Dispose(); $ms.Dispose() }
    } finally { $img.Dispose() }
}

# Junta en un texto lo necesario para ayudar a un jugador, sin su usuario de Windows ni la direccion secreta.
function New-Informe {
    $cfg = Get-Cfg; $ins = Read-JsonSafe $InstaladoPath
    $b = New-Object System.Collections.Generic.List[string]
    $b.Add("INFORME DE PUGCRAFT  $(Get-Date -Format 'yyyy-MM-dd HH:mm')")
    $b.Add("Jugador: $($cfg.nombre) ($($cfg.tipo))   Memoria: $($cfg.ramMB) MB de $($script:RamTotalMB) MB")
    $b.Add("Windows: $([Environment]::OSVersion.VersionString)   Modpack instalado: $(if ($ins) { $ins.version } else { 'ninguno' })   Publicado: $(if ($script:Remoto) { $script:Remoto.version } else { 'sin conexion' })")
    $fallo = Get-ChildItem -LiteralPath (Join-Path $Mc 'crash-reports') -Filter *.txt -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    $partes = @(, @('Launcher', (Join-Path $Datos 'registro.txt'), 60, $false))
    if ($fallo) { $partes += , @("Ultimo cierre inesperado ($($fallo.Name))", $fallo.FullName, 120, $true) }
    $partes += , @('Motor del juego (Freesm)', (Join-Path $FreesmDir 'logs\FreesmLauncher-0.log'), 80, $false)
    $partes += , @('Minecraft', (Join-Path $Mc 'logs\latest.log'), 200, $false)
    foreach ($p in $partes) {
        $b.Add(''); $b.Add("===== $($p[0])")
        if (-not (Test-Path -LiteralPath $p[1])) { $b.Add('(no hay registro)'); continue }
        $l = if ($p[3]) { @(Get-Content -LiteralPath $p[1] -TotalCount $p[2] -Encoding UTF8) } else { @(Get-Content -LiteralPath $p[1] -Tail $p[2] -Encoding UTF8) }
        foreach ($x in $l) { $b.Add([string]$x) }
    }
    $t = ($b -join "`r`n").Replace($Servidor, '<servidor>')
    foreach ($par in @(@($env:USERPROFILE, '<carpeta de usuario>'), @($env:USERNAME, '<usuario>'))) {
        if ($par[0]) { $t = [regex]::Replace($t, [regex]::Escape($par[0]).Replace('\\', '[\\/]+'), $par[1], 'IgnoreCase') }
    }
    $t = [regex]::Replace($t, '(?i)(access_?token["'':=,\s]+)[^\s,"'']+', '$1<oculto>')
    $f = Join-Path $Datos 'informe.txt'
    [System.IO.File]::WriteAllText($f, $t, (New-Object System.Text.UTF8Encoding $true))
    $f
}

# ------------------------------------------------------------------ estado para la ventana
function Get-EstadoUi {
    Update-Remoto
    $cfg = Get-Cfg
    $t = Read-JsonSafe $TrabajoPath
    $ins = Read-JsonSafe $InstaladoPath
    $fase = 'inactivo'; $texto = ''; $pct = -1; $detalle = ''; $err = ''
    if ($t) {
        $fase = [string]$t.fase; $texto = [string]$t.texto; $pct = $t.pct; $detalle = [string]$t.detalle; $err = [string]$t.error
        if ($fase -eq 'preparando' -and -not (Test-Vivo $t.pid)) { $fase = 'error'; $texto = 'Algo salió mal'; $err = 'El proceso se detuvo antes de terminar. Vuelve a pulsar Jugar.' }
        elseif ($fase -eq 'jugando' -and -not (Test-Freesm)) { $fase = 'inactivo'; $texto = ''; $detalle = '' }
        elseif ($fase -eq 'listo') { $fase = 'inactivo' }
    }
    $vl = $null; if ($ins) { $vl = [string]$ins.version }
    $vr = $null; if ($script:Remoto) { $vr = [string]$script:Remoto.version }
    @{
        fase = $fase; texto = $texto; pct = $pct; detalle = $detalle; error = $err
        nombre = [string]$cfg.nombre; tipo = [string]$cfg.tipo; ramMB = [int]$cfg.ramMB
        primeraVez = (([string]$cfg.nombre -eq '') -and ([string]$cfg.tipo -eq 'offline'))
        instalado = [bool]$ins; versionLocal = $vl; versionRemota = $vr
        minecraft = $(if ($script:Remoto) { $script:Remoto.minecraft } else { '' }); servidorOk = $script:ServidorOk; novedades = @($script:Novedades)
        entrar = [bool]$cfg.directo; ramTotalMB = $script:RamTotalMB; ramSugerida = (Get-RamSugerida); comunidad = (Get-ComunidadUi)
        premiumListo = (Test-Path -LiteralPath (Join-Path $FreesmDir 'freesmlauncher.exe')); admin = [bool](Get-AdminDir)
    }
}

# ------------------------------------------------------------------ area de administrador
# Solo aparece en el PC del administrador: el panel deja su carpeta en %LOCALAPPDATA%\Pugcraft\admin.json.
# El launcher no comprueba la contrasena: la pide el propio panel, que es quien guarda su huella.
function Get-AdminRuta {
    if (-not $env:LOCALAPPDATA) { return $null }
    $a = Read-JsonSafe (Join-Path $env:LOCALAPPDATA 'Pugcraft\admin.json')
    if ($a -and $a.ruta -and (Test-Path -LiteralPath (Join-Path ([string]$a.ruta) 'panel.ps1'))) { return [string]$a.ruta }
    $null
}

function Get-AdminDir {
    if ($Prueba -or -not $DatosPropios) { return $null }
    Get-AdminRuta
}

function Open-Admin {
    $dir = Get-AdminDir
    if (-not $dir) { throw 'El panel de administrador no está en este PC.' }
    $pj = Join-Path $dir 'estado\panel.json'
    $p = Read-JsonSafe $pj
    if (-not ($p -and $p.url -and (Test-Vivo ([int]$p.pid)))) {
        $opc = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden'
        [void](Start-Process -FilePath $PSExe -ArgumentList "$opc -File `"$(Join-Path $dir 'panel.ps1')`" -Incrustado" -WindowStyle Hidden -PassThru)
        $p = $null
        for ($i = 0; $i -lt 60 -and -not $p; $i++) {
            Start-Sleep -Milliseconds 250
            $x = Read-JsonSafe $pj
            if ($x -and $x.url -and (Test-Vivo ([int]$x.pid))) { $p = $x }
        }
        if (-not $p) { throw 'No se pudo abrir el panel de administrador.' }
    }
    @{ url = ([string]$p.url) + '?volver=' + [uri]::EscapeDataString($url) }
}

function Set-Config($c) {
    $cfg = Get-Cfg
    $tipo = if ($c.tipo) { [string]$c.tipo } else { [string]$cfg.tipo }
    if ($tipo -ne 'offline' -and $tipo -ne 'premium') { throw 'Tipo de cuenta no valido.' }
    $nombre = if ($null -ne $c.nombre) { ([string]$c.nombre).Trim() } else { [string]$cfg.nombre }
    if ($tipo -eq 'offline' -and $nombre -notmatch '^[A-Za-z0-9_]{3,16}$') {
        throw 'El nombre debe tener de 3 a 16 letras, números o guion bajo (_), sin espacios.'
    }
    $ram = if ($c.ramMB) { [int]$c.ramMB } else { [int]$cfg.ramMB }
    if ($ram -lt 2048 -or $ram -gt 32768) { throw 'Memoria no valida.' }
    $cfg.nombre = $nombre; $cfg.tipo = $tipo; $cfg.ramMB = $ram
    if ($null -ne $c.entrar) { $cfg.directo = [bool]$c.entrar }
    Save-Cfg $cfg
}

# ------------------------------------------------------------------ API de la ventana
$script:Latido = Get-Date
$Api = {
    param($metodo, $ruta, $cuerpo, $query)
    switch ($ruta) {
        'estado' { return (Get-EstadoUi) }
        'latido' { $script:Latido = Get-Date; return @{ ok = $true } }
        'config' { Set-Config $cuerpo; return (Get-EstadoUi) }
        'admin' { return (Open-Admin) }
        'jugar' {
            $t = Read-JsonSafe $TrabajoPath
            if ($t -and $t.fase -eq 'preparando' -and (Test-Vivo $t.pid)) { return (Get-EstadoUi) }
            if ($t -and $t.fase -eq 'jugando' -and (Test-Freesm)) { return (Get-EstadoUi) }
            $cfg = Get-Cfg
            if ($cfg.tipo -eq 'offline' -and $cfg.nombre -notmatch '^[A-Za-z0-9_]{3,16}$') { throw 'Escribe tu nombre de jugador antes de jugar.' }
            if (Get-Com 'mantenimiento') { throw 'El servidor está en mantenimiento. Vuelve a intentarlo más tarde.' }
            $sin = [bool]($cuerpo -and $cuerpo.sinActualizar)
            Start-Trabajo $false $sin
            return (Get-EstadoUi)
        }
        'reparar' {
            if (Get-Com 'mantenimiento') { throw 'El servidor está en mantenimiento. Vuelve a intentarlo más tarde.' }
            $t = Read-JsonSafe $TrabajoPath
            if ($t -and $t.fase -eq 'preparando' -and (Test-Vivo $t.pid)) { return (Get-EstadoUi) }
            Start-Trabajo $true $false
            return (Get-EstadoUi)
        }
        'cancelar' {
            $t = Read-JsonSafe $TrabajoPath
            if ($t -and $t.fase -eq 'preparando' -and $t.pid -ne $PID) { Stop-Arbol $t.pid }
            Remove-Item -LiteralPath $TrabajoPath -Force -ErrorAction SilentlyContinue
            return (Get-EstadoUi)
        }
        'carpeta' {
            $d = if (Test-Path -LiteralPath $Mc) { $Mc } else { $Datos }
            if ($cuerpo -and $cuerpo.que -eq 'capturas') {
                $d = Join-Path $Mc 'screenshots'
                if (-not (Test-Path -LiteralPath $d)) { throw 'Todavía no tienes capturas. En el juego se hacen con F2.' }
            }
            if ($IsWin) { Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$d`"" }
            return @{ ok = $true }
        }
        'freesm' {
            $exe = Join-Path $FreesmDir 'freesmlauncher.exe'
            if (-not (Test-Path -LiteralPath $exe)) { throw 'Primero pulsa Jugar una vez para instalar el motor del juego.' }
            [void](Start-Process -FilePath $exe -ArgumentList "-d `"$FreesmDir`"" -WorkingDirectory $FreesmDir -PassThru)
            return @{ ok = $true }
        }
        'enlace' {
            $k = [string]$cuerpo.que
            if (@('discord', 'web') -notcontains $k) { throw 'Enlace desconocido.' }
            $u = [string](Get-Com $k)
            if ($u -notmatch '^https?://[^\s"]+$') { throw 'Ese enlace no está disponible.' }
            if ($IsWin -and -not $Prueba) { Start-Process $u }
            return @{ ok = $true }
        }
        'mods' { return (Get-ModsUi) }
        'capturas' { return (Get-CapturasUi) }
        'captura' {
            $n = [string]$cuerpo.nombre
            $f = Join-Path (Join-Path $Mc 'screenshots') $n
            if ($n -notmatch '^[^\\/:*?"<>|]+\.png$' -or -not (Test-Path -LiteralPath $f -PathType Leaf)) { throw 'Esa captura ya no está.' }
            if ($cuerpo.abrir) { if ($IsWin -and -not $Prueba) { Start-Process -FilePath $f }; return @{ ok = $true } }
            return @{ src = (Get-Miniatura $f) }
        }
        'informe' {
            $f = New-Informe
            if ($IsWin -and -not $Prueba) { Start-Process -FilePath 'explorer.exe' -ArgumentList "/select,`"$f`"" }
            return @{ ok = $true; ruta = $f }
        }
        'salir' { $script:PugStop = $true; return @{ ok = $true } }
        default { throw "Ruta desconocida: $ruta" }
    }
}

# ------------------------------------------------------------------ arranque
function Initialize-Acceso {
    if (-not $IsWin -or $Prueba) { return }
    $cfg = Get-Cfg
    $exe = Join-Path $Raiz 'Pugcraft.exe'
    $esc = [Environment]::GetFolderPath('Desktop'); $lnkViejo = Join-Path $esc 'Spiced Cider.lnk'
    $hayExe = Test-Path -LiteralPath $exe
    try {
        $lnk = Join-Path $esc 'Pugcraft.lnk'
        # el acceso directo con el nombre anterior apunta a una carpeta que ya no existe: se cambia por el nuevo
        if ($hayExe -and (Test-Path -LiteralPath $lnkViejo)) {
            $v = (New-Object -ComObject WScript.Shell).CreateShortcut($lnkViejo)
            if ("$($v.TargetPath) $($v.Arguments)" -match 'SpicedCider|Spiced Cider|arranque\.ps1') { Remove-Item -LiteralPath $lnkViejo -Force; $cfg.acceso = $false }
        }
        $hay = Test-Path -LiteralPath $lnk
        # ya se creo una vez: si lo borraron no se repone, y si es de la version con .bat se cambia por el .exe
        if ($cfg.acceso -and -not ($hay -and $hayExe)) { return }
        $s = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
        if (-not $hay -or ($hayExe -and $s.TargetPath -ne $exe)) {
            $s.TargetPath = if ($hayExe) { $exe } else { $PSExe }
            $s.Arguments = if ($hayExe) { '' } else { "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$(Join-Path $Raiz 'arranque.ps1')`"" }
            $s.WorkingDirectory = $Raiz
            $ico = Join-Path $App 'icono.ico'; if (Test-Path -LiteralPath $ico) { $s.IconLocation = $ico }
            $s.WindowStyle = 7; $s.Description = 'Pugcraft'
            $s.Save()
        }
        if (-not $cfg.acceso) { $cfg.acceso = $true; Save-Cfg $cfg }
    } catch { }
}

Initialize-Acceso
Start-ServidorPrueba
$token = New-PugToken
$srv = New-PugListener $PuertoBase
$url = "http://127.0.0.1:$($srv.Port)/"
if ($SinVentana) { Write-Host "URL=$url TOKEN=$token" }
# para que abrir Pugcraft otra vez muestre esta ventana en vez de no hacer nada
$AbiertoPath = Join-Path $Datos 'abierto.json'
if ($DatosPropios -and -not $SinVentana) { try { Write-JsonAtomic $AbiertoPath @{ pid = $PID; url = $url } } catch { } }
$ventana = $null; $script:VentanaT0 = Get-Date   # no "$inicio": dentro de Start-PugLoop ese nombre es su parametro -Inicio
if (-not $SinVentana) { $ventana = Open-Ventana $url 1200 780 (Join-Path $Datos 'ventana') }

$tick = {
    if ($SinVentana) { return }
    $seg = ((Get-Date) - $script:VentanaT0).TotalSeconds
    $ultimo = $script:Latido
    if ($script:UltimaPeticion -and $script:UltimaPeticion -gt $ultimo) { $ultimo = $script:UltimaPeticion }
    $sinLatido = ((Get-Date) - $ultimo).TotalSeconds
    # la ventana avisa cada pocos segundos (algo menos si esta minimizada); sin avisos, ya no hay ventana
    if ($ventana -and $ventana.HasExited -and $seg -gt 8 -and $sinLatido -gt 15) { $script:PugStop = $true; return }
    if ($seg -gt 60 -and $sinLatido -gt 150) { $script:PugStop = $true }
}

try {
    Start-PugLoop -Srv $srv -UiDir (Join-Path $App 'ui') -Api $Api -Token $token -OnTick $tick
} finally {
    try { $srv.Listener.Stop() } catch { }
    try { $a = Read-JsonSafe $AbiertoPath; if ($a -and [int]$a.pid -eq $PID) { Remove-Item -LiteralPath $AbiertoPath -Force } } catch { }
    $t = Read-JsonSafe $TrabajoPath
    if ($t -and $t.fase -eq 'preparando' -and $t.pid -ne $PID -and (Test-Vivo $t.pid)) {
        # cerrar la ventana a mitad de una descarga la cancela
        Stop-Arbol $t.pid
        Remove-Item -LiteralPath $TrabajoPath -Force -ErrorAction SilentlyContinue
    }
}
