# Pugcraft: guía de administrador

Tú editas el modpack como siempre, en tu carpeta de Modrinth. Cuando quieras mandar una actualización abres **Administrador.exe**, escribes qué cambió y pulsas **Publicar**. Tus amigos la reciben sola la próxima vez que pulsen Jugar.

## Qué hay en esta carpeta

| Archivo | Para qué |
|---|---|
| `Administrador.exe` | Abre el panel (doble clic). `Administrador.exe consola` abre un menú de texto, por si el panel no abre |
| `launcher/` | El launcher de tus amigos |
| `admin/` | El programa del panel y tus datos: configuración, historial y copias |
| `vps/instalar-vps.sh` | Prepara el VPS, se ejecuta una sola vez |
| `servidor/` | El servidor de Minecraft, que se actualiza solo con cada publicación |

Todo lo que genera el panel (hashes, historial, avisos) se guarda en `admin/estado/`, y las versiones guardadas en `admin/copias/`. Si tienes tu propio Freesm en `admin/FreesmLauncher/`, se reparte ese; si no, se descarga la versión oficial.

## Entrar con contraseña

La primera vez que abras el panel te pide crear una contraseña, y después la pide cada vez que entras. No se guarda tal cual: en `admin/admin-config.json` solo queda una huella cifrada (PBKDF2-SHA256 con sal), que no se puede convertir otra vez en la contraseña. Se cambia en **Ajustes > Contraseña del administrador**.

**Desde el launcher.** Cuando ya abriste el panel una vez en tu PC, el launcher de jugadores muestra **Administrar** en la barra lateral. Abre el panel en la misma ventana, después de pedir la contraseña; **Volver al launcher** te devuelve al juego. Tus amigos no ven ese botón: el panel solo existe en tu PC.

**Si la olvidas.** Cierra el panel, abre `admin/admin-config.json` con el Bloc de notas, borra el bloque `"Clave"` y guarda. Al abrir el panel te pedirá crear una nueva.

La contraseña evita que otra persona que use tu PC entre al panel desde el launcher. No protege tus archivos: quien pueda abrir tus carpetas puede leer o cambiar la configuración.

## El panel

**Publicar.** Compara tu carpeta del modpack con lo último que publicaste y lista lo que cambió: archivos nuevos, cambiados y los que se quitarán a tus jugadores. Escribe un mensaje corto (lo verán tus jugadores en Novedades) y pulsa **Publicar**. Si quieres un número de versión distinto al que sugiere, pulsa «Elegir otro número».

Los mods aparecen con su nombre. **Escribirlo con los cambios** redacta el mensaje por ti. Si hay dos archivos del mismo mod, sale un aviso rojo: quita el viejo antes de publicar.

**Historial.** Todo lo publicado, con su mensaje. **Volver a esta versión** publica otra vez los archivos de esa versión, con un número nuevo. Tu carpeta del modpack no cambia, así que corrige allí el problema antes de volver a publicar. Se guardan las últimas 5 versiones publicadas desde la 1.1.0 del launcher; el número se cambia en Ajustes. La primera copia ocupa lo mismo que tu modpack; las siguientes, solo lo que cambió.

**Comunidad.** Anuncio, mantenimiento, dirección del servidor de Minecraft, Discord, página web y normas. **Publicar para todos** lo envía al momento, sin sacar una versión nueva. Para anunciar cada versión en Discord, crea un webhook en tu canal y pégalo aquí. En modo de prueba no se avisa en Discord.

**Jugadores.**
- *Programa para tus amigos:* crea `admin/Pugcraft.exe`, un solo archivo con la dirección de tu servidor dentro. Pásalo por Discord o Drive; Gmail no deja enviar archivos `.exe`. No lo subas a un sitio público.
- *Servidor:* en modo de prueba, enciende o apaga el servidor local. Con VPS, comprueba la conexión.
- *Probar como un amigo:* abre el launcher con una instalación aparte, como si entrara alguien nuevo. No toca tu juego.
- *Launcher en el servidor:* sube el launcher y sus herramientas (también se sube solo al publicar).

**Ajustes.** Carpeta del modpack, dónde se publica (este PC o un VPS) y datos del VPS.

## Probar primero en tu PC (sin VPS)

1. Abre **Administrador.exe**. Si aparece un punto blanco en Ajustes, entra y pulsa **Usar el modo de prueba**.
2. En **Publicar** pulsa **Publicar** con el mensaje «primera versión». Copia todo el pack a `admin/web`; la primera vez tarda un rato.
3. En **Jugadores** pulsa **Probar como un amigo**. Se abre el launcher de los jugadores: pon un nombre, pulsa Instalar y jugar, y espera. La primera vez descarga Java, Freesm y los mods desde tu propio PC.
4. Prueba una actualización: cambia o quita un mod en tu carpeta de Modrinth, publica, y vuelve a pulsar Jugar en la ventana de prueba. Debe bajar solo lo que cambió.

## Con VPS

### Paso 1: la clave (en tu PC, una vez)

En **Ajustes** elige **En un VPS** y pulsa **Guardar y probar conexión** sin rellenar nada. Se crea la clave y aparece su texto (`ssh-ed25519 ...`). Pulsa **Copiar clave**.

Si dice que no encuentra `ssh`, activa **Cliente OpenSSH** en Configuración de Windows > Aplicaciones > Características opcionales.

### Paso 2: preparar el VPS (una vez)

Necesitas un VPS con Ubuntu o Debian y acceso como root.

1. Sube `vps/instalar-vps.sh` al VPS.
2. Ejecútalo con tu clave entre comillas:
   ```
   sudo bash instalar-vps.sh "ssh-ed25519 AAAA... pugcraft-admin"
   ```
3. Al final imprime la **URL pública**, la **carpeta** y el usuario `pugcraft`.

La URL lleva una parte secreta al azar. Funciona como contraseña del pack: compártela solo con tus amigos. Si vuelves a ejecutar el script, la URL no cambia.

### Paso 3: terminar los Ajustes

En **Ajustes > En un VPS** rellena la IP, la carpeta y la dirección pública y pulsa **Guardar y probar conexión**. Debe decir «Conexión correcta».

### Paso 4: publicar y repartir

1. **Publicar**. La primera subida es de todo el pack (y del launcher, unos 120 MB); después solo sube lo que cambió.
2. **Jugadores > Crear programa**, y pasa el `.exe` resultante a tus amigos. Ya lleva la dirección del servidor. También pueden bajar el launcher desde GitHub y pegar la dirección pública la primera vez.

Al cambiar de modo (este PC / VPS) la próxima publicación vuelve a subir todo. Hay que crear de nuevo el programa para tus amigos, porque lleva la dirección del servidor.

## El servidor de Minecraft

La carpeta `servidor` tiene lo necesario para que el servidor siga siempre al modpack. Cópiala en el PC con Windows donde vaya a estar el servidor y abre `Iniciar servidor.cmd`.

- La primera vez pide la dirección del modpack, la misma que usa el launcher, y la guarda en `servidor.json`. También instala NeoForge.
- Cada vez que se abre, copia del modpack publicado los mods, `config` y `defaultconfigs` nuevos. Lo que ya no está en el modpack se quita.
- Mientras está abierto, mira cada minuto si publicaste otra versión. Si es así, avisa en el chat, espera un minuto, se cierra y vuelve a abrirse ya actualizado.
- Los mods que solo funcionan en el juego del jugador van a `mods-solo-cliente`. La lista está en `solo-cliente.txt` (un modId por línea). Si un mod nuevo hace fallar el arranque por ser de jugador, se añade solo a la lista y se vuelve a intentar.
- Los mods que según su página de Modrinth no sirven en un servidor (gráficos, menús, sonidos, interfaz) tampoco se cargan en él: van a `mods-solo-cliente`. Para cargarlos todos igualmente, pon `"todosLosMods": true` en `servidor.json`.
- Si cambias a mano un archivo de configuración del servidor, se respeta hasta que el modpack traiga otra versión de ese mismo archivo.
- Para avisar y cerrarse usa la consola remota de Minecraft (rcon), con una clave aleatoria en `server.properties`. En un VPS, no abras el puerto 25575 en el cortafuegos.
- Para apagarlo, escribe `stop` en su ventana.

## Cómo reciben tus amigos las cosas

- **Cambios del modpack:** al pulsar Jugar, el launcher compara con el servidor y baja solo lo que cambió.
- **Cambios del launcher** (ventana, correcciones): cada vez que lo abren se actualiza solo desde el servidor. No hay que reenviar el zip.
- **Java y Freesm:** se instalan solos la primera vez, desde tu servidor. Tus amigos no tienen que instalar nada.

## Qué se publica del modpack

Lo que está en `Include` dentro de `admin/admin-config.json`: `mods`, `config`, `defaultconfigs`, `resourcepacks`, `shaderpacks` y `options.txt`.

- No se publican los jars `.disabled`, `config/spark` ni los `.log`/`.bak` (lista `Exclude`).
- Nunca se tocan los mundos, capturas ni logs de tus amigos.
- `options.txt` solo se instala la primera vez (lista `Preserve`). Así cada amigo conserva sus teclas y ajustes de gráficos.

## Cambiar la versión de NeoForge

Cámbiala en **Ajustes** y publica junto con algún cambio del modpack. El instalador actualiza la versión de NeoForge en la instancia de cada amigo.

## Actualizar el panel

Descarga el nuevo `Pugcraft-Admin` de GitHub, cierra el panel y copia el contenido sobre tu carpeta, reemplazando archivos. Tu configuración y tu historial se conservan. Después publica, o usa **Jugadores > Launcher en el servidor**, para que tus amigos reciban el launcher nuevo.

## Si algo sale mal

- **La subida falla:** los jugadores siguen viendo la versión anterior (el índice se publica al final). Pulsa Publicar otra vez.
- **Una versión salió mal:** en Historial pulsa **Volver a esta versión** en la anterior.
- **A un amigo no le funciona:** pídele que pulse **Crear informe** en los Ajustes de su launcher y te mande el archivo. No incluye su usuario de Windows ni la dirección secreta.
- **Perdiste la carpeta `estado/`:** en Ajustes > Avanzado pulsa **Volver a subir todo** y publica.
- **Cambiaste el Java o Freesm de `FreesmLauncher`:** en Ajustes > Avanzado pulsa **Volver a preparar Java y Freesm**.
- **El panel no abre:** usa `Administrador.exe consola`, y mira `admin/estado/panel-error.txt`.
- **El VPS está caído:** a tus amigos el launcher les dice que no hay conexión y abre la versión que ya tienen instalada.

## Más adelante

- El servidor de Minecraft en el VPS, que usará este mismo pack.
- Cuentas no premium con contraseña: un servidor de autenticación como Drasl, que Freesm soporta.

### En Linux o en un panel como Crafty

`servidor/pugcraft-servidor.py` hace lo mismo que `iniciar.ps1` en cualquier sistema con Python 3: `python3 pugcraft-servidor.py`. Si el panel solo deja arrancar `java -jar vanilla.jar`, compila `servidor/arranque/Arranque.java` como `vanilla.jar` y ponlo en la carpeta del servidor: abre `pugcraft-servidor.py` (o NeoForge directamente si no hay Python) y le pasa la consola del panel. La memoria del servidor se fija en `user_jvm_args.txt` (por ejemplo `-Xmx5G`), no en el comando del panel.
