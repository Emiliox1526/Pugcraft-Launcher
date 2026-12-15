# Prueba de principio a fin con un modpack de mentira, en una carpeta aparte:
# publica, instala como un jugador, cambia el modpack, publica otra vez y actualiza.
# No abre Minecraft ni toca tu configuracion. -Bin reutiliza herramientas ya descargadas.
param([string]$Bin = '', [int]$Puerto = 18080)
$ErrorActionPreference = 'Stop'
$Raiz = Split-Path -Parent $PSScriptRoot
$base = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { [System.IO.Path]::GetTempPath() }
$T = Join-Path $base ('cider-prueba-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$Admin = Join-Path $T 'admin'; $Pack = Join-Path $T 'modpack'; $Datos = Join-Path $T 'jugador'
$Mc = Join-Path $Datos 'freesm\instances\SpicedCider\.minecraft'
$PS = Join-Path $PSHOME 'powershell.exe'
$srv = $null

function Assert($cond, [string]$que) { if (-not $cond) { throw "FALLO: $que" }; Write-Host "  ok  $que" -ForegroundColor Green }
function Invoke-Ps([string]$script, [string[]]$argumentos) {
    & $PS -NoProfile -ExecutionPolicy Bypass -File $script @argumentos | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "$(Split-Path -Leaf $script) $($argumentos -join ' ') termino con codigo $LASTEXITCODE" }
}
function Set-Texto([string]$ruta, [string]$texto) {
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $ruta) | Out-Null
    [System.IO.File]::WriteAllText($ruta, $texto)
}
function Invoke-Jugador {
    Invoke-Ps (Join-Path $Admin 'jugadores\app\trabajador.ps1') @('-Servidor', $Url, '-Datos', $Datos, '-Nombre', 'Prueba_1', '-Prueba')
}

try {
    Write-Host '== Sintaxis de los scripts'
    foreach ($f in Get-ChildItem -Path (Join-Path $Raiz 'admin\*.ps1'), (Join-Path $Raiz 'admin\panel\*.ps1'), (Join-Path $Raiz 'admin\jugadores\*.ps1'), (Join-Path $Raiz 'admin\jugadores\app\*.ps1')) {
        $err = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$err)
        Assert ($err.Count -eq 0) "$($f.Name) $($err | Select-Object -First 1)"
    }

    Write-Host '== Preparar'
    New-Item -ItemType Directory -Force -Path $Admin | Out-Null
    foreach ($n in 'admin.ps1', 'serve.ps1', 'origenes.json', 'panel', 'jugadores') {
        Copy-Item -LiteralPath (Join-Path $Raiz "admin\$n") -Destination $Admin -Recurse
    }
    if ($Bin) { Copy-Item -LiteralPath $Bin -Destination (Join-Path $Admin 'bin') -Recurse }
    Set-Texto (Join-Path $Pack 'mods\uno.jar') 'mod uno'
    Set-Texto (Join-Path $Pack 'mods\dos.jar') 'mod dos'
    Set-Texto (Join-Path $Pack 'mods\apagado.jar.disabled') 'no debe publicarse'
    Set-Texto (Join-Path $Pack 'config\a.toml') 'valor = 1'
    Set-Texto (Join-Path $Pack 'options.txt') 'fov:1'
    Set-Texto (Join-Path $Admin 'admin-config.json') (@{ PackDir = $Pack; PackName = 'Spiced Cider' } | ConvertTo-Json)
    $eng = Join-Path $Admin 'admin.ps1'
    Invoke-Ps $eng @('local', '-Auto')
    $cfg = Get-Content -LiteralPath (Join-Path $Admin 'admin-config.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $Url = $cfg.PublicUrl.Replace(':8080/', ":$Puerto/")

    Write-Host '== Primera version'
    Invoke-Ps $eng @('publicar', '-Auto', '-Mensaje', 'primera', '-Version', '1.0.0')
    $srv = Start-Process -FilePath $PS -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path $Admin 'serve.ps1')`" -Port $Puerto" -WindowStyle Hidden -PassThru
    Start-Sleep -Seconds 3
    Invoke-Jugador
    Assert (Test-Path -LiteralPath (Join-Path $Datos 'java\bin\javaw.exe')) 'Java instalado'
    Assert (Test-Path -LiteralPath (Join-Path $Datos 'freesm\freesmlauncher.exe')) 'Freesm instalado'
    Assert ((Get-Content -LiteralPath (Join-Path $Mc 'mods\uno.jar') -Raw) -eq 'mod uno') 'mod instalado'
    Assert (-not (Test-Path -LiteralPath (Join-Path $Mc 'mods\apagado.jar.disabled'))) 'lo desactivado no se publica'

    Write-Host '== Actualizacion'
    Set-Texto (Join-Path $Mc 'options.txt') 'fov:mio'
    Set-Texto (Join-Path $Pack 'mods\uno.jar') 'mod uno v2'
    Set-Texto (Join-Path $Pack 'mods\tres.jar') 'mod tres'
    Set-Texto (Join-Path $Pack 'options.txt') 'fov:2'
    Remove-Item -LiteralPath (Join-Path $Pack 'mods\dos.jar')
    Invoke-Ps $eng @('publicar', '-Auto', '-Mensaje', 'segunda')
    Invoke-Jugador
    Assert ((Get-Content -LiteralPath (Join-Path $Mc 'mods\uno.jar') -Raw) -eq 'mod uno v2') 'mod actualizado'
    Assert (Test-Path -LiteralPath (Join-Path $Mc 'mods\tres.jar')) 'mod nuevo descargado'
    Assert (-not (Test-Path -LiteralPath (Join-Path $Mc 'mods\dos.jar'))) 'mod quitado'
    Assert ((Get-Content -LiteralPath (Join-Path $Mc 'options.txt') -Raw) -eq 'fov:mio') 'los ajustes del jugador se respetan'
    Assert ((Get-Content -LiteralPath (Join-Path $Datos 'instalado.json') -Raw | ConvertFrom-Json).version -eq '1.0.1') 'version 1.0.1 instalada'

    Write-Host '== Paquete para jugadores'
    Invoke-Ps $eng @('jugadores', '-Auto')
    Assert (Test-Path -LiteralPath (Join-Path $Admin 'Spiced Cider - jugadores.zip')) 'zip creado'
    Write-Host 'TODO CORRECTO' -ForegroundColor Green
} catch {
    $log = Join-Path $Datos 'registro.txt'
    if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Tail 40 -Encoding UTF8 | Out-Host }
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 1
} finally {
    if ($srv) { Stop-Process -Id $srv.Id -Force -ErrorAction SilentlyContinue }
    Remove-Item -LiteralPath $T -Recurse -Force -ErrorAction SilentlyContinue
}
