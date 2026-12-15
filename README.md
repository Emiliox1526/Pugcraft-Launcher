# Pugcraft Launcher (Spiced Cider)

[![Pruebas](https://github.com/Emiliox1526/Pugcraft-Launcher/actions/workflows/pruebas.yml/badge.svg)](https://github.com/Emiliox1526/Pugcraft-Launcher/actions/workflows/pruebas.yml)

Launcher de Minecraft para Windows que mantiene a todos los jugadores de un servidor con el mismo modpack. El administrador pulsa **Publicar** y cada jugador recibe los cambios la próxima vez que pulsa **Jugar**. Funciona con cuentas premium (Microsoft) y sin premium.

*Windows Minecraft launcher that keeps every player on the same NeoForge modpack. The admin publishes from a panel; players update when they press Play. The interface and guides are in Spanish.*

## Descargar

En la [última versión](https://github.com/Emiliox1526/Pugcraft-Launcher/releases/latest):

| Quién eres | Archivo | Guía |
|---|---|---|
| Jugador | `Spiced-Cider-Jugadores-X.Y.Z.zip` | [Guía de jugadores](GUIA-JUGADORES.md) |
| Administrador | `Spiced-Cider-Admin-X.Y.Z.zip` | [Guía de administrador](GUIA-ADMIN.md) |

### Jugadores

1. Extrae el zip y abre **Spiced Cider.bat**.
2. Pega la dirección del servidor que te pasó el administrador (solo la primera vez).
3. Escribe tu nombre o elige cuenta premium, y pulsa **Instalar y jugar**.

### Administradores

1. Extrae el zip y abre `admin/ADMIN.bat`.
2. En **Ajustes** elige la carpeta de tu modpack y dónde se publica: este PC (solo para probar) o un VPS.
3. Escribe qué cambió y pulsa **Publicar**. La primera vez se descargan Java, Freesm y packwiz.

Para que entren otras personas necesitas un VPS con Ubuntu o Debian; `vps/instalar-vps.sh` lo prepara.

## Requisitos

- Windows 10 u 11 de 64 bits, con Edge o Chrome.
- Un modpack de NeoForge (por defecto, Minecraft 1.21.1). Las versiones se cambian en `admin/admin-config.json`.

## Seguridad

- La dirección del servidor lleva una parte secreta. No la pongas en el repositorio, en una release ni en un issue público.
- El launcher se actualiza desde esa dirección y ejecuta lo que recibe: usa solo la de un administrador de confianza. El VPS se instala con HTTP, sin cifrar; para más protección, ponle un dominio con HTTPS.
- Git ignora todo salvo el código: tu configuración, claves, cuentas y mods no se suben.

## Desarrollo

```powershell
powershell -ExecutionPolicy Bypass -File pruebas\prueba-completa.ps1
```

La prueba publica un modpack de mentira, lo instala como jugador y comprueba una actualización. No abre Minecraft.

**Sacar una versión:** añade una sección `## X.Y.Z` a [CHANGELOG.md](CHANGELOG.md), súbela a `main` y crea la etiqueta:

```powershell
git tag vX.Y.Z
git push origin vX.Y.Z
```

GitHub pasa las pruebas, crea los zip y publica la release. Esto es para versiones del launcher; los cambios del modpack se publican desde el panel.

Los programas y fuentes de otros autores están en [TERCEROS.md](TERCEROS.md). Este proyecto no está afiliado a Mojang ni a Microsoft.
