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

1. Toca el icono de ajustes en la barra superior.
2. Escribe la URL del servidor, por ejemplo `http://192.168.1.10:4096`, y su
   contraseña si la tiene.
3. Opcionalmente indica una carpeta por defecto para sesiones y terminales.
4. Pulsa **Probar conexión** y luego **Guardar y reconectar**.
5. Vuelve a la app y abre tu primera pestaña con el botón **+**.

La contraseña se guarda en el Llavero del iPhone, nunca en claro.

## Guía de uso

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

### Chat

Cada pestaña de chat es una sesión de OpenCode.

- Escribe en el compositor inferior y pulsa la flecha (o Intro) para enviar.
- El encabezado muestra el título, el estado (`running`, `idle`, `awaiting
  permission`) y el botón **stop** para interrumpir una ejecución.
- Los mensajes se agrupan por rol (`USER`, `ASSISTANT`, `TOOL`, `SYSTEM`); las
  herramientas aparecen como bloques de código.
- Cuando el agente pide permiso aparece una tarjeta ámbar con **Una vez**,
  **Siempre** y **Rechazar**.
- Las pestañas inactivas acumulan un contador de mensajes sin leer.
- Si se cae el flujo de eventos, la app reintenta y resincroniza la pestaña
  activa al reconectar.

### Terminal

La terminal es un PTY real del servidor, en la carpeta que elijas.

- Al abrirla se crea con `POST /api/pty`; la vista se conecta por WebSocket y
  reaprovecha el scrollback al cambiar de pestaña.
- Si la conexión se corta, se reintenta con espera creciente y `cursor`, sin
  perder lo que el proceso escribió mientras tanto.
- Al volver a abrir la app se reconstruyen los PTY del servidor y las terminales
  que terminaron muestran su código de salida.
- La barra de teclas sobre el teclado envía `Esc`, `Tab`, `Ctrl+C`, `Ctrl+D`,
  `Ctrl+Z`, `Ctrl+L`, `Cmd+K`, flechas e Intro.

### Navegador

Un WKWebView nativo para abrir cualquier servicio de la LAN o la VPN.

- Escribe la dirección en la barra superior; se añade `http://` si falta.
- Atrás, adelante, recargar y el título de la página viven en la pestaña.
- Solo se permiten http/https. No hay proxy y no se inyectan credenciales del
  servidor: la URL debe ser alcanzable desde el iPhone.
- La página se conserva al cambiar de pestaña o de disposición.

### Plegables y pantallas

- **Externa / cerrada**: la pestaña activa ocupa la pantalla y la tira compacta
  de pestañas queda abajo.
- **Abierta**: barra de pestañas arriba y contenido a pantalla completa; con el
  menú de panel puedes fijar una segunda pestaña al lado.
- **Semiabierta**: contenido arriba y una terminal o un navegador abajo,
  separados por la línea de la bisagra. La app elige la segunda pestaña si hay
  alguna disponible.

Los WebSocket y las vistas se mantienen al plegar o desplegar.

### Teclado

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

- URL, usuario y contraseña del servidor.
- Carpeta por defecto para sesiones y terminales.
- Probar conexión y versión del servidor.
- Lista de atajos.
- **Comprobaciones internas**: pruebas de la lógica pura (serialización de
  pestañas, enrutado por `sessionID`, tabla de teclas, URL del navegador y
  parser de mensajes).

## Arquitectura

```
Opencode/
  Models/       Tab, ajustes, mensajes de chat, PTY y persistencia del espacio de trabajo
  Networking/   Cliente HTTP/SSE, WebSocket de PTY y Llavero
  Store/        AppModel (pestañas, eventos, refrescos) y persistencia
  Chat/         Modelo y vista de la pestaña de chat
  Terminal/     Tabla de teclas, sesión PTY y vista SwiftTerm
  Browser/      WKWebView, barra de dirección y validación de URL
  Views/        Raíz adaptativa, barra de pestañas y ajustes
  Support/      JSON genérico, tema visual (OCTheme) y comprobaciones internas
Docs/
  screenshots/  Vistas de la interfaz usadas en este README
```

Supuestos de la API:

- Endpoints de OpenCode v2: `/api/info`, `/api/session`,
  `/api/session/{id}/prompt`, `/api/session/{id}/message`, `/api/event`,
  `/api/pty`, `/api/pty/{id}/connect`, `/api/session/{id}/permission`.
- La ubicación viaja como `location[directory]=…`; las respuestas de PTY vienen
  envueltas en `{ location, data }` y las de sesión en `{ data }`.
- El WebSocket de PTY manda texto UTF-8 y un frame de control `0x00` + JSON con
  el `cursor`.
- Las respuestas y los eventos se leen con un JSON genérico para tolerar campos
  nuevos del servidor.

## Comprobaciones

En **Ajustes → Comprobaciones internas** se ejecutan las pruebas de la lógica
pura: serialización de pestañas y del espacio de trabajo, enrutado de eventos por
`sessionID`, tabla de teclas, validación de URL del navegador y parser de
mensajes.

El proyecto usa un único target de app (desde aquí no se pueden añadir targets de
test), así que no hay target de tests unitarios ni configuración de CI en este
repositorio. La verificación real de las posturas de plegable y del teclado Mac
necesita un iPhone plegable físico.

## Limitaciones conocidas

- Sin proxy de puertos: la URL del navegador se escribe a mano.
- Las pestañas se guardan en el dispositivo; el estado de chats y terminales vive
  en el servidor.
- El panel dividido y la pestaña inferior se guardan como preferencia, pero la
  postura exacta del plegable se aproxima por el ancho disponible.
- El PTY persistente de sesión (`/api/experimental/session/{id}/terminal`) queda
  fuera de esta versión por ser experimental.
