# OpenCode para iOS

Cliente iOS para un servidor **OpenCode v2** en la red local o por VPN. Organiza el
trabajo en pestañas: cada pestaña es un chat con el agente, una terminal real del
servidor o un navegador web. La interfaz sigue el sistema visual de la web de
OpenCode: lienzo casi negro (`#0A0A0A`), una sola tipografía monoespaciada,
reglas de 1 px en vez de sombras, esquinas de 2–6 px y un único acento azul usado
con moderación. El icono es el avatar oficial de OpenCode.

## Vistas

| Chat | Terminal | Navegador |
| --- | --- | --- |
| ![Pestaña de chat](Docs/screenshots/chat.svg) | ![Pestaña de terminal](Docs/screenshots/terminal.svg) | ![Pestaña de navegador](Docs/screenshots/browser.svg) |

> Estas imágenes son las vistas de la interfaz incluidas en el repositorio y
> reproducen el diseño implementado. La app se compila y se ejecuta en el
> simulador desde este chat o en tu iPhone con el enlace de instalación.
>
> Las pantallas de emparejamiento y sesiones son representaciones del diseño,
> no capturas del dispositivo.

| Emparejar con QR | Sesiones del servidor |
| --- | --- |
| ![Escáner de emparejamiento](Docs/screenshots/pairing.svg) | ![Sesiones del servidor](Docs/screenshots/sessions.svg) |

| Archivos del servidor | Visor de código |
| --- | --- |
| ![Árbol de archivos](Docs/screenshots/files.svg) | ![Visor con resaltado de sintaxis](Docs/screenshots/viewer.svg) |

| Ajustes y comprobaciones | Pruebas de la lógica |
| --- | --- |
| ![Ajustes](Docs/screenshots/settings.svg) | ![Salida de swift test](Docs/screenshots/tests.svg) |

> Las pantallas de archivos, visor, ajustes y pruebas son representaciones del
> diseño. La salida de `swift test` es la de la suite del repositorio.

Mientras el agente trabaja, la **barra del turno** se queda fija entre la cabecera
y la conversación: dice la fase, la acción del momento, cuánto lleva y deja parar.
Estos son sus estados:

![Estados de la barra del turno](Docs/screenshots/activity.svg)

## Requisitos

- Xcode 26 o posterior.
- iOS 18.0 o posterior. La app se adapta a plegables: pantalla externa
  (lista compacta de pestañas), abierta (barra de pestañas y, opcionalmente,
  dos paneles) y semiabierta (contenido arriba y una segunda pestaña abajo).
- Un servidor OpenCode v2 accesible desde el iPhone:

  ```sh
  opencode serve --hostname 0.0.0.0 --port 4096
  ```

- Para probar el navegador, un servicio que escuche en una interfaz alcanzable
  (por ejemplo `0.0.0.0:3000`). `localhost` en el iPhone es el propio iPhone.

## Instalación y primer arranque

Con el enlace de instalación de FreeMilk: ábrelo en el iPhone, confirma la
instalación y, si iOS lo pide, confía en el desarrollador en
*Ajustes → General → VPN y gestión de dispositivos*.

Desde Xcode: abre `Opencode.xcodeproj`, elige el esquema **Opencode** y un
simulador de iPhone o iPad, y pulsa Run. Para un iPhone real selecciona tu
equipo en *Signing & Capabilities* (el bundle id es `com.salva.Opencode`).

Al abrir la app por primera vez:

1. En el ordenador, arranca el servidor con `opencode serve` (ver arriba) y
   muestra el QR de emparejamiento con `sh Docs/scripts/pair-qr.sh`. Necesita
   `qrencode` (`brew install qrencode`); sin él, el script imprime el enlace.
2. En el iPhone, toca **Escanear QR del servidor** y apunta la cámara al QR. La
   app muestra el servidor encontrado: confirma con **Añadir y conectar**.
3. Si no puedes escanear, pega el enlace `opencode://pair…` con **Pegar enlace**,
   sube una foto del QR con **Desde foto** o escribe los datos con **Manual**.
4. Abre tu primera sesión con **Nueva sesión** o elige una existente en
   **Sesiones del servidor**.

Cualquier servidor también puede añadirse a mano desde *Ajustes*.

### Conexión con Tailscale

Si el ordenador y el iPhone están en la misma red de Tailscale, no hace falta
usuario ni contraseña: la VPN ya cifra y autentica la conexión.

1. Activa Tailscale en el ordenador y en el iPhone.
2. Publica el servidor con HTTPS, que es la vía más fiable:

   ```sh
   opencode serve --hostname 127.0.0.1 --port 4096
   tailscale serve --bg 4096
   ```

   `tailscale serve status` muestra la dirección resultante, del tipo
   `https://mi-equipo.mi-tailnet.ts.net`, y con ella vale cualquier dispositivo de
   la tailnet aunque el puerto 4096 no esté abierto.
3. Conecta el iPhone. Hay dos formas:

   - **Enlace de conexión** (recomendado): genera uno con `make v2-pair`, que
     imprime una dirección del tipo
     `https://mi-equipo.mi-tailnet.ts.net/auth/connect/<código>`. Cópialo
     **entero, con el código**: sin el último segmento el servidor responde 404.
     El código caduca en **5 minutos** y solo vale una vez, así que pégalo en la
     app sin abrirlo antes en Safari (si lo abres en el navegador, gasta el
     código y hay que generar otro).
   - **QR del repositorio**: `sh Docs/scripts/pair-qr.sh` usa, por este orden,
     la IP que le pases, la dirección HTTPS de `tailscale serve`, la dirección
     `100.x` de Tailscale y la IP de la red local. También acepta el enlace de
     conexión como primer argumento
     (`sh Docs/scripts/pair-qr.sh "https://…/auth/connect/<código>"`) o en
     `OPENCODE_CONNECT_URL`, y entonces el QR es ese enlace.

4. En el iPhone, usa **Escanear QR** o **Pegar enlace** con el enlace de
   conexión. La app lo canjea por la cookie de sesión del servidor y guarda el
   servidor; a partir de ahí ya no pide usuario ni contraseña. En la pantalla de
   inicio y en *Ajustes → Conexión* aparece el estado de Tailscale;
   **Comprobar Tailscale** vuelve a mirarlo.

Si el código ha caducado, la app lo dice y basta con generar otro con
`make v2-pair`. Un enlace sin el código se rechaza al pegarlo, en vez de intentar
la dirección base (que devuelve 404).

Con Tailscale activo, la app no necesita usuario ni contraseña aunque estés
fuera de casa. Como el servidor se abre sin contraseña, úsalo solo con Tailscale
activo y sin exponer el puerto fuera de tu red. Si prefieres no usar
`tailscale serve`, escúchalo solo en la dirección de Tailscale:

```sh
opencode serve --hostname "$(tailscale ip -4)" --port 4096
```

En la sección **Servidor** (o en *Ajustes*), **Abrir la configuración de
OpenCode** abre la web del servidor en una pestaña de navegador, que es donde
están sus ajustes. Si la dirección es un nombre MagicDNS (`…ts.net`), se abre
por HTTPS.

Si la app responde **401 Authentication required**, el servidor exige su propia
contraseña: Tailscale cifra y limita quién llega, pero no sustituye la
autenticación de OpenCode. Arranca el servidor sin `OPENCODE_SERVER_PASSWORD`,
escríbela en *Ajustes* o inclúyela en el QR con
`OPENCODE_SERVER_PASSWORD=… sh Docs/scripts/pair-qr.sh`. Cuando el servidor deja
de pedirla, la app reintenta sin ella y olvida la que tenía guardada.

La contraseña se guarda en el Llavero del iPhone, nunca en claro.

## Guía de uso

### Secciones

La barra de pestañas del sistema tiene cuatro secciones:

- **Sesión**: las pestañas de chat, terminal, navegador y archivo, con su tira
  de pestañas y las acciones en la barra de navegación.
- **Archivos**: el árbol de todo lo que el servidor puede leer, desde la raíz
  `/` del sistema o desde la carpeta que fijes en *Ajustes → Raíz del árbol de
  archivos*, que no solo sirve de punto de partida: el árbol no sube por encima
  de ella. Es un árbol de verdad: cada carpeta se despliega con su chevron y sus
  hijos se piden solo al abrirla (y se guardan mientras la sección siga
  abierta), así que una carpeta enorme no retrasa el resto. Tocar un fichero lo
  abre en una pestaña de código de la sección **Sesión**, con números de línea y
  resaltado de sintaxis. Los ficheros Markdown se abren en la **vista previa**
  (con sus bloques de código resaltados) y desde ahí se pasa al código fuente.
  Mantén pulsada una carpeta para abrir una terminal en ella.
- **Servidor**: conexión, servidores guardados, estado de Tailscale y el botón
  para abrir la configuración de OpenCode.
- **Ajustes**: servidores, URL, contraseña, carpeta por defecto y
  comprobaciones internas.

En el iPhone Duo esa barra, y los botones de la barra de navegación de cada
sección, aparecen en el rail vertical de la derecha.

### Pestañas

La tira superior (o inferior en la pantalla externa) muestra todas las pestañas
abiertas con un punto de estado y, si procede, el número de mensajes sin leer.

- **+** abre el menú: nueva sesión de chat, nueva terminal, nuevo navegador o
  reabrir las terminales que siguen vivas en el servidor.
- Toca una pestaña para activarla; las pestañas y su orden se conservan entre
  lanzamientos.
- Mantén pulsada una pestaña para ver su menú: cerrar, cerrar y terminar
  (solo terminales), mover a la izquierda o a la derecha, abrir al lado y abrir
  abajo.
- Cerrar una pestaña no cierra la sesión ni mata la terminal. **Cerrar y
  terminar** sí llama a `DELETE /api/pty/{id}`.

### Servidores

- Puedes guardar varios ordenadores. El nombre del servidor activo aparece en la
  barra superior: toca para cambiar de servidor o añadir otro.
- Cada servidor conserva sus propias pestañas y su contraseña (en el Llavero).
  Al cambiar de servidor se guardan las pestañas del anterior y se restauran las
  del nuevo.
- **Compartir QR** (en *Ajustes → Servidores*) muestra el QR del servidor activo
  para añadirlo en otro iPhone. Puedes dejar la contraseña fuera del código.
- Mantén pulsado un servidor en *Ajustes* para olvidarlo.

Formatos de QR aceptados: el enlace de conexión
`https://…/auth/connect/<código>`, un enlace `opencode://pair?url=…&password=…`,
la dirección sola (`192.168.1.10:4096`), un JSON con `url`, `user` y `password`,
o el texto que imprime `opencode serve`. El enlace de conexión se canjea al
añadirlo y deja la cookie de sesión; el resto usa la dirección y, si la hay, la
contraseña del servidor. Si escaneas un enlace con la cámara del iPhone, iOS
ofrece abrir OpenCode y el servidor queda registrado.

### Sesiones

- **Sesiones del servidor** (icono de lista en la barra superior) reabre las
  sesiones que ya existen en el ordenador. Si una ya tiene pestaña, se enfoca.
- Cada sesión de esa lista enseña su identificador debajo del título. Mantén
  pulsada una sesión y elige **Copiar identificador** para pegarlo en el chat
  de otra sesión y citarla.
- **Seleccionar** (en esa misma lista) marca varias sesiones con un toque —
  también con **Todas** — y **Borrar (n)** las elimina del servidor de una vez,
  con sus sesiones hijas, tras confirmarlo.
- Mantén pulsada una sesión para borrarla: aparece el menú con **Borrar sesión**
  y, al confirmarlo, se elimina del servidor (con sus sesiones hijas) y se
  cierra su pestaña si estaba abierta.
- Arrastra hacia abajo en un chat para recargarlo desde el servidor.
- Mantén pulsado un mensaje para copiarlo.
- Mantén pulsada una pestaña para **Renombrar…**: el nombre se guarda en la
  pestaña y, si es un chat, se manda también al servidor (`PATCH
  /api/session/{id}`) para que la lista de sesiones lo enseñe. Un nombre vacío
  devuelve el título del servidor.

### Chat

Cada pestaña de chat es una sesión de OpenCode.

- Escribe en el compositor inferior y pulsa la flecha (o Intro) para enviar.
- Sobre el compositor, tres menús eligen lo que se usa en el servidor:
  **agente** (`build`, `plan` y los que añadas), **modelo** (los que publica el
  servidor, agrupados por proveedor) y **potencia** (`default`, `low`, `high`,
  `max`…), que solo aparece si el modelo tiene variantes. El cambio se envía al
  servidor y vale para los siguientes turnos.
- Escribe `/` en el compositor (o toca el botón de barra) y aparece la lista de
  comandos de barra del servidor con su descripción, junto a los propios de la
  app: **/compact** (compacta la conversación) y **/new** (abre una sesión). Al
  elegir uno se completa el texto y, al enviarlo, se ejecuta en el servidor en
  vez de mandarse como mensaje al agente: `/compact` con
  `POST /api/session/{id}/compact` y cuerpo `{"delivery": "steer"}` —el esquema
  solo admite `id` y `delivery`, y cualquier otra clave responde 400—, y los
  demás con `POST /api/session/{id}/command`. El resumen se ve en el hilo
  mientras se hace, con su símbolo de carga, y dice el error si falla.
- Tocar en cualquier otra parte del chat (mensajes, cabecera) cierra el teclado;
  también al arrastrar la conversación.
- El encabezado dice la fase del turno, no solo `running`: **Preparando**,
  **Razonando**, **Escribiendo respuesta**, **Preparando `bash`**, **`bash` en
  curso**, **Esperando permiso**, **Esperando formulario**, **Compactando
  contexto**, **Reintento 2**, **Cerrando turno**, **Error** o **Detenido**; y
  `ready` cuando no hay nada en marcha. El botón **stop** aparece únicamente
  mientras hay algo que interrumpir. La fase se corrige también con lo que dice
  el propio hilo: en cuanto el mensaje del agente llega cerrado y sin pasos en
  marcha, la sesión pasa a `ready` aunque el aviso de fin del servidor no llegue.
- El hilo se lee en el orden en que ocurrió: primero tu prompt y después el
  trabajo del agente. El servidor no siempre devuelve los mensajes en orden, así
  que la app los ordena por hora de creación y, cuando dos coinciden, el prompt
  del usuario va antes que la respuesta.
- Mientras el agente trabaja, una barra fija entre la cabecera y la conversación
  enseña la fase, la acción del momento —el comando, la ruta, el patrón o el
  error, truncado por el medio—, el tiempo transcurrido, los ficheros tocados y
  los tokens del paso, y deja **stop** siempre a mano. Se tiñe según el momento:
  ámbar cuando espera un permiso, un formulario o un reintento, verde al cerrar
  el turno. Tocar la barra baja al paso en curso; mantenerla pulsada copia su
  detalle.
- Los pasos llegan por el flujo de eventos del servidor y se pintan al instante,
  con su símbolo de carga: lo que el agente piensa, la herramienta que está
  preparando —con su entrada a medias, tal como se escribe— y el texto que va
  componiendo. El hilo que devuelve `/message` sigue siendo la verdad: es lo que
  se lee, se copia y sobrevive a la reconexión, así que se sondea cada 1,5 s
  mientras el turno corre y el flujo solo rellena lo que aún no ha llegado.
- Si el servidor lleva más de 20 s sin mandar nada, la barra lo dice —«sin
  novedades 25 s»— en vez de fingir que el agente sigue trabajando.
- Al terminar, los pasos se pliegan solos para dejar limpia la conversación.
- Una herramienta en curso no se pliega: enseña su comando y la salida según va
  llegando —las últimas 12 líneas, para no arrastrar la vista con 10.000—, con
  **Ver todo** en una hoja. Si falla, se despliega sola y se tiñe de rojo.
- Los pasos del agente (razonamiento, herramientas y comandos de shell) son
  bloques plegables: se despliegan solos mientras trabajan y, una vez
  terminados, **un toque en cualquier parte del bloque** los abre o los cierra,
  no solo la flecha. Plegados enseñan la primera línea del paso, así se reconoce
  lo que hizo sin ocupar la pantalla.
- Junto al botón de comandos hay un botón de **contexto**: enseña lo que ocupa
  el contexto y lo que cabe (`24,3k/200k`, del que se deduce lo que queda) y se
  tiñe de ámbar a partir del 70 % y de rojo del 90 %. Al tocarlo despliega lo
  usado, lo que queda y el porcentaje, y **Compactar la conversación**, que hace
  lo mismo que `/compact`. Lo usado sale de los tokens del último turno del
  agente (entrada más caché leída más salida), contado desde la última
  compactación; el tope, de `limit.context` del modelo elegido, y si el servidor
  no lo publica solo se enseñan los tokens usados.
- Tu prompt y la respuesta del agente son siempre bloques distintos y nunca se
  pliegan: la respuesta se queda a la vista, separada del proceso que la
  produjo, con su regla azul a la izquierda. La respuesta se interpreta como
  **Markdown** —títulos, listas, citas y bloques de código resaltados— en cuanto
  el turno se cierra; mientras el agente escribe se ve el texto tal cual, que es
  lo que cambia.
- Cuando el agente pide permiso aparece una tarjeta ámbar con **Una vez**,
  **Siempre** y **Rechazar**. Si espera la respuesta a un formulario del
  servidor, el chat enseña la pregunta pendiente en un aviso sobre el compositor.
- Las pestañas inactivas acumulan un contador de mensajes sin leer.
- La conversación solo se desplaza sola si estás al final del hilo: si has subido
  a leer, aparece un botón **Nuevos pasos** con la fase en curso y la vista se
  queda donde estaba.
- Si se cae el flujo de eventos, la app reintenta con espera creciente y, al
  reconectar, resincroniza **todas** las pestañas de chat abiertas.

### Terminal

La terminal es un PTY real del servidor, en la carpeta que elijas.

- OpenCode 2.2 rompió el PTY clásico: `POST /api/pty` responde 500. La app usa
  entonces la terminal persistente (`POST /api/experimental/session/{id}/terminal`,
  anunciada en `capabilities.persistentPty`), que vive dentro de una sesión del
  servidor llamada **Terminal**; la app la crea la primera vez y la reutiliza, y
  no aparece en **Sesiones del servidor**. Con servidores anteriores, que no
  tienen esa ruta, se sigue usando el PTY clásico.
- La vista se conecta por WebSocket y reaprovecha el scrollback al cambiar de
  pestaña.
- Si la conexión se corta, se reintenta con espera creciente y el `cursor` de
  salida, sin perder lo que el proceso escribió mientras tanto.
- Al volver a abrir la app se reconstruyen las terminales que siguen vivas en el
  servidor y las que terminaron muestran su código de salida.
- El teclado es propio de la app (ver [Teclado propio](#teclado-propio)): bajo la
  terminal está la barra de teclas con `esc`, `tab`, flechas, Inicio/Fin,
  Re Pág/Av Pág, F1–F12, **pegar** y los modificadores `⌃`, `⌥`, `⇧` y `⌘`, con
  el mismo estilo negro que las teclas del chat; **⌨ propio** abre el teclado
  QWERTY completo de la app y, mientras está abierto, la barra se aparta para no
  repetir las teclas. El **botón de teclado de la barra superior** (en el rail
  del Duo) muestra u oculta el teclado de la terminal: un toque cuando hay
  teclado lo cierra, y otro lo vuelve a mostrar. Un toque fuera de la terminal
  (en la barra, en la cabecera o en cualquier otra parte) cierra el teclado del
  sistema, y un **doble toque dentro de la terminal** cierra el teclado del
  sistema y el propio de la app.
- Si la conexión se cae, la pestaña lo dice y ofrece **Reconectar**; deja de
  reintentar sola tras varios intentos para no ocultar el motivo.
- Si la carpeta por defecto no existe en el servidor (por ejemplo, guardada en
  otro ordenador), la terminal se abre en la carpeta del propio servidor en vez
  de fallar con un error 500.
- Cuando el proceso termina, la pestaña muestra su código de salida y ofrece
  **Nueva terminal** en la misma carpeta.

### Navegador

Un WKWebView nativo para abrir cualquier servicio de la LAN o la VPN.

- Escribe la dirección en la barra superior; se añade `http://` si falta.
- Atrás, adelante, recargar y el título de la página viven en la pestaña.
- Solo se permiten http/https. No hay proxy y no se inyectan credenciales del
  servidor: la URL debe ser alcanzable desde el iPhone.
- Al abrir **Nuevo navegador**, el botón del portapapeles pega el enlace, y si el
  servidor se alcanza por Tailscale aparece su dirección con **Copiar**, **Pegar**
  y **Usar**.
- La página se conserva al cambiar de pestaña o de disposición.

### Plegables y pantallas

- **Externa / cerrada**: la pestaña activa ocupa la pantalla y la tira compacta
  de pestañas queda abajo.
- **Abierta**: barra de pestañas arriba y contenido a pantalla completa; con el
  menú de panel puedes fijar una segunda pestaña al lado. En el iPhone Duo la
  franja derecha mide 84 pt y la comparten la hora, el Wi-Fi, la cobertura, la
  batería y el Dynamic Island en vertical. La app usa las barras **nativas**
  para que el sistema las coloque en esa franja: una `TabView` con **Sesión**,
  **Archivos**, **Servidor** y **Ajustes** (con
  `defaultTabBarPlacement(.sidebar)` en iOS 27) y los botones de la barra de
  navegación (servidor, sesiones del servidor y reconectar) en el mismo rail,
  **debajo** de la hora, el Wi-Fi, la cobertura y la batería. Una barra propia
  no se mueve al rail: el sistema solo coloca barras de contenedores nativos.
- **Semiabierta**: contenido arriba y una terminal o un navegador abajo,
  separados por la línea de la bisagra. La app elige la segunda pestaña si hay
  alguna disponible.

Los WebSocket y las vistas se mantienen al plegar o desplegar.

### Teclado propio

Las pestañas de terminal llevan su propio teclado, con las teclas que iOS no
ofrece. Está hecho en SwiftUI y siempre está a la vista: no depende de trucos de
`inputView` que iOS puede ignorar.

- Bajo la terminal, una barra desplazable con `⌃`, `⌥`, `⇧` y `⌘`, `esc`,
  `tab`, las flechas, `⌫`, `⏎`, **pegar** y `F1`…`F12`. Un modificador se toca
  para armarlo (se queda marcado) y se aplica a la siguiente tecla; después se
  suelta solo.
- **⌨ propio** abre el teclado completo: la tira de funciones, la fila de
  modificadores, `esc`, `tab`, Inicio, Fin, Re Pág, Av Pág, las flechas y el
  QWERTY con símbolos, `⌫`, `espacio`, `⏎` y **pegar**. Al abrirlo se cierra el
  teclado del sistema para no apilar dos; tocar la terminal lo devuelve.
- Los números de línea y el resaltado del visor de ficheros se calculan una vez
  por carga y fuera del hilo principal, y un fichero enorme se recorta a las
  primeras 4.000 líneas para que la pestaña no se quede bloqueada.

`⌥` y `⌘` se envían como meta (`ESC` + tecla), porque un PTY remoto no recibe
Cmd; `⌘K` limpia la pantalla como en macOS. Con un teclado físico siguen
valiendo los atajos de la tabla siguiente.

Con un teclado Mac o un teclado externo:

| Acción | Atajo |
| --- | --- |
| Nueva sesión | `⌘T` |
| Nueva terminal | `⌘⇧T` |
| Nuevo navegador | `⌘⇧B` |
| Cerrar pestaña | `⌘W` |
| Pestaña siguiente / anterior | `⌃⇥` / `⌃⇧⇥` |
| Pestaña siguiente / anterior | `⌘⇧]` / `⌘⇧[` |
| Ir a la pestaña n | `⌘1` … `⌘9` |
| Terminal: interrumpir | `⌃C` |
| Terminal: limpiar | `⌃L` o `⌘K` |

En las pestañas de terminal los atajos de control van al PTY; en chat y
navegador `⌘`+letra sigue yendo al sistema.

### Ajustes

- Servidores guardados: añadir con QR, compartir QR y olvidar.
- URL, usuario y contraseña del servidor activo.
- **Configuración de OpenCode**: abre la web del servidor en una pestaña de
  navegador, con su dirección HTTPS si es de Tailscale.
- Carpeta por defecto para sesiones y terminales.
- Raíz del árbol de archivos: la carpeta en la que se abre **Archivos** y el
  límite hasta el que se puede subir con `..`.
- Probar conexión y versión del servidor.
- Lista de atajos.
- Un toque fuera de un campo de texto (o arrastrar la lista) cierra el teclado;
  un toque en otro campo cambia el foco.
- **Comprobaciones internas**: pruebas de la lógica pura (serialización de
  pestañas, enrutado por `sessionID`, tabla de teclas, URL del navegador, parser
  de mensajes, reductor de la actividad del turno, Markdown en bloques, códigos
  QR, servidores guardados, terminal persistente y marcos de control de su
  WebSocket).

## Arquitectura

```
Opencode/
  Models/       Tab, ajustes, servidores, mensajes y actividad del turno
  Networking/   Cliente HTTP/SSE, WebSocket de PTY y Llavero
  Store/        AppModel (servidores, pestañas, eventos) y espacios de trabajo
  Chat/         Modelo, barra de actividad y vista de la pestaña de chat
  Terminal/     Tabla de teclas, teclado propio, sesión PTY y vista SwiftTerm
  Browser/      WKWebView, barra de dirección y validación de URL
  Files/        Árbol del servidor, Markdown en bloques y visor resaltado
  Views/        Raíz adaptativa, pestañas, ajustes, emparejamiento QR y sesiones
  Support/      JSON genérico, tema, háptica, teclado, direcciones y comprobaciones
Docs/
  screenshots/  Vistas de la interfaz usadas en este README
  scripts/      pair-qr.sh: QR de emparejamiento en la terminal del ordenador
Tests/          Pruebas unitarias de la lógica pura (swift test, sin simulador)
Package.swift   Paquete SwiftPM que compila esa lógica para las pruebas
```

Supuestos de la API:

- Endpoints de OpenCode v2: `/api/info`, `/api/health`, `/api/location`,
  `/api/session` (crear y listar), `/api/session/{id}/prompt`,
  `/api/session/{id}/message`, `/api/session/{id}/model`,
  `/api/session/{id}/agent`, `/api/session/{id}/command`, `/api/event`,
  `/api/fs/list`, `/api/fs/read/*`, `/api/pty`, `/api/pty/{id}/connect`,
  `/api/pty/{id}/connect-token`,
  `/api/experimental/session/{id}/terminal`,
  `/api/experimental/persistent-pty/{id}`,
  `/api/experimental/persistent-pty/{id}/connect`,
  `/api/experimental/persistent-pty/{id}/connect-token`, `/api/model`,
  `/api/agent`, `/api/command` y `/api/session/{id}/permission`.
- Las terminales de OpenCode 2.2 son las persistentes: se crean en una sesión
  (`POST /api/experimental/session/{id}/terminal`), y su WebSocket manda los
  bytes como frames binarios y los avisos (`attached`, `exited`) como texto
  JSON. El PTY clásico (`POST /api/pty`) responde 500 en 2.2 y queda como
  alternativa para servidores anteriores.
- Los permisos se responden con `{"decision": "once" | "always" | "reject"}`.
  El modelo y el agente se cambian con `POST` a sus rutas (`{"model": {"id",
  "providerID", "variant"}}` y `{"agent": …}`) y los comandos de barra con
  `{"name", "text"}`.
- El flujo `/api/event` se filtra por `types` y alimenta la barra del turno:
  `session.execution.*`, `session.step.*`, `session.text.*`,
  `session.reasoning.*`, `session.tool.*`, `session.retry.scheduled`,
  `session.compaction.*`, `permission.*` y `form.*`. Cada evento se reduce a una
  fase, se descartan los duplicados por `ordinal` y los que llegan tarde, y el
  hilo sigue mandando: `/api/session/{id}/message` es lo que se lee y lo que
  sobrevive a una reconexión.
- Los servidores que ya no publican `/api/info` responden con su web: la app
  comprueba `/api/health` y `/api/location` para la versión y la carpeta por
  defecto.
- La ubicación viaja como `location[directory]=…`; las respuestas de PTY vienen
  envueltas en `{ location, data }` y las de sesión en `{ data }`. Una ubicación
  que el servidor no puede abrir devuelve 500, así que al crear una terminal se
  reintenta sin ubicación y se usa el `cwd` que devuelve el servidor.
- `/api/fs/list` y `/api/fs/read/*` reciben rutas relativas a la ubicación; con
  la raíz como ubicación, el árbol enseña el sistema completo del servidor.
- El WebSocket de PTY manda texto UTF-8 y un frame de control `0x00` + JSON con
  el `cursor`.
- Las respuestas y los eventos se leen con un JSON genérico para tolerar campos
  nuevos del servidor.

## Comprobaciones

En **Ajustes → Comprobaciones internas** se ejecutan las pruebas de la lógica
pura: serialización de pestañas y del espacio de trabajo, enrutado de eventos por
`sessionID`, tabla de teclas y del teclado propio, validación de URL del
navegador, parser de mensajes, lectura de códigos QR y servidores guardados.

Las pruebas unitarias viven en `Tests/OpencodeCoreTests` y se ejecutan en el Mac
con `swift test` desde la raíz del repositorio. `Package.swift` compila solo la
lógica pura (modelos, parsers, cliente HTTP y WebSocket, tabla de teclas, árbol
de archivos, Markdown, direcciones y emparejamiento), así que no necesitan
simulador ni servidor. Cubren pestañas y espacio de trabajo, enlaces de conexión
y QR, servidores guardados, parser de mensajes, la actividad del turno (del
evento a la fase, con duplicados y eventos fuera de orden), la mezcla del hilo
con el flujo, Markdown en bloques, modelos, agentes y comandos de barra, la tabla
de teclas y las tramas del PTY, el troceado de ficheros, las URL del navegador,
la detección de Tailscale y las comprobaciones internas de la app.

La app se compila con Xcode (esquema **Opencode**). Las pruebas no sustituyen a
la verificación de la interfaz: el plegable, el teclado Mac y las pantallas solo
se comprueban en un simulador o en un iPhone plegable físico. El repositorio no
tiene configuración de CI.

## Limitaciones conocidas

- Sin proxy de puertos: la URL del navegador se escribe a mano.
- Cada servidor guarda sus propias pestañas en el dispositivo; el estado de
  chats y terminales vive en el servidor.
- El panel dividido y la pestaña inferior se guardan como preferencia, pero la
  postura exacta del plegable se aproxima por el ancho disponible.
- El QR de emparejamiento lo genera el ordenador (`Docs/scripts/pair-qr.sh`) o
  otro iPhone con la app; `opencode serve` no lo imprime por sí mismo.
- La cámara del simulador no lee QR: en el simulador usa **Manual**, **Pegar
  enlace** o **Desde foto**.
- El PTY persistente de sesión (`/api/experimental/session/{id}/terminal`) queda
  fuera de esta versión por ser experimental.
