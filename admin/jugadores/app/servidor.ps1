# servidor.ps1 - mini servidor web local para las ventanas de Spiced Cider.
# Solo escucha en 127.0.0.1, exige un token por sesion y comprueba la cabecera Host.
# Compatible con Windows PowerShell 5.1 (no usar sintaxis de PowerShell 7).

$script:Mime = @{
    '.html' = 'text/html; charset=utf-8';  '.css'  = 'text/css; charset=utf-8'
    '.js'   = 'application/javascript; charset=utf-8'; '.json' = 'application/json; charset=utf-8'
    '.png'  = 'image/png'; '.svg' = 'image/svg+xml'; '.ico' = 'image/x-icon'
    '.woff2' = 'font/woff2'; '.jpg' = 'image/jpeg'; '.txt' = 'text/plain; charset=utf-8'
}
$script:CiderStop = $false

function New-CiderListener([int]$PuertoBase = 47800) {
    for ($p = $PuertoBase; $p -lt ($PuertoBase + 100); $p++) {
        $l = New-Object System.Net.HttpListener
        $l.Prefixes.Add("http://127.0.0.1:$p/")
        try { $l.Start(); return [pscustomobject]@{ Listener = $l; Port = $p } }
        catch { try { $l.Close() } catch { } }
    }
    throw 'No encontre un puerto libre para la ventana.'
}

function New-CiderToken {
    $b = New-Object byte[] 16
    $rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
    $rng.GetBytes($b)
    -join ($b | ForEach-Object { '{0:x2}' -f $_ })
}

function Send-Bytes($ctx, [int]$code, [string]$type, [byte[]]$bytes) {
    try {
        $r = $ctx.Response
        $r.StatusCode = $code
        $r.ContentType = $type
        $r.Headers.Add('Cache-Control', 'no-store')
        $r.ContentLength64 = $bytes.Length
        $r.OutputStream.Write($bytes, 0, $bytes.Length)
        $r.OutputStream.Close()
    } catch { }
}

function Send-Json($ctx, $obj, [int]$code = 200) {
    $json = ConvertTo-Json -InputObject $obj -Depth 10 -Compress
    Send-Bytes $ctx $code 'application/json; charset=utf-8' ([System.Text.Encoding]::UTF8.GetBytes($json))
}

function Send-Static($ctx, [string]$UiDir, [string]$rel, [string]$Token) {
    if ($rel -eq '' -or $rel -eq '/') { $rel = '/index.html' }
    $root = [System.IO.Path]::GetFullPath($UiDir)
    $full = [System.IO.Path]::GetFullPath((Join-Path $root $rel.TrimStart('/').Replace('/', [System.IO.Path]::DirectorySeparatorChar)))
    if (-not $full.StartsWith($root) -or -not (Test-Path -LiteralPath $full -PathType Leaf)) {
        Send-Bytes $ctx 404 'text/plain; charset=utf-8' ([System.Text.Encoding]::UTF8.GetBytes('No encontrado')); return
    }
    $ext = [System.IO.Path]::GetExtension($full).ToLowerInvariant()
    $type = $script:Mime[$ext]; if (-not $type) { $type = 'application/octet-stream' }
    if ($ext -eq '.html') {
        $txt = [System.IO.File]::ReadAllText($full, [System.Text.Encoding]::UTF8).Replace('__TOKEN__', $Token)
        Send-Bytes $ctx 200 $type ([System.Text.Encoding]::UTF8.GetBytes($txt))
    } else {
        Send-Bytes $ctx 200 $type ([System.IO.File]::ReadAllBytes($full))
    }
}

# Bucle principal. $Api recibe: metodo, ruta (sin /api/), cuerpo (objeto o $null), query.
# $OnTick se ejecuta cada ~500 ms mientras no hay peticiones. Para parar: $script:CiderStop = $true
function Start-CiderLoop {
    param($Srv, [string]$UiDir, [scriptblock]$Api, [string]$Token, [scriptblock]$OnTick)
    $listener = $Srv.Listener
    $hostOk = @("127.0.0.1:$($Srv.Port)", "localhost:$($Srv.Port)")
    while (-not $script:CiderStop -and $listener.IsListening) {
        $task = $listener.GetContextAsync()
        while (-not $task.Wait(500)) {
            if ($OnTick) { try { & $OnTick } catch { } }
            if ($script:CiderStop) { return }
        }
        $ctx = $task.Result
        try {
            $req = $ctx.Request
            if ($hostOk -notcontains $req.Headers['Host']) {
                Send-Bytes $ctx 403 'text/plain; charset=utf-8' ([System.Text.Encoding]::UTF8.GetBytes('Host no permitido')); continue
            }
            $path = $req.Url.AbsolutePath
            if ($path.StartsWith('/api/')) {
                if ($req.Headers['X-Token'] -ne $Token) {
                    Send-Json $ctx @{ error = 'Token no valido' } 403; continue
                }
                $body = $null
                if ($req.HasEntityBody) {
                    $sr = New-Object System.IO.StreamReader($req.InputStream, [System.Text.Encoding]::UTF8)
                    $raw = $sr.ReadToEnd(); $sr.Close()
                    if ($raw) { $body = $raw | ConvertFrom-Json }
                }
                try {
                    $res = & $Api $req.HttpMethod $path.Substring(5) $body $req.QueryString
                    if ($null -eq $res) { $res = @{ ok = $true } }
                    Send-Json $ctx $res
                } catch {
                    Send-Json $ctx @{ error = $_.Exception.Message } 500
                }
            } else {
                Send-Static $ctx $UiDir $path $Token
            }
        } catch {
            try { $ctx.Response.Abort() } catch { }
        }
        if ($OnTick) { try { & $OnTick } catch { } }
    }
}

function Find-Navegador {
    $c = @()
    foreach ($b in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:LOCALAPPDATA)) {
        if ($b) {
            $c += (Join-Path $b 'Microsoft\Edge\Application\msedge.exe')
            $c += (Join-Path $b 'Google\Chrome\Application\chrome.exe')
        }
    }
    foreach ($p in $c) { if (Test-Path -LiteralPath $p) { return $p } }
    $null
}

# Abre la interfaz en una ventana propia (modo aplicacion de Edge/Chrome, sin barra de direcciones).
function Open-Ventana([string]$Url, [int]$Ancho, [int]$Alto, [string]$PerfilDir) {
    $exe = Find-Navegador
    if ($exe) {
        New-Item -ItemType Directory -Force -Path $PerfilDir | Out-Null
        $a = "--app=$Url --user-data-dir=`"$PerfilDir`" --window-size=$Ancho,$Alto --no-first-run --no-default-browser-check --disable-features=Translate"
        return (Start-Process -FilePath $exe -ArgumentList $a -PassThru)
    }
    Start-Process $Url
    $null
}

function Write-JsonAtomic([string]$path, $obj) {
    $dir = Split-Path -Parent $path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $tmp = "$path.tmp"
    $json = ConvertTo-Json -InputObject $obj -Depth 12
    [System.IO.File]::WriteAllText($tmp, $json, (New-Object System.Text.UTF8Encoding $false))
    if (Test-Path -LiteralPath $path) {
        try { [System.IO.File]::Replace($tmp, $path, $null) }
        catch { [System.IO.File]::Delete($path); [System.IO.File]::Move($tmp, $path) }
    } else { [System.IO.File]::Move($tmp, $path) }
}

function Read-JsonSafe([string]$path) {
    for ($i = 0; $i -lt 3; $i++) {
        try {
            if (-not (Test-Path -LiteralPath $path)) { return $null }
            $t = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8)
            if (-not $t.Trim()) { return $null }
            return ($t | ConvertFrom-Json)
        } catch { Start-Sleep -Milliseconds 80 }
    }
    $null
}
