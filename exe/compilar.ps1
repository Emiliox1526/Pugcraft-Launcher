# Crea Administrador.exe y launcher\Pugcraft.exe a partir de programa.cs.
# Usa el compilador que ya trae Windows (.NET Framework 4): no hay que instalar nada.
#   powershell -ExecutionPolicy Bypass -File exe\compilar.ps1 [-Version 1.2.0]
# Con -Carga (un .zip con el launcher) y -Salida crea solo el Pugcraft.exe para repartir, con el zip dentro
# como recurso de .NET (lo usa New-ProgramaJugador).
param([string]$Version = '0.0.0', [string]$Destino = '', [string]$Carga = '', [string]$Salida = '')
$ErrorActionPreference = 'Stop'
$Raiz = Split-Path -Parent $PSScriptRoot
if (-not $Destino) { $Destino = $Raiz }
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $csc)) { throw "No encontré el compilador de .NET Framework 4: $csc" }
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('pugcraft-exe-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
if (-not $Carga) { New-Item -ItemType Directory -Path (Join-Path $Destino 'launcher') -Force | Out-Null }
try {
    # asInvoker: nunca pide permisos de administrador de Windows
    [System.IO.File]::WriteAllText("$tmp\app.manifest", @'
<?xml version="1.0" encoding="utf-8"?>
<assembly manifestVersion="1.0" xmlns="urn:schemas-microsoft-com:asm.v1">
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v3"><security><requestedPrivileges>
    <requestedExecutionLevel level="asInvoker" uiAccess="false"/>
  </requestedPrivileges></security></trustInfo>
  <compatibility xmlns="urn:schemas-microsoft-com:compatibility.v1"><application>
    <supportedOS Id="{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}"/>
  </application></compatibility>
</assembly>
'@)
    $lista = if ($Carga) {
        @(@{ exe = $Salida; titulo = 'Pugcraft'; desc = 'Launcher de Minecraft de Pugcraft'; extra = @('/define:JUGADOR', "/resource:$Carga,carga.zip") })
    } else { @(
        @{ exe = 'Administrador.exe'; titulo = 'Pugcraft - Administrador'; desc = 'Panel de administración de Pugcraft'; extra = @('/define:ADMIN') }
        @{ exe = 'launcher\Pugcraft.exe'; titulo = 'Pugcraft'; desc = 'Launcher de Minecraft de Pugcraft'; extra = @('/define:JUGADOR') }
    ) }
    foreach ($p in $lista) {
        # datos que Windows muestra en Propiedades > Detalles
        $info = @(
            'using System.Reflection;'
            "[assembly: AssemblyTitle(`"$($p.desc)`")]"
            "[assembly: AssemblyDescription(`"$($p.desc)`")]"
            '[assembly: AssemblyCompany("Pugcraft")]'
            '[assembly: AssemblyProduct("Pugcraft")]'
            "[assembly: AssemblyCopyright(`"Pugcraft $((Get-Date).Year)`")]"
            "[assembly: AssemblyVersion(`"$Version.0`")]"
            "[assembly: AssemblyFileVersion(`"$Version.0`")]"
            "[assembly: AssemblyInformationalVersion(`"$Version`")]"
        ) -join "`n"
        [System.IO.File]::WriteAllText("$tmp\info.cs", $info)
        $sal = if ([System.IO.Path]::IsPathRooted($p.exe)) { $p.exe } else { Join-Path $Destino $p.exe }
        & $csc /nologo /target:winexe /optimize+ /codepage:65001 @($p.extra) "/out:$sal" "/win32icon:$Raiz\launcher\app\icono.ico" "/win32manifest:$tmp\app.manifest" `
            /r:System.IO.Compression.dll /r:System.IO.Compression.FileSystem.dll /r:System.Windows.Forms.dll "$PSScriptRoot\programa.cs" "$tmp\info.cs"
        if ($LASTEXITCODE -ne 0) { throw "No se pudo compilar $($p.exe)" }
        Write-Host "Creado: $sal"
    }
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
