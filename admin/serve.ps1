# Servidor web local para probar las actualizaciones sin VPS.
# Sirve la carpeta "web" (junto a este archivo) en http://127.0.0.1:8080/
# Solo escucha en este PC. Déjalo abierto mientras pruebas; ciérralo con Ctrl+C.
param([int]$Port = 8080)
$ErrorActionPreference = 'Stop'
$Root = Join-Path $PSScriptRoot 'web'
if (-not (Test-Path -LiteralPath $Root)) { New-Item -ItemType Directory -Path $Root | Out-Null }
$Root = [System.IO.Path]::GetFullPath($Root)
$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://127.0.0.1:$Port/")
try { $listener.Start() } catch {
    Write-Host "No pude abrir el puerto $Port ($($_.Exception.Message)). Puede que ya esté abierto otro SERVIDOR-LOCAL." -ForegroundColor Red
    exit 1
}
Write-Host "Servidor local activo en http://127.0.0.1:$Port/  (carpeta: $Root)" -ForegroundColor Green
Write-Host 'Déjalo abierto mientras juegas o pruebas. Ctrl+C para cerrar.'
while ($listener.IsListening) {
    try { $ctx = $listener.GetContext() } catch { break }
    $res = $ctx.Response
    try {
        $rel = $ctx.Request.Url.LocalPath.TrimStart('/')
        $sep = [string][System.IO.Path]::DirectorySeparatorChar
        $path = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($Root, [System.Uri]::UnescapeDataString($rel).Replace('/', $sep)))
        if (-not $path.StartsWith($Root.TrimEnd($sep[0]) + $sep, [System.StringComparison]::OrdinalIgnoreCase) -or
            -not (Test-Path -LiteralPath $path -PathType Leaf)) {
            $res.StatusCode = 404
        } else {
            $fs = [System.IO.File]::OpenRead($path)
            try {
                $res.ContentType = 'application/octet-stream'
                $res.ContentLength64 = $fs.Length
                $fs.CopyTo($res.OutputStream)
            } finally { $fs.Dispose() }
        }
    } catch {
        try { $res.StatusCode = 500 } catch { }
    } finally {
        try { $res.Close() } catch { }
    }
}
