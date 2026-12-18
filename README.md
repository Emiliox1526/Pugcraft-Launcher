# Pugcraft Launcher

[![Pruebas](https://github.com/Emiliox1526/Pugcraft-Launcher/actions/workflows/principal.yml/badge.svg)](https://github.com/Emiliox1526/Pugcraft-Launcher/actions/workflows/principal.yml)

Launcher de Minecraft para Windows que mantiene a todos los jugadores de un servidor con el mismo modpack. El administrador pulsa **Publicar** y cada jugador recibe los cambios la próxima vez que pulsa **Jugar**. Funciona con cuentas premium (Microsoft) y sin premium.

*Windows Minecraft launcher that keeps every player on the same NeoForge modpack. The admin publishes from a panel; players update when they press Play. The interface and guides are in Spanish.*

![Launcher de los jugadores](docs/launcher.jpg)

## Qué hace

**Para los jugadores:** instala todo solo, se actualiza al jugar, muestra quién está conectado, entra directo al servidor, enseña anuncios, normas, la lista de mods y las capturas, y crea un informe cuando algo falla.

**Para el administrador:** entra desde el mismo launcher con una contraseña, publica con un botón, resume qué mods cambiaron, avisa si hay mods repetidos, vuelve a una versión anterior, pone el servidor en mantenimiento y anuncia cada versión en Discord.

![Panel del administrador](docs/panel.png)

## Descargar

En la [última versión](https://github.com/Emiliox1526/Pugcraft-Launcher/releases/latest):

| Quién eres | Archivo | Guía |
|---|---|---|
| Jugador | [`Pugcraft.exe`](https://github.com/Emiliox1526/Pugcraft-Launcher/releases/latest/download/Pugcraft.exe) | [Guía de jugadores](docs/jugadores.md) |
| Administrador | [`Pugcraft-Admin.zip`](https://github.com/Emiliox1526/Pugcraft-Launcher/releases/latest/download/Pugcraft-Admin.zip) | [Guía de administrador](docs/administrador.md) |

### Jugadores

1. Descarga y abre **Pugcraft.exe**. No hay que extraer ni instalar nada.
2. Pega la dirección del servidor que te pasó el administrador (solo la primera vez).
3. Escribe tu nombre o elige cuenta premium, y pulsa **Instalar y jugar**.

### Administradores

1. Extrae el zip y abre **Administrador.exe**.
2. En **Ajustes** elige la carpeta de tu modpack y dónde se publica: este PC (solo para probar) o un VPS.
3. Escribe qué cambió y pulsa **Publicar**. La primera vez se descargan Java, Freesm y packwiz.

Para que entren otras personas necesitas un VPS con Ubuntu o Debian; `vps/instalar-vps.sh` lo prepara.

## Requisitos

- Windows 10 u 11 de 64 bits, con Edge o Chrome.
- Un modpack de NeoForge (por defecto, Minecraft 1.21.1). Las versiones se cambian en **Ajustes**.

## Seguridad

- Los `.exe` no tienen firma digital, así que Windows avisa la primera vez: **Más información** > **Ejecutar de todas formas**. Cada release trae `SHA256SUMS.txt` para comprobar la descarga.
- La dirección del servidor lleva una parte secreta. No la pongas en el repositorio, en una release ni en un issue público.
- El launcher se actualiza desde esa dirección y ejecuta lo que recibe: usa solo la de un administrador de confianza. El VPS se instala con HTTP, sin cifrar; para más protección, ponle un dominio con HTTPS.
- Git ignora todo salvo el código: tu configuración, claves, cuentas y mods no se suben.

## Desarrollo

| Carpeta | Contenido |
|---|---|
| `launcher/` | Lo que reciben los jugadores. `app/servidor.ps1` y `app/ui/base.css` los usa también el panel |
| `admin/` | El motor que publica (`admin.ps1`) y la ventana del panel (`panel.ps1`, `panel.html`) |
| `exe/` | Código de los dos programas (`programa.cs`) y cómo se compilan |
| `vps/` | Instalador del servidor web |
| `servidor/` | Servidor de Minecraft que se actualiza con cada publicación |
| `docs/` | Guías |
| `.github/` | Prueba completa, empaquetado y releases |

Los `.exe` no están en el repositorio: se compilan con lo que ya trae Windows. Si clonas el código, hazlo una vez:

```powershell
powershell -ExecutionPolicy Bypass -File exe\compilar.ps1
```

Para probarlo todo:

```powershell
powershell -ExecutionPolicy Bypass -File .github\prueba.ps1
```

La prueba publica un modpack de mentira, lo instala como jugador, lo actualiza y vuelve a la versión anterior. No abre Minecraft.

**Sacar una versión:** añade una sección `## X.Y.Z` a [CHANGELOG.md](CHANGELOG.md), súbela a `main` y crea la etiqueta:

```powershell
git tag vX.Y.Z
git push origin vX.Y.Z
```

GitHub pasa las pruebas, crea los programas y publica la release. Esto es para versiones del launcher; los cambios del modpack se publican desde el panel.

## Software de terceros

El panel descarga estos programas de sus páginas oficiales; las versiones exactas están en `admin/origenes.json`: [Freesm Launcher](https://github.com/FreesmTeam/FreesmLauncher) (GPL-3.0), [Eclipse Temurin](https://github.com/adoptium/temurin-build) (GPL-2.0 con Classpath Exception) y [packwiz-installer](https://github.com/packwiz) (MIT). La fuente Rubik se incluye con licencia [SIL OFL 1.1](launcher/app/ui/fonts/OFL.txt).

Este proyecto no está afiliado a Mojang ni a Microsoft.
