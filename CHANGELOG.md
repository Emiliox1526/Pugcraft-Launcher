# Cambios

## 1.7.16

**Launcher y administrador**

- Funciona con Minecraft 26.x y NeoForge 26.x: el panel prepara el Java que pide cada versión (Java 25 para la 26.x, Java 21 para la 1.21.1) y el launcher ya no fija una versión vieja de LWJGL.
- Se puede publicar un modpack vacío (solo NeoForge, sin mods) la primera vez.

## 1.7.15

**Administrador**

- El servidor de descargas atiende a varios jugadores a la vez. Antes, una descarga atascada (un jugador con mala conexión) lo dejaba colgado y a los demás les salía "No se pudo conectar con el servidor".

## 1.7.14

**Launcher**

- `Pugcraft.exe` lleva ahora el launcher dentro como recurso normal de .NET, no pegado al final del archivo, que es lo que más hacía desconfiar a los antivirus. También lleva nombre, descripción, empresa y versión en Propiedades > Detalles.

## 1.7.13

**Servidor de Minecraft**

- Chat de voz sin abrir puertos: con `"playit": true` en `servidor.json`, el servidor de Linux abre solo un túnel gratis de playit.gg hacia el chat de voz. La primera vez muestra en la consola un enlace para enlazarlo con tu cuenta de playit.gg; la clave se queda en el servidor.

## 1.7.12

**Servidor de Minecraft**

- Si el chat de voz está configurado en el puerto del juego (o en -1), el servidor lo pasa solo al 24454: en ese puerto choca con Sable y Java se cerraba nada más arrancar.

## 1.7.11

**Servidor de Minecraft**

- Se vuelve a apartar del servidor lo que Modrinth marca como «solo cliente» (gráficos, menús, sonidos), porque con los 339 mods el servidor de Crafty se quedaba sin memoria y se cerraba nada más arrancar. Siguen quedándose los que abren un canal de red (como Loot Journal), que son los que el juego exige. Con `"todosLosMods": true` en `servidor.json` se llevan todos.

## 1.7.10

**Servidor de Minecraft**

- El servidor lleva los mismos mods que el juego de los jugadores. Ya no quita los que Modrinth marca como «solo cliente»: eso dejaba al servidor sin piezas que el juego espera y causaba desconexiones y clics que no funcionaban. Solo se apartan los de `solo-cliente.txt` y los que de verdad no le dejan arrancar (eso sigue siendo automático). Quien prefiera el comportamiento anterior puede poner `"quitarModsDeCliente": true` en `servidor.json`.

## 1.7.9

**Servidor de Minecraft**

- Los mods que Modrinth marca como «no hacen nada en el servidor» se quedan igualmente si abren un canal de red (por ejemplo Loot Journal): sin ellos, el juego del jugador no deja entrar («This channel is missing on the server side»).
- En Linux, si el servidor no llega a arrancar, espera a la siguiente versión del modpack y lo vuelve a intentar solo.

## 1.7.8

**Jugadores**

- Jugar abre el juego mucho antes: si ya tienes la última versión del modpack, no se revisan los ~12.000 archivos uno a uno (Reparar sí lo hace), y el motor del juego ya no repite esa revisión al abrirse. En una prueba, de pulsar Jugar a abrirse Minecraft pasó de unos 3 minutos a 33 segundos.

## 1.7.7

**Jugadores**

- Una consulta al servidor que se quedaba colgada (por ejemplo, al encender el PC sin red todavía) dejaba el launcher en «sin conexión» hasta cerrarlo. Ahora se da por fallida a los 20 segundos y se vuelve a intentar.

## 1.7.6

**Jugadores**

- Las notas de versión son ahora una línea de tiempo: fecha, título, etiquetas con cuántos mods entran, se actualizan o salen, y la lista de mods al desplegar.

## 1.7.5

**Jugadores**

- Nueva portada en la pestaña Jugar: el dibujo «Reunión Anual 2» de la comunidad, entero y sin recortar.

## 1.7.4

**Jugadores**

- Al cerrar la ventana, el launcher ya se apaga (unos 12 segundos después). Antes se quedaba abierto y escondido, y a veces no dejaba volver a abrirlo.
- Si vuelves a abrir Pugcraft justo cuando se está apagando, se abre uno nuevo en vez de quedarse sin ventana.

## 1.7.3

**Jugadores**

- El juego ya no depende de meta.freesmlauncher.org para abrirse: en modo local, cada publicación deja junto al modpack una copia de los datos de versiones de Minecraft, NeoForge y LWJGL, y el launcher los lee de ahí. Si la copia no está, se usa el servidor de Freesm como antes.

## 1.7.2

**Jugadores**

- Si el juego no llega a abrirse, el informe trae ahora lo que dijo el motor del juego (Freesm) antes de cerrarse.
- El servidor vuelve a tener los mods de jugador que exige el juego para entrar (EMI y los demás); solo queda fuera Shatterpoint.

## 1.7.1

**Administrador**

- En modo local con una dirección pública delante (por ejemplo Tailscale Funnel), el launcher del administrador también enciende solo el servidor de descargas de este PC.

**Servidor de Minecraft**

- Fuera del servidor: Shatterpoint (lo tumbaba cada vez que una criatura recibía daño).

## 1.7.0

**Servidor de Minecraft**

- El servidor funciona también en Linux y en paneles como Crafty (`pugcraft-servidor.py`, con Python 3). Si el panel no deja cambiar el comando de arranque, un `vanilla.jar` de Pugcraft abre el servidor de NeoForge en su lugar. Si falta Java 21 en Linux, se descarga solo.

## 1.6.6

**Jugadores**

- Arreglado: en un PC donde nunca se había instalado Pugcraft, el juego se quedaba en "Abriendo Minecraft" y fallaba a los 30 minutos. El motor del juego mostraba escondido su asistente de primera vez. Ya no lo muestra, y si aparece otra ventana parecida Pugcraft lo dice en vez de esperar.
- Si el administrador cambia la versión de Minecraft o NeoForge, el juego de los jugadores se actualiza a ella.

**Administrador**

- Cambiar Minecraft o NeoForge en Ajustes cuenta como un cambio que hay que publicar, aunque los archivos sean los mismos.

## 1.6.5

**Servidor de Minecraft**

- El servidor ya no carga los mods que no le sirven: los que en Modrinth están marcados como solo para el jugador (gráficos, menús, sonidos, interfaz). Con el modpack actual pasa de 307 a 234 mods. Los jugadores los siguen teniendo en su juego. Para cargarlos todos, `"todosLosMods": true` en `servidor.json`.

## 1.6.4

**Servidor de Minecraft**

- Si el servidor se cae o se congela estando en marcha, se vuelve a abrir solo a los 10 segundos y dice dónde está el informe del fallo. Si se cae 4 veces en 30 minutos se deja apagado para que lo revises.

## 1.6.3

**Servidor de Minecraft**

- El servidor lleva los mismos mods que el juego de los jugadores. Solo se apartan los que de verdad no lo dejan arrancar (con el modpack actual, 15 de 322, como Sodium, Controlify o Continuity); el servidor los detecta solo al arrancar y los anota en `solo-cliente.txt`. Los que antes se apartaban de más vuelven solos al servidor.

## 1.6.2

**Servidor de Minecraft**

- Arreglado: un mod que estaba en el servidor pero no en el modpack (por ejemplo, uno que desactivaste) no dejaba entrar a los jugadores ("Incompatible client"). Ahora el servidor tiene exactamente los mods del modpack; los demás se guardan en `mods-fuera-del-modpack`.

## 1.6.1

**Jugadores**

- Arreglado: con poca memoria libre, el juego se quedaba en "Abriendo Minecraft" porque el motor del juego esperaba una respuesta a un aviso escondido. Ya no pregunta, y si el motor se para en cualquier aviso, Pugcraft lo dice en vez de quedarse esperando.

## 1.6.0

**Servidor de Minecraft**

- Nueva carpeta `servidor`: el servidor se abre con `Iniciar servidor.cmd` y antes de abrirse copia del modpack publicado los mods y la configuración nuevos. La primera vez instala NeoForge solo.
- Cuando publicas una versión, el servidor lo nota en un minuto: avisa en el chat, se reinicia y vuelve con los mods nuevos.
- Los mods que solo sirven en el juego del jugador (Sodium, sombras, animaciones...) se dejan fuera del servidor. Si uno nuevo lo hace fallar al arrancar, se aparta solo y se vuelve a intentar.
- Tus cambios en la configuración del servidor se respetan hasta que el modpack cambie ese mismo archivo.

## 1.5.6

**Jugadores**

- El juego abre en el menú principal, ya no entra directo al servidor. El servidor de la comunidad aparece en Multijugador sin tener que añadirlo (se respetan los servidores que ya tengas).
- Quien quiera entrar directo puede activarlo en Ajustes.

## 1.5.5

**Jugadores**

- Abrir Pugcraft cuando ya está abierto muestra su ventana, en vez de no hacer nada.
- Si un Pugcraft anterior se quedó colgado sin ventana, se cierra solo y se abre uno nuevo.

## 1.5.4

**Jugadores**

- Ya no aparecen la consola ni las ventanas de descarga del motor del juego: todo se ve en Pugcraft.
- Si Minecraft se cierra por un error, Pugcraft lo avisa y dice qué hacer (por ejemplo, Reparar si un archivo está dañado, o subir la memoria).

## 1.5.3

**Administrador**

- Si abres una copia nueva del panel (por ejemplo, al descargar otra vez la release), ya no le quita el sitio a la que tienes configurada. Te avisa y te ofrece abrir tu panel de siempre.
- El launcher usa siempre la dirección del panel configurado, y si el puerto del servidor de prueba lo ocupa otra copia, lo cambia por el correcto.

## 1.5.2

**Administrador**

- El launcher ya no pide la dirección del servidor en el PC del administrador: la toma del panel.
- Abrir `launcher\Pugcraft.exe` desde la carpeta del administrador instala el launcher con la dirección de tu servidor y lo abre.

## 1.5.1

**Modo de prueba (servidor en tu PC)**

- El launcher enciende solo el servidor de prueba si está apagado, sin abrir antes el panel.
- Con el servidor de prueba, el launcher mira los cambios cada pocos segundos: lo que publicas en el panel (versión, novedades, anuncio) aparece al momento.
- Arreglado: una vuelta atrás hecha desde el panel podía repetirse en la siguiente publicación hecha desde la consola.

## 1.5.0

**Administrador**

- El panel se abre desde el launcher de jugadores con el botón **Administrar**, en la misma ventana. Solo aparece en el PC donde está el panel.
- El panel pide contraseña. La primera vez la creas; se guarda solo su huella cifrada (PBKDF2-SHA256) y se cambia en **Ajustes**.
- Si el panel ya está abierto, **Administrador.exe** muestra ese mismo en vez de abrir otro.

## 1.4.1

**Administrador**

- El panel ya no propone una carpeta de modpack que no existe. Si en tu PC hay un solo modpack lo usa; si hay varios, lo eliges en **Ajustes**.
- El cambio de nombre a Pugcraft no toca la carpeta de tu modpack: sigue siendo la de tu perfil de Modrinth.

## 1.4.0

El launcher pasa a llamarse **Pugcraft**.

- Nombre, logo e icono nuevos en el launcher, el panel y los programas.
- La portada es un pug sobre fondo gris; se quitó la escena de bloques generada.
- Fuente nueva (Rubik) y colores grises en las dos ventanas.
- Los archivos ahora se llaman `Pugcraft.exe` y `Pugcraft-Admin.zip`.

**Si ya lo tenías instalado**

- Jugadores: el launcher cambia de aspecto solo. Al abrir el nuevo `Pugcraft.exe` se conserva lo que ya estaba descargado, incluidos mundos y capturas, y el acceso directo se cambia por el nuevo.
- Administrador: copia el contenido nuevo encima del anterior. Tu configuración sigue igual. En **Jugadores**, pulsa **Crear programa** para tener el archivo con el nombre nuevo.

## 1.3.0

**Jugadores**

- Ventana nueva con la estructura del launcher de Minecraft: la cuenta arriba a la izquierda, secciones a un lado, pestañas, portada grande y el botón Jugar en el centro.
- Portada propia de Spiced Cider y novedades en tarjetas.
- Cambiar entre cuenta premium y sin premium desde el menú de la cuenta.
- Selector de versión: la última, o jugar una vez con la que ya tienes instalada.
- Pestaña Mods, con la lista del modpack y un buscador.
- Pestaña Capturas, con las imágenes que haces en el juego con F2.

**Administrador**

- La lista de mods se publica sola, junto con el modpack.

## 1.2.0

**Jugadores**

- Un solo archivo, `Spiced-Cider.exe`: se abre y listo, sin extraer ningún zip. El acceso directo del escritorio sigue funcionando aunque borres la descarga.

**Administrador**

- El panel se abre con `Administrador.exe` y ya no hay archivos `.bat`.
- En Jugadores, **Crear programa** hace un `Spiced Cider.exe` con la dirección de tu servidor dentro, listo para pasar a tus amigos.

Los programas no tienen firma digital, así que Windows avisa la primera vez: **Más información** > **Ejecutar de todas formas**.

## 1.1.1

- El resumen de mods también reconoce los que se publicaron antes de la 1.1.0.
- Todas las novedades de la 1.1.0 están en la [lista de cambios](https://github.com/Emiliox1526/Pugcraft-Launcher/blob/main/CHANGELOG.md).

## 1.1.0

**Jugadores**

- Ventana nueva: el botón Jugar siempre a la vista y un letrero con cuánta gente hay en el servidor.
- Pestaña Servidor con jugadores conectados, Discord, página web y normas.
- Anuncios y aviso de mantenimiento.
- Al pulsar Jugar se entra directo al servidor. Se puede desactivar en Ajustes.
- Memoria recomendada según el PC, acceso a las capturas e informe de errores sin datos privados.

**Administrador**

- Volver a una versión anterior desde Historial, sin tocar tu carpeta del modpack.
- Lista de mods nuevos, cambiados y quitados con su nombre real, que también escribe el mensaje por ti.
- Aviso de mods repetidos antes de publicar.
- Sección Comunidad: anuncio, mantenimiento, servidor, enlaces, normas y aviso automático en Discord.
- Elegir el modpack de una lista y cambiar las versiones de Minecraft y NeoForge desde Ajustes.

**Proyecto**

- Menos archivos y carpetas más claras. El panel se abre con `Administrador.bat`, en la carpeta principal.

## 1.0.0

Primera versión pública.

- Panel de administrador: publicar cambios del modpack, historial, paquete para jugadores y ajustes.
- Launcher de jugadores con cuenta premium o sin premium, que se actualiza solo.
- Java, Freesm y packwiz se descargan solos de sus páginas oficiales, con comprobación SHA-256.
- El launcher descargado de GitHub pide la dirección del servidor la primera vez.
- Publicación en un VPS o en el propio PC para probar.
