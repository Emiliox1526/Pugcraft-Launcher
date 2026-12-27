# servidor.ps1 - mini servidor web local para las ventanas de Pugcraft.
# Solo escucha en 127.0.0.1, exige un token por sesion y comprueba la cabecera Host.
# Compatible con Windows PowerShell 5.1 (no usar sintaxis de PowerShell 7).

$script:Mime = @{
    '.html' = 'text/html; charset=utf-8';  '.css'  = 'text/css; charset=utf-8'
    '.js'   = 'application/javascript; charset=utf-8'; '.json' = 'application/json; charset=utf-8'
    '.png'  = 'image/png'; '.svg' = 'image/svg+xml'; '.ico' = 'image/x-icon'
    '.woff2' = 'font/woff2'; '.jpg' = 'image/jpeg'; '.webp' = 'image/webp'; '.txt' = 'text/plain; charset=utf-8'
}
$script:PugStop = $false

function New-PugListener([int]$PuertoBase = 47800) {
    for ($p = $PuertoBase; $p -lt ($PuertoBase + 100); $p++) {
        $l = New-Object System.Net.HttpListener
        $l.Prefixes.Add("http://127.0.0.1:$p/")
        try { $l.Start(); return [pscustomobject]@{ Listener = $l; Port = $p } }
        catch { try { $l.Close() } catch { } }
    }
    throw 'No encontre un puerto libre para la ventana.'
}

function New-PugToken {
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

function Send-Static($ctx, [string]$UiDir, [string]$rel, [string]$Token, [string]$Inicio = '') {
    if ($rel -eq '' -or $rel -eq '/') { $rel = '/index.html' }
    $root = [System.IO.Path]::GetFullPath($UiDir)
    $full = [System.IO.Path]::GetFullPath((Join-Path $root $rel.TrimStart('/').Replace('/', [System.IO.Path]::DirectorySeparatorChar)))
    if ($Inicio -and $rel -eq '/index.html') { $full = [System.IO.Path]::GetFullPath($Inicio); $root = Split-Path -Parent $full }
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

# Bucle principal. $Api recibe: metodo, ruta (sin /api/), cuerpo (objeto o $null), query, cabeceras.
# $OnTick se ejecuta cada ~500 ms mientras no hay peticiones. Para parar: $script:PugStop = $true
function Start-PugLoop {
    param($Srv, [string]$UiDir, [scriptblock]$Api, [string]$Token, [scriptblock]$OnTick, [string]$Inicio = '')
    $listener = $Srv.Listener
    $hostOk = @("127.0.0.1:$($Srv.Port)", "localhost:$($Srv.Port)")
    while (-not $script:PugStop -and $listener.IsListening) {
        $task = $listener.GetContextAsync()
        while (-not $task.Wait(500)) {
            if ($OnTick) { try { & $OnTick } catch { } }
            if ($script:PugStop) { return }
        }
        $ctx = $task.Result
        $script:UltimaPeticion = Get-Date   # cualquier peticion (tambien abrir la ventana otra vez) cuenta como senal de vida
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
                    $res = & $Api $req.HttpMethod $path.Substring(5) $body $req.QueryString $req.Headers
                    if ($null -eq $res) { $res = @{ ok = $true } }
                    Send-Json $ctx $res
                } catch {
                    Send-Json $ctx @{ error = $_.Exception.Message } 500
                }
            } else {
                Send-Static $ctx $UiDir $path $Token $Inicio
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

# Carpeta del juego dentro de Freesm. Hasta la 1.3.0 se llamaba SpicedCider: si existe, se sigue usando.
function Get-InstId([string]$FreesmDir) {
    if (Test-Path -LiteralPath ([System.IO.Path]::Combine($FreesmDir, 'instances', 'SpicedCider'))) { 'SpicedCider' } else { 'Pugcraft' }
}

function Test-Vivo($id) {
    if (-not $id) { return $false }
    [bool](Get-Process -Id ([int]$id) -ErrorAction SilentlyContinue)
}

function ConvertFrom-Changelog([string]$txt, [int]$max = 100) {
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
    @($out | Select-Object -First $max)
}

# ------------------------------------------------------------------ estado del servidor de Minecraft
# Consulta (Server List Ping) en un hilo aparte, para no congelar la ventana.
$script:PingCodigo = {
    param([string]$dir)
    $ErrorActionPreference = 'Stop'
    function Write-VarInt($m, [int]$v) { do { $b = $v -band 0x7f; $v = $v -shr 7; if ($v) { $b = $b -bor 0x80 }; $m.WriteByte([byte]$b) } while ($v) }
    function Read-VarInt($s) {
        $v = 0; $d = 0
        do { $b = $s.ReadByte(); if ($b -lt 0 -or $d -gt 28) { throw 'respuesta cortada' }; $v = $v -bor (($b -band 0x7f) -shl $d); $d += 7 } while ($b -band 0x80)
        $v
    }
    function Send-Paquete($s, [byte[]]$datos) {
        $m = New-Object System.IO.MemoryStream; Write-VarInt $m $datos.Length; $m.Write($datos, 0, $datos.Length)
        $a = $m.ToArray(); $s.Write($a, 0, $a.Length)
    }
    $partes = $dir.Split(':'); $h = $partes[0]; $puerto = 25565
    if ($partes.Count -gt 1) { $puerto = [int]$partes[1] }
    elseif ($h -notmatch '^[\d.]+$' -and (Get-Command Resolve-DnsName -ErrorAction SilentlyContinue)) {
        try {
            $srv = Resolve-DnsName -Name "_minecraft._tcp.$h" -Type SRV -DnsOnly -QuickTimeout -ErrorAction Stop | Where-Object { $_.NameTarget } | Select-Object -First 1
            if ($srv) { $h = [string]$srv.NameTarget; $puerto = [int]$srv.Port }
        } catch { }
    }
    $c = New-Object System.Net.Sockets.TcpClient
    try {
        if (-not $c.ConnectAsync($h, $puerto).Wait(4000)) { throw 'sin respuesta' }
        $s = $c.GetStream(); $s.ReadTimeout = 5000; $s.WriteTimeout = 5000
        $m = New-Object System.IO.MemoryStream
        $m.WriteByte(0); Write-VarInt $m 767
        $hb = [System.Text.Encoding]::UTF8.GetBytes($h); Write-VarInt $m $hb.Length; $m.Write($hb, 0, $hb.Length)
        $m.WriteByte([byte]($puerto -shr 8)); $m.WriteByte([byte]($puerto -band 255)); Write-VarInt $m 1
        Send-Paquete $s $m.ToArray(); Send-Paquete $s ([byte[]]@(0))
        [void](Read-VarInt $s); [void](Read-VarInt $s); $n = Read-VarInt $s
        if ($n -le 0 -or $n -gt 2MB) { throw 'respuesta no valida' }
        $buf = New-Object byte[] $n; $i = 0
        while ($i -lt $n) { $k = $s.Read($buf, $i, $n - $i); if ($k -le 0) { throw 'respuesta cortada' }; $i += $k }
        $j = [System.Text.Encoding]::UTF8.GetString($buf) | ConvertFrom-Json
        @{ activo = $true; jugadores = [int]$j.players.online; maximo = [int]$j.players.max
           nombres = @($j.players.sample | Where-Object { $_.name -match '^[A-Za-z0-9_]{1,16}$' } | ForEach-Object { [string]$_.name } | Select-Object -First 20) }
    } catch { @{ activo = $false; jugadores = 0; maximo = 0; nombres = @() } }
    finally { $c.Close() }
}
$script:Ping = @{ dir = ''; ps = $null; h = $null; t = [datetime]::MinValue; r = $null }

# Devuelve el ultimo estado conocido ($null si aun no se sabe) y lanza una consulta nueva cada 30 s.
function Get-ServidorJuego([string]$dir) {
    $p = $script:Ping
    if ($p.ps -and $p.h.IsCompleted) {
        try { $r = @($p.ps.EndInvoke($p.h)) | Select-Object -Last 1; if ($p.pedido -eq $dir) { $p.r = $r } } catch { }
        $p.ps.Dispose(); $p.ps = $null
    }
    if ($p.dir -ne $dir) { $p.dir = $dir; $p.r = $null; $p.t = [datetime]::MinValue }
    if (-not (Test-DirJuego $dir)) { return $null }
    if (-not $p.ps -and ((Get-Date) - $p.t).TotalSeconds -gt 30) {
        $p.t = Get-Date; $p.pedido = $dir
        $p.ps = [powershell]::Create()
        [void]$p.ps.AddScript($script:PingCodigo.ToString()).AddArgument($dir)
        $p.h = $p.ps.BeginInvoke()
    }
    $p.r
}

function Test-DirJuego([string]$dir) { $dir -match '^[A-Za-z0-9]([A-Za-z0-9.\-]*[A-Za-z0-9])?(:\d{1,5})?$' }

# ------------------------------------------------------------------ programa para los jugadores
# Pega el launcher (arranque.ps1 + app) al final del .exe base: un solo archivo para repartir.
# Con $Url va incluida la direccion del servidor; sin ella, el launcher la pide al abrirse.
function New-ProgramaJugador([string]$Carpeta, [string]$Url, [string]$Salida) {
    Add-Type -AssemblyName System.IO.Compression
    $base = Join-Path $Carpeta 'Pugcraft.exe'
    foreach ($f in $base, (Join-Path $Carpeta 'arranque.ps1'), (Join-Path $Carpeta 'app\launcher.ps1')) {
        if (-not (Test-Path -LiteralPath $f)) { throw "Falta $f. Si descargaste el código en vez de la release, ejecuta exe\compilar.ps1." }
    }
    $app = (Resolve-Path -LiteralPath (Join-Path $Carpeta 'app')).ProviderPath.TrimEnd('\')
    $lista = [ordered]@{ 'arranque.ps1' = [System.IO.File]::ReadAllBytes((Join-Path $Carpeta 'arranque.ps1')) }
    foreach ($f in [System.IO.Directory]::GetFiles($app, '*', 'AllDirectories')) {
        $lista['app/' + $f.Substring($app.Length + 1).Replace('\', '/')] = [System.IO.File]::ReadAllBytes($f)
    }
    if ($Url) { $lista['servidor.json'] = [System.Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject ([ordered]@{ url = $Url.TrimEnd('/') }))) }
    $mem = New-Object System.IO.MemoryStream
    $za = New-Object System.IO.Compression.ZipArchive($mem, [System.IO.Compression.ZipArchiveMode]::Create, $true)
    foreach ($n in $lista.Keys) {
        $es = $za.CreateEntry($n).Open()
        try { $es.Write($lista[$n], 0, $lista[$n].Length) } finally { $es.Dispose() }
    }
    $za.Dispose()
    # el launcher va dentro del .exe como recurso de .NET (no pegado al final): se compila de nuevo con el
    # compilador que trae Windows, y el .exe lleva nombre, version y descripcion como cualquier programa
    $raizPaquete = Split-Path -Parent (Resolve-Path -LiteralPath $Carpeta).ProviderPath
    $compilar = Join-Path $raizPaquete 'exe\compilar.ps1'
    if (-not (Test-Path -LiteralPath $compilar)) { throw "Falta $compilar. Vuelve a descargar Pugcraft-Admin.zip." }
    $version = '0.0.0'
    $vf = Join-Path $raizPaquete 'VERSION.txt'
    if (Test-Path -LiteralPath $vf) { $version = ([System.IO.File]::ReadAllText($vf)).Trim() }
    else {
        $cl = Join-Path $raizPaquete 'CHANGELOG.md'
        if (Test-Path -LiteralPath $cl) { $m = [regex]::Match([System.IO.File]::ReadAllText($cl), '(?m)^## (\d+\.\d+\.\d+)'); if ($m.Success) { $version = $m.Groups[1].Value } }
    }
    $tmpZip = Join-Path ([System.IO.Path]::GetTempPath()) ('pugcraft-carga-' + [guid]::NewGuid().ToString('N') + '.zip')
    [System.IO.File]::WriteAllBytes($tmpZip, $mem.ToArray())
    try {
        $sal = [System.IO.Path]::GetFullPath($Salida)
        & $compilar -Version $version -Carga $tmpZip -Salida $sal | Out-Null
        if (-not (Test-Path -LiteralPath $sal)) { throw "No se pudo crear $sal" }
    } finally { Remove-Item -LiteralPath $tmpZip -Force -ErrorAction SilentlyContinue }
}
