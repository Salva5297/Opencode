# Opencode

Cliente iOS para un servidor **OpenCode v2** en la red local o por VPN. Organiza el
trabajo en pestañas: cada pestaña es un chat con el agente, una terminal real del
servidor o un navegador web.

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

## Cómo ejecutarla

1. Abre `Opencode.xcodeproj` en Xcode.
2. Elige el esquema **Opencode** y un simulador de iPhone o iPad.
3. Pulsa Run.

Para un iPhone real: selecciona tu equipo en *Signing & Capabilities* (el bundle
id es `com.salva.Opencode`), conecta el iPhone y ejecuta.

## Primeros pasos

1. Abre **Ajustes** (engranaje) y escribe la URL del servidor, por ejemplo
   `http://192.168.1.10:4096`, y su contraseña si la tiene.
2. Opcionalmente indica una carpeta por defecto para las sesiones y terminales.
3. Pulsa **Probar conexión** y luego **Guardar y reconectar**.
4. Usa el botón **+** para abrir una sesión, una terminal o un navegador.

## Qué incluye

- **Pestañas**: abrir, cerrar, reordenar (menú contextual), cambiar y conservar
  entre lanzamientos. Se puede cerrar una terminal sin matar el proceso, o
  **Cerrar y terminar** para llamar a `DELETE /api/pty/{id}`.
- **Chat**: un stream único `/api/event` con filtro `types`, enrutado por
  `sessionID`; estado (ejecutando, en espera, pidiendo permiso), mensajes no
  leídos, envío de prompts, interrupción y respuesta a permisos.
- **Terminal**: PTY del servidor con SwiftTerm, reconexión con `cursor`,
  reconstrucción de la lista de PTY al volver a la app y código de salida para
  las que terminaron.
- **Navegador**: WKWebView nativo con barra de dirección, atrás, adelante,
  recargar y título. Solo http/https; sin proxy y sin inyectar credenciales.
- **Plegable**: la disposición se deduce del ancho (externa, semiabierta,
  abierta con panel dividido opcional). Las vistas de terminal y navegador se
  reutilizan, así que el scrollback y la página sobreviven al cambio.
- **Teclado**: `⌘T` nueva sesión, `⌘⇧T` nueva terminal, `⌘⇧B` nuevo navegador,
  `⌘W` cerrar, `⌃⇥` / `⌃⇧⇥` y `⌘⇧]` / `⌘⇧[` cambiar, `⌘1…⌘9` ir a la pestaña.
  En terminal: `⌃C`, `⌃D`, `⌃Z`, `⌃L`, `⌃K`, `⌘K` y una barra de teclas en
  pantalla. En chat y navegador `⌘`+letra sigue yendo al sistema.
- **Seguridad**: Basic auth con usuario `opencode` (o el token de sesión como
  contraseña); la contraseña solo se guarda en el Llavero.

## Estructura

```
Opencode/
  Models/       Tab, ajustes, mensajes de chat, PTY y persistencia del espacio de trabajo
  Networking/   Cliente HTTP/SSE, WebSocket de PTY y Llavero
  Store/        AppModel (pestañas, eventos, refrescos) y persistencia
  Chat/         Modelo y vista de la pestaña de chat
  Terminal/     Tabla de teclas, sesión PTY y vista SwiftTerm
  Browser/      WKWebView, barra de dirección y validación de URL
  Views/        Raíz adaptativa, barra de pestañas y ajustes
  Support/      JSON genérico y comprobaciones internas
```

## Supuestos de la API

- Los endpoints son los de OpenCode v2: `/api/info`, `/api/session`,
  `/api/session/{id}/prompt`, `/api/session/{id}/message`, `/api/event`,
  `/api/pty`, `/api/pty/{id}/connect`, `/api/session/{id}/permission`.
- La ubicación se envía como `location[directory]=…`; las respuestas de PTY
  vienen envueltas en `{ location, data }` y las de sesión en `{ data }`.
- El WebSocket de PTY manda texto UTF-8 y un frame de control `0x00` + JSON con
  el `cursor`.
- Las respuestas y eventos se leen con un JSON genérico para tolerar campos
  nuevos del servidor.

## Comprobaciones

En **Ajustes → Comprobaciones internas** se ejecutan pruebas de la lógica pura:
serialización de pestañas y del espacio de trabajo, enrutado de eventos por
`sessionID`, tabla de teclas, validación de URL del navegador y parser de
mensajes.

El proyecto usa un único target de app (los targets de test no se pueden añadir
desde aquí), así que no hay target de tests unitarios ni configuración de CI en
este repositorio. La verificación real de las posturas de plegable y del teclado
Mac necesita un iPhone plegable físico.

## Limitaciones conocidas

- Sin proxy de puertos: la URL del navegador se escribe a mano.
- Las pestañas se guardan en el dispositivo; el estado de chats y terminales vive
  en el servidor.
- El panel dividido y la pestaña inferior se guardan como preferencia, pero la
  postura exacta del plegable se aproxima por el ancho disponible.
- El PTY persistente de sesión (`/api/experimental/session/{id}/terminal`) queda
  fuera de esta versión por ser experimental.
