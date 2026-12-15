# Crea Administrador.exe y launcher\Spiced Cider.exe a partir de programa.cs.
# Usa el compilador que ya trae Windows (.NET Framework 4): no hay que instalar nada.
#   powershell -ExecutionPolicy Bypass -File exe\compilar.ps1 [-Version 1.2.0]
param([string]$Version = '0.0.0', [string]$Destino = '')
$ErrorActionPreference = 'Stop'
$Raiz = Split-Path -Parent $PSScriptRoot
if (-not $Destino) { $Destino = $Raiz }
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $csc)) { throw "No encontré el compilador de .NET Framework 4: $csc" }
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('cider-exe-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp, (Join-Path $Destino 'launcher') -Force | Out-Null
try {
    # asInvoker: nunca pide permisos de administrador de Windows
    [System.IO.File]::WriteAllText("$tmp\app.manifest", @'
<?xml version="1.0" encoding="utf-8"?>
<assembly manifestVersion="1.0" xmlns="urn:schemas-microsoft-com:asm.v1">
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v3"><security><requestedPrivileges>
    <requestedExecutionLevel level="asInvoker" uiAccess="false"/>
  </requestedPrivileges></security></trustInfo>
</assembly>
'@)
    foreach ($p in @(
        @{ exe = 'Administrador.exe'; titulo = 'Spiced Cider - Administrador'; extra = '/define:ADMIN' }
        @{ exe = 'launcher\Spiced Cider.exe'; titulo = 'Spiced Cider'; extra = '/define:JUGADOR' }
    )) {
        $info = "using System.Reflection;`n[assembly: AssemblyTitle(`"$($p.titulo)`")]`n[assembly: AssemblyProduct(`"Spiced Cider`")]`n[assembly: AssemblyVersion(`"$Version.0`")]`n[assembly: AssemblyInformationalVersion(`"$Version`")]"
        [System.IO.File]::WriteAllText("$tmp\info.cs", $info)
        $sal = Join-Path $Destino $p.exe
        & $csc /nologo /target:winexe /optimize+ /codepage:65001 $p.extra "/out:$sal" "/win32icon:$Raiz\launcher\app\icono.ico" "/win32manifest:$tmp\app.manifest" `
            /r:System.IO.Compression.dll /r:System.IO.Compression.FileSystem.dll /r:System.Windows.Forms.dll "$PSScriptRoot\programa.cs" "$tmp\info.cs"
        if ($LASTEXITCODE -ne 0) { throw "No se pudo compilar $($p.exe)" }
        Write-Host "Creado: $sal"
    }
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
