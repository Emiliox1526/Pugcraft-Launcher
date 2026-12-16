# Prueba de principio a fin con un modpack de mentira, en una carpeta aparte:
# publica, instala como un jugador, cambia el modpack, publica otra vez y actualiza.
# No abre Minecraft ni toca tu configuracion. -Bin reutiliza herramientas ya descargadas.
param([string]$Bin = '', [int]$Puerto = 18080)
$ErrorActionPreference = 'Stop'
$Raiz = Split-Path -Parent $PSScriptRoot
$base = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { [System.IO.Path]::GetTempPath() }
$T = Join-Path $base ('pugcraft-prueba-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$Admin = Join-Path $T 'admin'; $App = Join-Path $T 'launcher\app'; $Pack = Join-Path $T 'modpack'; $Datos = Join-Path $T 'jugador'
$Mc = Join-Path $Datos 'freesm\instances\Pugcraft\.minecraft'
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
    Invoke-Ps (Join-Path $App 'trabajador.ps1') @('-Servidor', $Url, '-Datos', $Datos, '-Nombre', 'Prueba_1', '-Prueba')
}

try {
    Write-Host '== Sintaxis de los scripts'
    foreach ($f in Get-ChildItem -Path (Join-Path $Raiz 'admin'), (Join-Path $Raiz 'launcher') -Recurse -Filter *.ps1 | Where-Object { $_.FullName -notmatch 'FreesmLauncher|\\web\\|\\copias\\' }) {
        $err = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$err)
        Assert ($err.Count -eq 0) "$($f.Name) $($err | Select-Object -First 1)"
    }

    Write-Host '== Preparar'
    New-Item -ItemType Directory -Force -Path $Admin | Out-Null
    foreach ($n in 'admin.ps1', 'panel.ps1', 'panel.html', 'origenes.json') { Copy-Item -LiteralPath (Join-Path $Raiz "admin\$n") -Destination $Admin }
    Copy-Item -LiteralPath (Join-Path $Raiz 'launcher') -Destination $T -Recurse
    & (Join-Path $Raiz 'exe\compilar.ps1') -Destino $T
    Assert (Test-Path -LiteralPath (Join-Path $T 'Administrador.exe')) 'Administrador.exe compilado'
    if ($Bin) { Copy-Item -LiteralPath $Bin -Destination (Join-Path $Admin 'bin') -Recurse }
    Set-Texto (Join-Path $Pack 'mods\uno.jar') 'mod uno'
    Set-Texto (Join-Path $Pack 'mods\dos.jar') 'mod dos'
    Set-Texto (Join-Path $Pack 'mods\apagado.jar.disabled') 'no debe publicarse'
    Set-Texto (Join-Path $Pack 'config\a.toml') 'valor = 1'
    Set-Texto (Join-Path $Pack 'options.txt') 'fov:1'
    Set-Texto (Join-Path $Admin 'admin-config.json') (@{ PackDir = $Pack; PackName = 'Pugcraft'; Comunidad = @{ servidor = 'play.ejemplo.com'; aviso = 'Hola' } } | ConvertTo-Json)
    $eng = Join-Path $Admin 'admin.ps1'
    Invoke-Ps $eng @('local', '-Auto')
    $cfg = Get-Content -LiteralPath (Join-Path $Admin 'admin-config.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $Url = $cfg.PublicUrl.Replace(':8080/', ":$Puerto/")

    Write-Host '== Primera version'
    Invoke-Ps $eng @('publicar', '-Auto', '-Mensaje', 'primera', '-Version', '1.0.0')
    $srv = Start-Process -FilePath $PS -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$eng`" servir -Puerto $Puerto" -WindowStyle Hidden -PassThru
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

    Write-Host '== Comunidad, mods repetidos y vuelta atras'
    $web = Join-Path $cfg.LocalDir 'comunidad.json'
    Assert ((Get-Content -LiteralPath $web -Raw | ConvertFrom-Json).aviso -eq 'Hola') 'anuncio publicado'
    Assert ((@((Get-Content -LiteralPath $web -Raw | ConvertFrom-Json).mods | ForEach-Object { $_.n }) -join ',') -eq 'tres,uno') 'lista de mods publicada'
    foreach ($n in 'lib-1', 'lib-2') {
        Set-Texto (Join-Path $T "jar\$n\META-INF\neoforge.mods.toml") "[[mods]]`nmodId=`"lib`"`nversion=`"1`"`ndisplayName=`"Libreria`"`n"
        Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
        $z = [System.IO.Compression.ZipFile]::Open((Join-Path $Pack "mods\$n.jar"), 'Create')
        [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($z, (Join-Path $T "jar\$n\META-INF\neoforge.mods.toml"), 'META-INF/neoforge.mods.toml'); $z.Dispose()
    }
    Invoke-Ps $eng @('cambios', '-Auto', '-Tarea')
    $cam = Get-Content -LiteralPath (Join-Path $Admin 'estado\cambios.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert ($cam.mods.repetidos.Count -eq 1 -and $cam.mods.repetidos[0].n -eq 'Libreria') 'detecta mods repetidos'
    Invoke-Ps $eng @('restaurar', '-Auto', '-Restaurar', '1.0.0')
    Invoke-Jugador
    Assert ((Get-Content -LiteralPath (Join-Path $Mc 'mods\uno.jar') -Raw) -eq 'mod uno') 'vuelve el mod anterior'
    Assert (Test-Path -LiteralPath (Join-Path $Mc 'mods\dos.jar')) 'vuelve el mod quitado'
    Assert (-not (Test-Path -LiteralPath (Join-Path $Mc 'mods\tres.jar'))) 'se va el mod nuevo'
    Assert ((Get-Content -LiteralPath (Join-Path $Pack 'mods\uno.jar') -Raw) -eq 'mod uno v2') 'la carpeta del administrador no cambia'

    Write-Host '== Programa para jugadores'
    Invoke-Ps $eng @('jugadores', '-Auto')
    $exe = Join-Path $T 'Descargas\programa.exe'
    New-Item -ItemType Directory -Path (Split-Path -Parent $exe) | Out-Null
    Copy-Item -LiteralPath (Join-Path $Admin 'Pugcraft.exe') -Destination $exe
    $antes = $env:LOCALAPPDATA; $env:LOCALAPPDATA = Join-Path $T 'local'
    $inst = Join-Path $env:LOCALAPPDATA 'Pugcraft\launcher'
    function Invoke-Programa([string]$ruta) {
        $p = Start-Process -FilePath $ruta -ArgumentList '-SoloActualizar' -PassThru
        if (-not $p.WaitForExit(60000)) { $p.Kill(); throw 'El programa no termino.' }
        Assert ($p.ExitCode -eq 0) "$(Split-Path -Leaf $ruta) termina bien"
    }
    # instalacion hecha con el nombre anterior: se conserva lo descargado
    $vieja = Join-Path $env:LOCALAPPDATA 'SpicedCider'
    $mundo = 'freesm\instances\SpicedCider\.minecraft\saves\mundo.txt'
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent (Join-Path $vieja $mundo)) | Out-Null
    Set-Texto (Join-Path $vieja $mundo) 'mi mundo'
    try {
        Invoke-Programa $exe
        Assert ((Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA "Pugcraft\$mundo")) -and -not (Test-Path -LiteralPath $vieja)) 'conserva la instalacion con el nombre anterior'
        . (Join-Path $App 'servidor.ps1')
        Assert ((Get-InstId (Join-Path $env:LOCALAPPDATA 'Pugcraft\freesm')) -eq 'SpicedCider') 'sigue usando la carpeta del juego que ya existia'
        Assert ((Get-Content -LiteralPath (Join-Path $inst 'servidor.json') -Raw | ConvertFrom-Json).url -eq $cfg.PublicUrl.TrimEnd('/')) 'lleva la direccion del servidor'
        foreach ($f in [System.IO.Directory]::GetFiles($App, '*', 'AllDirectories')) {
            $r = $f.Substring($App.Length + 1)
            if ((Get-FileHash -LiteralPath $f).Hash -ne (Get-FileHash -LiteralPath (Join-Path $inst "app\$r")).Hash) { throw "FALLO: $r llego distinto" }
        }
        Assert $true 'instala el launcher completo'
        # la copia instalada se actualiza desde el servidor y abrirla otra vez no deshace la actualizacion
        Set-Texto (Join-Path $inst 'servidor.json') (@{ url = $Url.TrimEnd('/') } | ConvertTo-Json)
        Add-Content -LiteralPath (Join-Path $App 'ui\base.css') -Value '/* nuevo */'
        Invoke-Ps $eng @('launcher', '-Auto')
        Remove-Item -LiteralPath $exe
        Invoke-Programa (Join-Path $inst 'Pugcraft.exe')
        Assert ((Get-Content -LiteralPath (Join-Path $inst 'app\ui\base.css') -Raw) -match 'nuevo') 'se actualiza desde el servidor'
        Stop-Process -Id $srv.Id -Force; $srv = $null
        Invoke-Programa (Join-Path $inst 'Pugcraft.exe')
        Assert ((Get-Content -LiteralPath (Join-Path $inst 'app\ui\base.css') -Raw) -match 'nuevo') 'sin servidor conserva la actualizacion'
    } finally { $env:LOCALAPPDATA = $antes }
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
