# arranque.ps1 - punto de entrada de Pugcraft.
# 1) Evita abrir dos launchers a la vez.  2) Actualiza la carpeta "app" desde el servidor
# (si hay conexion).  3) Abre la ventana.  Este archivo casi nunca cambia.
param([switch]$SoloActualizar)
$ErrorActionPreference = 'Stop'
$Raiz = $PSScriptRoot
$App  = Join-Path $Raiz 'app'
$Utf8 = New-Object System.Text.UTF8Encoding $false
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }

function Show-Error([string]$m) {
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [void][System.Windows.Forms.MessageBox]::Show($m, 'Pugcraft', 'OK', 'Error')
    } catch { }
}

# La primera vez, si la carpeta no trae servidor.json, pide la direccion y la guarda.
function Request-Servidor([string]$sj) {
    Add-Type -AssemblyName Microsoft.VisualBasic
    $texto = 'Pega la dirección del servidor que te pasó el administrador:'
    $valor = ''
    while ($true) {
        $valor = ([Microsoft.VisualBasic.Interaction]::InputBox($texto, 'Pugcraft', $valor)).Trim().TrimEnd('/')
        if (-not $valor) { return '' }
        if ($valor -notmatch '^https?://[^\s"]+$') { $texto = 'Esa dirección no es válida. Debe empezar por http:// o https://'; continue }
        try { [void](Get-Bytes "$valor/pack.toml" 10000) }
        catch { $texto = 'No encontré el modpack en esa dirección. Revisa que esté completa y que tengas internet.'; continue }
        [System.IO.File]::WriteAllText($sj, (ConvertTo-Json -InputObject ([ordered]@{ url = $valor })), $Utf8)
        return $valor
    }
}

function Get-Bytes([string]$url, [int]$ms) {
    $rq = [System.Net.HttpWebRequest]::Create("$url$(if ($url.Contains('?')) { '&' } else { '?' })_=$([DateTime]::UtcNow.Ticks)")
    $rq.Timeout = $ms; $rq.ReadWriteTimeout = $ms; $rq.UserAgent = 'Pugcraft-Arranque'
    $rq.Proxy = [System.Net.WebRequest]::GetSystemWebProxy()
    $rs = $rq.GetResponse()
    try {
        $ms2 = New-Object System.IO.MemoryStream
        $rs.GetResponseStream().CopyTo($ms2)
        , $ms2.ToArray()
    } finally { $rs.Close() }
}

function Update-App([string]$url) {
    $mf = [System.Text.Encoding]::UTF8.GetString((Get-Bytes "$url/launcher/app/manifest.json" 6000)) | ConvertFrom-Json
    $root = [System.IO.Path]::GetFullPath($App).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
    foreach ($f in @($mf.files)) {
        $p = [string]$f.p
        if ($p -match '(^|/)\.\.(/|$)' -or $p -match '^[/\\]' -or $p -match ':') { continue }
        $dest = [System.IO.Path]::GetFullPath((Join-Path $root $p.Replace('/', [System.IO.Path]::DirectorySeparatorChar)))
        if (-not $dest.StartsWith($root)) { continue }
        $igual = (Test-Path -LiteralPath $dest) -and ((Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash.ToLowerInvariant() -eq ([string]$f.h).ToLowerInvariant())
        if ($igual) { continue }
        $bytes = Get-Bytes "$url/launcher/app/$p" 15000
        $sha = [System.Security.Cryptography.SHA256]::Create().ComputeHash($bytes)
        if ((-join ($sha | ForEach-Object { '{0:x2}' -f $_ })) -ne ([string]$f.h).ToLowerInvariant()) { continue }
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dest) | Out-Null
        [System.IO.File]::WriteAllBytes($dest, $bytes)
    }
}

# Copia del launcher que viene con el panel (Pugcraft-Admin\launcher): no se ejecuta desde aqui, porque se
# actualizaria dentro de la carpeta del administrador. Se instala como la de un jugador, con la direccion
# del panel, y se abre esa. Asi el administrador no tiene que pegar ninguna direccion.
function Read-CfgAdmin([string]$tool) {
    try { return (Get-Content -LiteralPath (Join-Path $tool 'admin-config.json') -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return $null }
}

# En el PC del administrador, el launcher instalado toma la direccion del panel en vez de pedirla.
function Get-UrlDelPanel {
    if (-not $env:LOCALAPPDATA) { return '' }
    try { $a = Get-Content -LiteralPath (Join-Path $env:LOCALAPPDATA 'Pugcraft\admin.json') -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return '' }
    if (-not $a -or -not $a.ruta) { return '' }
    $cfg = Read-CfgAdmin ([string]$a.ruta)
    if ($cfg) { return ([string]$cfg.PublicUrl).TrimEnd('/') }
    ''
}

function Start-DesdeAdmin {
    $tool = Join-Path (Split-Path -Parent $Raiz) 'admin'
    if (-not (Test-Path -LiteralPath (Join-Path $tool 'panel.ps1'))) { return $false }
    $cfg = Read-CfgAdmin $tool
    $url = if ($cfg) { ([string]$cfg.PublicUrl).TrimEnd('/') } else { '' }
    if (-not $url) { throw 'Primero abre Administrador.exe y, en Ajustes, elige dónde se publica (el modo de prueba sirve).' }
    $nombre = if ($cfg.PackName) { [string]$cfg.PackName } else { 'Pugcraft' }
    . (Join-Path $App 'servidor.ps1')
    if ($env:LOCALAPPDATA) { try { Write-JsonAtomic (Join-Path $env:LOCALAPPDATA 'Pugcraft\admin.json') @{ ruta = $tool } } catch { } }
    $exe = Join-Path $tool "$nombre.exe"
    New-ProgramaJugador $Raiz $url $exe
    Start-Process -FilePath $exe | Out-Null
    $true
}

if (-not $SoloActualizar -and -not (Test-Path -LiteralPath (Join-Path $Raiz 'servidor.json'))) {
    try { if (Start-DesdeAdmin) { exit 0 } }
    catch { Show-Error "No se pudo abrir Pugcraft.`r`n`r`n$($_.Exception.Message)"; exit 1 }
}

$mutex = New-Object System.Threading.Mutex($false, 'Local\PugcraftLauncher')
$tengo = $false
try { $tengo = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $tengo = $true }
if (-not $tengo) {
    # Pugcraft ya esta abierto: se muestra su ventana. Si no responde, se cierra y se abre de nuevo.
    $datos = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'Pugcraft' } else { $Raiz }
    $a = $null; try { $a = Get-Content -LiteralPath (Join-Path $datos 'abierto.json') -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
    $responde = $false
    if ($a -and $a.url) { try { [void](Get-Bytes ([string]$a.url) 3000); $responde = $true } catch { } }
    if ($responde) {
        . (Join-Path $App 'servidor.ps1')
        [void](Open-Ventana ([string]$a.url) 1200 780 (Join-Path $datos 'ventana'))
        # si justo se estaba cerrando (la ventana anterior se acababa de cerrar), se abre uno nuevo
        $sigue = $true
        for ($i = 0; $i -lt 30 -and $sigue; $i++) {
            Start-Sleep -Milliseconds 500
            try { $tengo = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $tengo = $true }
            if ($tengo) { $sigue = $false }
        }
        if ($sigue) { exit 0 }
        Start-Sleep -Milliseconds 300
    }
    $viejo = $null
    if ($a -and $a.pid) { $viejo = Get-CimInstance Win32_Process -Filter "ProcessId=$([int]$a.pid)" -ErrorAction SilentlyContinue }
    if (-not $viejo) {
        $viejo = Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -like "*$(Join-Path $Raiz 'arranque.ps1')*" } | Select-Object -First 1
    }
    if (-not $tengo -and $viejo -and $viejo.CommandLine -match 'arranque\.ps1|launcher\.ps1') { Stop-Process -Id $viejo.ProcessId -Force -ErrorAction SilentlyContinue }
    if (-not $tengo) { try { $tengo = $mutex.WaitOne(5000) } catch [System.Threading.AbandonedMutexException] { $tengo = $true } }
    if (-not $tengo) { Show-Error 'Pugcraft ya está abierto, pero no responde. Reinicia el PC y vuelve a abrirlo.'; exit 1 }
}
try {
    $sj = Join-Path $Raiz 'servidor.json'
    # en el PC del administrador manda la direccion del panel registrado, aunque ya hubiera otra guardada
    $u = Get-UrlDelPanel
    $guardada = ''; try { $guardada = ([string]((Get-Content -LiteralPath $sj -Raw -Encoding UTF8 | ConvertFrom-Json).url)).TrimEnd('/') } catch { }
    if ($u -and $u -ne $guardada) { [System.IO.File]::WriteAllText($sj, (ConvertTo-Json -InputObject ([ordered]@{ url = $u })), $Utf8) }
    if (-not (Test-Path -LiteralPath $sj)) {
        if ($u) { [System.IO.File]::WriteAllText($sj, (ConvertTo-Json -InputObject ([ordered]@{ url = $u })), $Utf8) }
        elseif (-not (Request-Servidor $sj)) { return }
    }
    $url = ([string]((Get-Content -LiteralPath $sj -Raw -Encoding UTF8 | ConvertFrom-Json).url)).TrimEnd('/')
    try { Update-App $url } catch { }
    if ($SoloActualizar) { return }
    & (Join-Path $App 'launcher.ps1') -Servidor $url
} catch {
    $msg = $_.Exception.Message
    try {
        $dir = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'Pugcraft' } else { $Raiz }
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        [System.IO.File]::AppendAllText((Join-Path $dir 'arranque.txt'), ("{0:yyyy-MM-dd HH:mm:ss}  {1}`r`n" -f (Get-Date), $msg), $Utf8)
    } catch { }
    Show-Error "No se pudo abrir Pugcraft.`r`n`r`n$msg"
} finally {
    try { $mutex.ReleaseMutex() } catch { }
}
