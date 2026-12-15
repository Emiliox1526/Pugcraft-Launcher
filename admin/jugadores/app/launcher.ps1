# launcher.ps1 - ventana de Spiced Cider para jugadores.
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
if (-not $Datos) { $Datos = Join-Path $env:LOCALAPPDATA 'SpicedCider' }

$EstadoDir     = Join-Path $Datos 'estado'
$TrabajoPath   = Join-Path $EstadoDir 'trabajo.json'
$InstaladoPath = Join-Path $Datos 'instalado.json'
$ConfigPath    = Join-Path $Datos 'config.json'
$FreesmDir     = Join-Path $Datos 'freesm'
$Mc            = Join-Path (Join-Path (Join-Path $FreesmDir 'instances') 'SpicedCider') '.minecraft'
New-Item -ItemType Directory -Force -Path $EstadoDir | Out-Null

# ------------------------------------------------------------------ configuracion del jugador
function Get-Cfg {
    $c = Read-JsonSafe $ConfigPath
    $r = [ordered]@{ nombre = ''; tipo = 'offline'; ramMB = 6144; acceso = $false }
    if ($c) { foreach ($k in @($r.Keys)) { if ($c.PSObject.Properties.Name -contains $k) { $r[$k] = $c.$k } } }
    [pscustomobject]$r
}
function Save-Cfg($c) { Write-JsonAtomic $ConfigPath $c }

# ------------------------------------------------------------------ datos del servidor (en segundo plano)
$script:Tareas = @{ pack = $null; log = $null }
$script:Remoto = $null; $script:Novedades = @(); $script:ServidorOk = $null; $script:RemotoT0 = [datetime]::MinValue

function ConvertFrom-Changelog([string]$txt) {
    $out = New-Object System.Collections.ArrayList
    $cur = $null
    foreach ($l in ($txt -split "`r?`n")) {
        if ($l -match '^==\s+(\S+)\s+\((.+)\)\s*$') {
            if ($cur) { [void]$out.Add($cur) }
            $cur = @{ version = $Matches[1]; fecha = $Matches[2]; mensaje = ''; resumen = '' }
        } elseif ($cur -and $l.Trim() -ne '') {
            if ($l -match '^\+\d+ archivos') { $cur.resumen = $l.Trim() }
            else { $cur.mensaje = (($cur.mensaje + "`n" + $l.Trim()).Trim()) }
        }
    }
    if ($cur) { [void]$out.Add($cur) }
    @($out | Select-Object -First 15)
}

function Start-Descarga([string]$ruta) {
    $wc = New-Object System.Net.WebClient
    $wc.Encoding = [System.Text.Encoding]::UTF8
    $wc.Headers.Add('User-Agent', 'SpicedCider-Launcher')
    $wc.DownloadStringTaskAsync([uri]("$Servidor/$ruta" + '?_=' + [DateTime]::UtcNow.Ticks))
}

function Update-Remoto {
    foreach ($k in @('pack', 'log')) {
        $t = $script:Tareas[$k]
        if ($t -and $t.IsCompleted) {
            $ok = (-not $t.IsFaulted) -and (-not $t.IsCanceled)
            if ($k -eq 'pack') {
                $script:ServidorOk = $ok
                if ($ok) {
                    $r = @{ version = ''; minecraft = ''; neoforge = '' }
                    $txt = [string]$t.Result
                    if ($txt -match '(?m)^version\s*=\s*"([^"]+)"') { $r.version = $Matches[1] }
                    $script:Remoto = $r
                }
            } elseif ($ok) { $script:Novedades = ConvertFrom-Changelog ([string]$t.Result) }
            $script:Tareas[$k] = $null
        }
    }
    $libre = (-not $script:Tareas.pack) -and (-not $script:Tareas.log)
    $cada = if ($script:ServidorOk -eq $false) { 15 } else { 60 }
    if ($libre -and (((Get-Date) - $script:RemotoT0).TotalSeconds -gt $cada)) {
        $script:RemotoT0 = Get-Date
        try { $script:Tareas.pack = Start-Descarga 'pack.toml'; $script:Tareas.log = Start-Descarga 'changelog.txt' }
        catch { $script:ServidorOk = $false }
    }
}

# ------------------------------------------------------------------ procesos
function Test-Vivo($id) {
    if (-not $id) { return $false }
    [bool](Get-Process -Id ([int]$id) -ErrorAction SilentlyContinue)
}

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
        servidorOk = $script:ServidorOk; novedades = @($script:Novedades)
        premiumListo = (Test-Path -LiteralPath (Join-Path $FreesmDir 'freesmlauncher.exe'))
    }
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
        'jugar' {
            $t = Read-JsonSafe $TrabajoPath
            if ($t -and $t.fase -eq 'preparando' -and (Test-Vivo $t.pid)) { return (Get-EstadoUi) }
            if ($t -and $t.fase -eq 'jugando' -and (Test-Freesm)) { return (Get-EstadoUi) }
            $cfg = Get-Cfg
            if ($cfg.tipo -eq 'offline' -and $cfg.nombre -notmatch '^[A-Za-z0-9_]{3,16}$') { throw 'Escribe tu nombre de jugador antes de jugar.' }
            $sin = [bool]($cuerpo -and $cuerpo.sinActualizar)
            Start-Trabajo $false $sin
            return (Get-EstadoUi)
        }
        'reparar' {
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
            if ($IsWin) { Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$d`"" }
            return @{ ok = $true }
        }
        'freesm' {
            $exe = Join-Path $FreesmDir 'freesmlauncher.exe'
            if (-not (Test-Path -LiteralPath $exe)) { throw 'Primero pulsa Jugar una vez para instalar el motor del juego.' }
            [void](Start-Process -FilePath $exe -ArgumentList "-d `"$FreesmDir`"" -WorkingDirectory $FreesmDir -PassThru)
            return @{ ok = $true }
        }
        'salir' { $script:CiderStop = $true; return @{ ok = $true } }
        default { throw "Ruta desconocida: $ruta" }
    }
}

# ------------------------------------------------------------------ arranque
function Initialize-Acceso {
    if (-not $IsWin -or $Prueba) { return }
    $cfg = Get-Cfg
    if ($cfg.acceso) { return }
    try {
        $lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Spiced Cider.lnk'
        if (-not (Test-Path -LiteralPath $lnk)) {
            $s = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
            $s.TargetPath = $PSExe
            $s.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$(Join-Path $Raiz 'arranque.ps1')`""
            $s.WorkingDirectory = $Raiz
            $ico = Join-Path $App 'icono.ico'; if (Test-Path -LiteralPath $ico) { $s.IconLocation = $ico }
            $s.WindowStyle = 7; $s.Description = 'Spiced Cider'
            $s.Save()
        }
        $cfg.acceso = $true; Save-Cfg $cfg
    } catch { }
}

Initialize-Acceso
$token = New-CiderToken
$srv = New-CiderListener $PuertoBase
$url = "http://127.0.0.1:$($srv.Port)/"
if ($SinVentana) { Write-Host "URL=$url TOKEN=$token" }
$ventana = $null; $inicio = Get-Date
if (-not $SinVentana) { $ventana = Open-Ventana $url 1000 660 (Join-Path $Datos 'ventana') }

$tick = {
    if ($SinVentana) { return }
    $seg = ((Get-Date) - $inicio).TotalSeconds
    $ventanaViva = ($ventana -and -not $ventana.HasExited)
    if ($ventana -and $ventana.HasExited -and $seg -gt 8) { $script:CiderStop = $true; return }
    if (-not $ventanaViva -and ((Get-Date) - $script:Latido).TotalSeconds -gt 60 -and $seg -gt 60) { $script:CiderStop = $true }
}

try {
    Start-CiderLoop -Srv $srv -UiDir (Join-Path $App 'ui') -Api $Api -Token $token -OnTick $tick
} finally {
    try { $srv.Listener.Stop() } catch { }
    $t = Read-JsonSafe $TrabajoPath
    if ($t -and $t.fase -eq 'preparando' -and $t.pid -ne $PID -and (Test-Vivo $t.pid)) {
        # cerrar la ventana a mitad de una descarga la cancela
        Stop-Arbol $t.pid
        Remove-Item -LiteralPath $TrabajoPath -Force -ErrorAction SilentlyContinue
    }
}
