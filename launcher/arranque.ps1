# arranque.ps1 - punto de entrada de Spiced Cider.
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
        [void][System.Windows.Forms.MessageBox]::Show($m, 'Spiced Cider', 'OK', 'Error')
    } catch { }
}

# La primera vez, si la carpeta no trae servidor.json, pide la direccion y la guarda.
function Request-Servidor([string]$sj) {
    Add-Type -AssemblyName Microsoft.VisualBasic
    $texto = 'Pega la dirección del servidor que te pasó el administrador:'
    $valor = ''
    while ($true) {
        $valor = ([Microsoft.VisualBasic.Interaction]::InputBox($texto, 'Spiced Cider', $valor)).Trim().TrimEnd('/')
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
    $rq.Timeout = $ms; $rq.ReadWriteTimeout = $ms; $rq.UserAgent = 'SpicedCider-Arranque'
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

$mutex = New-Object System.Threading.Mutex($false, 'Local\SpicedCiderLauncher')
$tengo = $false
try { $tengo = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $tengo = $true }
if (-not $tengo) { exit 0 }
try {
    $sj = Join-Path $Raiz 'servidor.json'
    if (-not (Test-Path -LiteralPath $sj) -and -not (Request-Servidor $sj)) { return }
    $url = ([string]((Get-Content -LiteralPath $sj -Raw -Encoding UTF8 | ConvertFrom-Json).url)).TrimEnd('/')
    try { Update-App $url } catch { }
    if ($SoloActualizar) { return }
    & (Join-Path $App 'launcher.ps1') -Servidor $url
} catch {
    $msg = $_.Exception.Message
    try {
        $dir = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'SpicedCider' } else { $Raiz }
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        [System.IO.File]::AppendAllText((Join-Path $dir 'arranque.txt'), ("{0:yyyy-MM-dd HH:mm:ss}  {1}`r`n" -f (Get-Date), $msg), $Utf8)
    } catch { }
    Show-Error "No se pudo abrir Spiced Cider.`r`n`r`n$msg"
} finally {
    try { $mutex.ReleaseMutex() } catch { }
}
