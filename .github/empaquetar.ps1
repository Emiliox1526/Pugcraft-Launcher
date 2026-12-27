# Crea en dist\ lo que se descarga de una version: Pugcraft.exe (jugadores) y
# Pugcraft-Admin.zip. Solo entra lo que esta en git, mas los .exe recien compilados.
#   powershell -ExecutionPolicy Bypass -File .github\empaquetar.ps1 -Version 1.0.0
param([Parameter(Mandatory = $true)][string]$Version)
$ErrorActionPreference = 'Stop'
if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw "Version no valida: $Version" }
$Raiz = Split-Path -Parent $PSScriptRoot
$Dist = Join-Path $Raiz 'dist'
if (Test-Path -LiteralPath $Dist) { Remove-Item -LiteralPath $Dist -Recurse -Force }
New-Item -ItemType Directory -Path $Dist | Out-Null
$stage = Join-Path $Dist 'tmp'
Push-Location $Raiz
try {
    $archivos = @(git -c core.quotepath=off ls-files)
    if ($LASTEXITCODE -ne 0 -or $archivos.Count -eq 0) { throw 'git ls-files fallo.' }
} finally { Pop-Location }

function Copy-Lista($lista, [string]$quitar, [string]$destino) {
    foreach ($r in $lista) {
        $d = Join-Path $destino $r.Substring($quitar.Length)
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $d) | Out-Null
        Copy-Item -LiteralPath (Join-Path $Raiz $r) -Destination $d
    }
}

$admin = Join-Path $stage 'Pugcraft-Admin'
# exe/ va dentro: New-ProgramaJugador compila con ella el .exe para los amigos
Copy-Lista ($archivos | Where-Object { $_ -notmatch '^(\.|docs/.*\.(png|jpg))' }) '' $admin
& (Join-Path $Raiz 'exe\compilar.ps1') -Version $Version -Destino $admin
[System.IO.File]::WriteAllText((Join-Path $admin 'VERSION.txt'), $Version)
. (Join-Path $admin 'launcher\app\servidor.ps1')
New-ProgramaJugador (Join-Path $admin 'launcher') '' (Join-Path $Dist 'Pugcraft.exe')
Compress-Archive -Path $admin -DestinationPath (Join-Path $Dist 'Pugcraft-Admin.zip')
Remove-Item -LiteralPath $stage -Recurse -Force
Get-ChildItem -LiteralPath $Dist -File | ForEach-Object {
    '{0}  {1}' -f (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant(), $_.Name
} | Set-Content -LiteralPath (Join-Path $Dist 'SHA256SUMS.txt') -Encoding ASCII
Get-ChildItem -LiteralPath $Dist | Select-Object Name, Length | Format-Table -AutoSize
