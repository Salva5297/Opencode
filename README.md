# OpenCode for iOS

iOS client for an **OpenCode v2** server on the local network or over a VPN. It
organises the work in tabs: each tab is a chat with the agent, a real terminal on
the server or a web browser. The interface follows OpenCode's web visual system:
near-black canvas (`#0A0A0A`), a single monospaced typeface, 1 px rules instead
of shadows, 2–6 px corners and one blue accent used sparingly. The icon is
OpenCode's official avatar.

## Screens

| Chat | Terminal | Browser |
| --- | --- | --- |
| ![Chat tab](Docs/screenshots/chat.svg) | ![Terminal tab](Docs/screenshots/terminal.svg) | ![Browser tab](Docs/screenshots/browser.svg) |

> These images are the interface views included in the repository and reproduce
> the implemented design. The app is built and runs in the simulator from this
> chat or on your iPhone with the install link.
>
> The pairing and sessions screens are representations of the design, not device
> screenshots.

| Pair with QR | Server sessions |
| --- | --- |
| ![Pairing scanner](Docs/screenshots/pairing.svg) | ![Server sessions](Docs/screenshots/sessions.svg) |

| Server files | Code viewer |
| --- | --- |
| ![File tree](Docs/screenshots/files.svg) | ![Viewer with syntax highlighting](Docs/screenshots/viewer.svg) |

| Settings and self-checks | Logic tests |
| --- | --- |
| ![Settings](Docs/screenshots/settings.svg) | ![swift test output](Docs/screenshots/tests.svg) |

> The files, viewer, settings and tests screens are representations of the
> design. The `swift test` output is the repository's own suite.

Every screen also has its **closed** (outer) and **open** (inner) snapshot on
the iPhone Duo, with the microphone among them:
[Snapshots of the iPhone Duo](Docs/snapshots/README.md).

While the agent works, the **turn bar** stays fixed between the header and the
conversation: it says the phase, the action of the moment, how long it has been
running and lets you stop. These are its states:

![Turn bar states](Docs/screenshots/activity.svg)

## Requirements

- Xcode 26 or later.
- iOS 18.0 or later. The app adapts to foldables: outer screen (compact tab
  list), open (tab bar and, optionally, two panes) and half-open (content on top
  and a second tab below).
- An OpenCode v2 server reachable from the iPhone:

  ```sh
  opencode serve --hostname 0.0.0.0 --port 4096
  ```

- To try the browser, a service listening on a reachable interface (for example
  `0.0.0.0:3000`). `localhost` on the iPhone is the iPhone itself.

## Installation and first launch

With FreeMilk's install link: open it on the iPhone, confirm the installation
and, if iOS asks, trust the developer in
*Settings → General → VPN & Device Management*.

From Xcode: open `Opencode.xcodeproj`, choose the **Opencode** scheme and an
iPhone or iPad simulator, and press Run. For a real iPhone select your team in
*Signing & Capabilities* (the bundle id is `com.salva.Opencode`).

When you open the app for the first time:

1. On the computer, start the server with `opencode serve` (see above) and show
   the pairing QR with `sh Docs/scripts/pair-qr.sh`. It needs `qrencode`
   (`brew install qrencode`); without it, the script prints the link.
2. On the iPhone, tap **Scan server QR** and point the camera at the QR. The app
   shows the server it found: confirm with **Add and connect**.
3. If you cannot scan, paste the `opencode://pair…` link with **Paste link**,
   upload a photo of the QR with **From photo** or type the details with
   **Manual**.
4. Open your first session with **New session** or pick an existing one in
   **Server sessions**.

Any server can also be added by hand from *Settings*.

### Connecting over Tailscale

If the computer and the iPhone are on the same Tailscale network, no user or
password is needed: the VPN already encrypts and authenticates the connection.

1. Turn on Tailscale on the computer and on the iPhone.
2. Publish the server over HTTPS, which is the most reliable way:

   ```sh
   opencode serve --hostname 127.0.0.1 --port 4096
   tailscale serve --bg 4096
   ```

   `tailscale serve status` shows the resulting address, of the form
   `https://my-machine.my-tailnet.ts.net`, and with it any device on the tailnet
   can reach the server even if port 4096 is not open.
3. Connect the iPhone. There are two ways:

   - **Connect link** (recommended): generate one with `make v2-pair`, which
     prints an address of the form
     `https://my-machine.my-tailnet.ts.net/auth/connect/<code>`. Copy it
     **whole, with the code**: without the last segment the server answers 404.
     The code expires in **5 minutes** and works only once, so paste it into the
     app without opening it in Safari first (if you open it in the browser, it
     uses up the code and you have to generate another one).
   - **Repository QR**: `sh Docs/scripts/pair-qr.sh` uses, in this order, the IP
     you pass it, the HTTPS address from `tailscale serve`, the Tailscale
     `100.x` address and the local network IP. It also accepts the connect link
     as its first argument
     (`sh Docs/scripts/pair-qr.sh "https://…/auth/connect/<code>"`) or in
     `OPENCODE_CONNECT_URL`, and then the QR is that link.

4. On the iPhone, use **Scan QR** or **Paste link** with the connect link. The
   app redeems it for the server's session cookie and saves the server; from then
   on it asks for neither user nor password. The start screen and
   *Settings → Connection* show the Tailscale status; **Check Tailscale** looks
   at it again.

If the code has expired, the app says so and all you need is to generate another
one with `make v2-pair`. A link without the code is rejected when pasted,
instead of trying the base address (which answers 404).

With Tailscale on, the app needs no user or password even when you are away from
home. Since the server runs without a password, use it only with Tailscale on and
without exposing the port outside your network. If you would rather not use
`tailscale serve`, make it listen only on the Tailscale address:

```sh
opencode serve --hostname "$(tailscale ip -4)" --port 4096
```

In the **Server** section (or in *Settings*), **Open OpenCode's settings** opens
the server's web UI in a browser tab, which is where its settings live. If the
address is a MagicDNS name (`…ts.net`), it is opened over HTTPS.

If the app answers **401 Authentication required**, the server requires its own
password: Tailscale encrypts and limits who gets there, but it does not replace
OpenCode's authentication. Start the server without
`OPENCODE_SERVER_PASSWORD`, type it in *Settings* or include it in the QR with
`OPENCODE_SERVER_PASSWORD=… sh Docs/scripts/pair-qr.sh`. When the server stops
asking for it, the app retries without it and forgets the one it had saved.

The password is stored in the iPhone's Keychain, never in plain text.

## Usage guide

### Sections

The system tab bar has four sections:

- **Session**: the chat, terminal, browser and file tabs, with their tab strip
  and the actions in the navigation bar.
- **Files**: the tree of everything the server can read, from the system's `/` root
  or from the folder you set in *Settings → File tree root*, which is not just a
  starting point: the tree does not go above it. It is a real tree: each folder
  expands with its chevron and its children are requested only when it opens (and
  cached while the section stays open), so a huge folder does not hold up the
  rest. Tapping a file opens it in a code tab of the **Session** section, with
  line numbers and syntax highlighting. Markdown files open in the **preview**
  (with their code blocks highlighted) and from there you switch to the source.
  Long-press a folder to open a terminal in it.
- **Server**: connection, saved servers, Tailscale status and the button to open
  OpenCode's settings.
- **Settings**: servers, URL, password, default folder and internal self-checks.

On the iPhone Duo that bar, and the navigation bar buttons of each section,
appear in the vertical rail on the right.

### Tabs

The top strip (or the bottom one on the outer screen) shows every open tab with
a status dot and, where it applies, the number of unread messages.

- **+** opens the menu: new chat session, new terminal, new browser or reopen the
  terminals that are still alive on the server.
- Tap a tab to activate it; tabs and their order are kept across launches.
- Long-press a tab to see its menu: close, close and terminate (terminals only),
  move left or right, open beside and open below.
- Closing a tab closes neither the session nor kills the terminal. **Close and
  terminate** does call `DELETE /api/pty/{id}`.

### Servers

- You can save several computers. The active server's name appears in the top
  bar: tap it to switch server or add another one.
- Each server keeps its own tabs and its password (in the Keychain). Switching
  server saves the previous one's tabs and restores the new one's.
- **Share QR** (in *Settings → Servers*) shows the active server's QR so you can
  add it on another iPhone. You can leave the password out of the code.
- Long-press a server in *Settings* to forget it.

Accepted QR formats: the connect link `https://…/auth/connect/<code>`, an
`opencode://pair?url=…&password=…` link, the address alone
(`192.168.1.10:4096`), a JSON with `url`, `user` and `password`, or the text
`opencode serve` prints. The connect link is redeemed when it is added and leaves
the session cookie; the rest use the address and, if there is one, the server's
password. If you scan a link with the iPhone camera, iOS offers to open OpenCode
and the server is registered.

### Sessions

- **Server sessions** (list icon in the top bar) reopens the sessions that
  already exist on the computer. If one already has a tab, it is focused.
- Each session in that list shows its identifier under the title. Long-press a
  session and choose **Copy identifier** to paste it into another session's chat
  and cite it.
- **Select** (in that same list) marks several sessions with a tap — **All** does
  too — and **Delete (n)** removes them from the server at once, with their
  child sessions, after confirming.
- Long-press a session to delete it: a menu appears with **Delete session** and,
  once confirmed, it is removed from the server (with its child sessions) and its
  tab is closed if it was open.
- Pull down in a chat to reload it from the server.
- Long-press a message to copy it.
- Long-press a tab to **Rename…**: the name is stored in the tab and, for a
  chat, it is also sent to the server (`PATCH /api/session/{id}`) so the session
  list shows it. An empty name brings back the server's title.

### Chat

Each chat tab is an OpenCode session.

- Type in the bottom composer and press the arrow (or Return) to send.
- Above the composer, three menus choose what the server uses: **agent**
  (every agent the server publishes: `build`, `plan` and the ones you install,
  with the subagents in a section of their own and **Reload agents** at the
  end), **model** (the ones the server publishes, grouped by provider) and
  **power level** (`default`, `low`, `high`, `max`…), which appears only if
  the model has variants. The change is sent to the server and applies to the
  following turns. A new chat is created already on the agent, model and power
  level used last: they travel in `POST /api/session` and, if the server
  ignored them, are applied afterwards with their own routes.
- The catalogue (models, agents and commands) is read when the app opens, when
  it comes back to the foreground, when a chat is opened (at most every 8 s) and
  when the server announces a change (`agent.updated`, `model.updated`,
  `provider.updated`, `config.updated`, `location.shutdown`): an agent installed
  with the app open appears without restarting it. The agents are read for the
  app's folder and for the server's own, and both lists are merged, because a
  server loads a location's agents only for that location and the first answer
  can carry the built-ins alone.
- The event stream asks only for event names the server knows: `GET /api/event`
  accepts its list of types and answers **400** with anything else (the old
  `location.reload` did, leaving the app with no events at all and «No se pudo
  abrir el flujo de eventos» in **Server → Acciones**). If a server still
  refuses the list, the stream is opened again with no filter and the app sorts
  what arrives.
- Type `/` in the composer (or tap the slash button) and the list of the
  server's slash commands appears with their description, next to the app's own:
  **/compact** (compacts the conversation) and **/new** (opens a session).
  Choosing one completes the text and, when sent, it runs on the server instead
  of being sent as a message to the agent: `/compact` with
  `POST /api/session/{id}/compact` and body `{"delivery": "steer"}` —the schema
  only allows `id` and `delivery`, and any other key answers 400—, and the rest
  with `POST /api/session/{id}/command`. The summary is shown in the thread
  while it happens, with its loading symbol, and it says the error if it fails.
- Tapping anywhere else in the chat (messages, header) dismisses the keyboard;
  dragging the conversation does too.
- The header says the turn's phase, not just `running`: **Preparing**,
  **Thinking**, **Writing answer**, **Preparing `bash`**, **`bash` running**,
  **Waiting for permission**, **Waiting for a form**, **Compacting context**,
  **Retry 2**, **Finishing**, **Error** or **Interrupted**; and `ready` when
  nothing is running. The **stop** button appears only while there is something
  to interrupt. The phase is also corrected by what the thread itself says: as
  soon as the agent's message arrives closed and with no step in progress, the
  session goes to `ready` even if the server's end notice never arrives.
- The thread is read in the order it happened: first your prompt and then the
  agent's work. The server does not always return messages in order, so the app
  sorts them by creation time and, when two share a time, the user's prompt goes
  before the answer.
- While the agent works, a fixed bar between the header and the conversation
  shows the phase, the action of the moment —the command, the path, the pattern
  or the error, truncated in the middle—, the elapsed time, the files touched and
  the step's tokens, and keeps **stop** always at hand. It is tinted by the
  moment: amber when it waits for a permission, a form or a retry, green when the
  turn closes. Tapping the bar jumps to the current step; long-pressing it copies
  its detail.
- Steps arrive through the server's event stream and are drawn instantly, with
  their loading symbol: what the agent thinks, the tool it is preparing —with its
  half-written input, exactly as it is typed— and the text it is composing. The
  thread that `/message` returns is still the truth: it is what is read, copied
  and survives a reconnection, so it is polled every 1.5 s while the turn runs
  **and until its answer is in the thread**, even if the end notice is missed,
  and the stream only fills in what has not arrived yet. The thread is asked
  newest first (`order=desc&limit=200`), so a long conversation still gets its
  new messages.
- Each turn carries its number: the end notice of a finished turn never closes
  the next one, which used to leave every other turn «en espera» with no
  result until another prompt was sent. The stream and the notice are left
  behind when a turn starts.
- If the server sends nothing for more than 20 s, the bar says so —"no news 25 s"
  — instead of pretending the agent is still working.
- When it ends, the steps fold on their own to leave the conversation clean.
- The end notice may arrive **before the final message**: the thread is read a
  few more times, a little apart (up to 20 s, saying **Finishing**), and the
  turn is not released until it carries the answer. A message that arrives with
  nothing written yet closes nothing. What already came through the stream stays
  on screen until the thread has it, so a turn is never shown finished with
  nothing in it; if the server never sends it, the chat says so instead of
  staying silent. A turn that failed or was stopped does not wait.
- A running tool does not fold: it shows its command and the output as it
  arrives —the last 12 lines, so it does not drag the view with 10,000—, with
  **View all** in a sheet. If it fails, it expands on its own and turns red.
- The agent's steps (reasoning, tools and shell commands) are foldable blocks:
  they expand on their own while they work and, once finished, **a tap anywhere
  in the block** opens or closes them, not only the arrow. Folded, they show the
  step's first line, so you recognise what it did without taking up the screen.
- Next to the commands button there is a **context** button: it shows what the
  context occupies and what fits (`24.3k/200k`, from which the remainder is
  deduced) and turns amber from 70 % and red from 90 %. Tapping it unfolds what
  is used, what is left and the percentage, and **Compact the conversation**,
  which does the same as `/compact`. What is used comes from the tokens of the
  agent's last turn (input plus cache read plus output), counted since the last
  compaction; the limit, from `limit.context` of the chosen model, and if the
  server does not publish it only the used tokens are shown. The same usage is
  the 2 pt rule under the chat's title (see [Design](#design)).
- Your prompt and the agent's answer are always separate blocks and never fold:
  the answer stays in view, apart from the process that produced it, with its blue
  rule on the left. The answer is **always** interpreted as Markdown —headings,
  lists, quotes and highlighted code blocks—, like the preview of a file: while
  the agent writes it is split a moment after the last change, and at once when
  the turn closes.
- When the agent asks for permission an amber card appears with **Once**,
  **Always** and **Reject**. If it is waiting for the answer to a server form,
  the chat shows the pending question in a notice above the composer.
- Inactive tabs accumulate an unread message counter.
- The conversation scrolls on its own only if you are at the end of the thread:
  if you have scrolled up to read, a **New steps** button appears with the phase
  in progress and the view stays where it was.
- If the event stream drops, the app retries with growing backoff and, on
  reconnecting, resynchronises **every** open chat tab.

### Voice

The prompt can be asked out loud instead of typed: the composer's microphone
dictates it, and what is heard is written in the field, so it can be read and
changed before it is sent.

- **mic** starts dictating and **done** (or the mic again) ends it. What was
  already written stays: the transcript is added to it, with one space between
  the words, and never in place of it.
- While it listens, the notice above the field carries the level and the
  transcript as it arrives, so a silent room is not taken for a closed
  microphone.
- The audio stays on the iPhone when the recognizer can work on the device
  (`supportsOnDeviceRecognition`), which is asked for first; what is said is
  transcribed in the app's language.
- A prompt that is not sent is not left listening: it stops on its own after a
  minute. The first time iOS asks for the microphone and for speech
  recognition, and if they are denied the notice says where to allow them.
- What is said is text: the app still sends it to the server as a message, so
  the agent is asked the same way as with the keyboard.

### Turn notifications

When a turn ends with the app in the background —or closed, until iOS suspends
scheduling—, a notification says so with the chat's name: that the agent has
finished, that it failed or that it was stopped, and tapping it opens that
conversation. The chat on screen is not announced, because its end is already
seen there.

- **Settings → Agent permissions** turns these notifications on or off (on by
  default, with its own switch next to the permissions'); turning them on asks
  iOS for permission to show them.

### Permission notifications

When the agent asks for permission, a notification with **Once**, **Always** and
**Reject** lets it be answered with the app in the background or closed, without
opening it: the action sends the decision to the server with a background
request. Opening the notification does not answer anything; it opens the app and
the permission stays in the chat card, next to the ones answered from the app.

- While the app runs (also in the background, until iOS suspends it) the
  notification arrives at once, except for the chat on screen, which shows its
  card instead.
- With the app closed, iOS decides when it wakes it to look at the server
  (`BGAppRefreshTask`, declared in Info.plist with the `fetch` background mode):
  the notification may take a few minutes, not seconds. iOS never delivers
  anything new by itself, and an instant arrival would need a silent push from a
  server of your own (APNs, with its key and a paid Apple Developer account),
  which the app does not have.
- **Settings → Agent permissions** turns these notifications on or off (on by
  default). Turning them on asks iOS for permission to show them; if the user
  has denied it, the section says so and offers the way to the iOS settings,
  instead of a switch that is on with nothing ever arriving.

### The turn in the Dynamic Island

While the agent works, the turn also lives outside the app: the Dynamic Island
and the Lock Screen say what it is doing, the action of the moment, how long it
has been and how many files it has touched. Tapping it opens the chat that turn
belongs to.

- It is a **Live Activity**, started by the app when the agent begins working
  while the app is open, because iOS does not let a suspended app start one.
  It is kept in step from then on: a new state at most every 1.5 s, and at once
  when the phase changes. The island counts the time on its own.
- When the turn ends the card says how it went (finished, stopped, error) and
  **stays** in the island and on the Lock Screen until the user taps it or opens
  the app; the app ends the finished cards when it is opened. It used to go away
  on its own after a few seconds, before it could be read.
- With two chats working at once the island follows the turn that started last,
  and it does not jump from one to the other on every step.
- The widget extension (`OpencodeWidgets`) draws it and the type the app and the
  extension share lives in the `TurnActivityKit` package: `ActivityAttributes`
  has to be one definition both compile against, and a copy in each target
  fails silently in the widget.
- **Settings → Dynamic Island and Lock Screen** says whether iOS has Live
  Activities turned off for the app, and offers the way to the iOS settings.

### Terminal

The terminal is a real PTY on the server, in the folder you choose.

- OpenCode 2.2 broke the classic PTY: `POST /api/pty` answers 500. The app then
  uses the persistent terminal
  (`POST /api/experimental/session/{id}/terminal`, announced in
  `capabilities.persistentPty`), which lives inside a server session called
  **Terminal**; the app creates it the first time and reuses it, and it does not
  appear in **Server sessions**. With earlier servers, which do not have that
  route, the classic PTY is still used.
- The view connects over WebSocket and reuses the scrollback when switching tabs.
- If the connection drops, it retries with growing backoff and the output
  `cursor`, without losing what the process wrote meanwhile.
- When the app is opened again, the terminals still alive on the server are
  rebuilt and the ones that ended show their exit code.
- The keyboard belongs to the app (see [Own keyboard](#own-keyboard)): under the
  terminal there is the key bar with `esc`, `tab`, arrows, Home/End, Page Up/Page
  Down, F1–F12, **paste** and the `⌃`, `⌥`, `⇧` and `⌘` modifiers, in the same
  black style as the chat keys; **⌨ own** opens the app's full QWERTY keyboard
  and, while it is open, the bar steps aside so as not to repeat the keys. The
  **keyboard button in the top bar** (in the Duo's rail) shows or hides the
  terminal's keyboard: one tap when there is a keyboard closes it, and another
  shows it again. A tap outside the terminal (in the bar, in the header or
  anywhere else) dismisses the system keyboard, and a **double tap inside the
  terminal** dismisses both the system keyboard and the app's own.
- If the connection drops, the tab says so and offers **Reconnect**; it stops
  retrying on its own after several attempts so as not to hide the reason.
- If the default folder does not exist on the server (for example, saved on
  another computer), the terminal opens in the server's own folder instead of
  failing with a 500 error.
- When the process ends, the tab shows its exit code and offers **New terminal**
  in the same folder.

### Browser

A native WKWebView to open any service on the LAN or the VPN.

- Type the address in the top bar; `http://` is added if it is missing.
- Back, forward, reload and the page title live in the tab.
- Only http/https are allowed. There is no proxy and no server credentials are
  injected: the URL must be reachable from the iPhone.
- When opening **New browser**, the clipboard button pastes the link, and if the
  server is reachable over Tailscale its address appears with **Copy**,
  **Paste** and **Use**.
- The page is kept when switching tab or layout.

### Foldables and screens

- **Outer / closed**: the active tab fills the screen and the compact tab strip
  stays at the bottom.
- **Open**: tab bar on top and content full screen; with the pane menu you can pin
  a second tab beside it. On the iPhone Duo the right strip is 84 pt wide and it
  shares the time, Wi-Fi, signal, battery and Dynamic Island vertically. The app
  uses **native** bars so the system places them in that strip: a `TabView` with
  **Session**, **Files**, **Server** and **Settings** (with
  `defaultTabBarPlacement(.sidebar)` on iOS 27) and the navigation bar buttons
  (server, server sessions and reconnect) in the same rail, **below** the time,
  Wi-Fi, signal and battery. A custom bar does not move into the rail: the system
  only places native container bars there.
- **Half-open**: content on top and a terminal or a browser below, separated by
  the hinge line. The app picks the second tab if one is available.

WebSockets and views are kept when folding or unfolding.

### Own keyboard

Terminal tabs have their own keyboard, with the keys iOS does not offer. It is
built in SwiftUI and always in view: it does not rely on `inputView` tricks that
iOS may ignore.

- Under the terminal, a scrollable bar with `⌃`, `⌥`, `⇧` and `⌘`, `esc`,
  `tab`, the arrows, `⌫`, `⏎`, **paste** and `F1`…`F12`. A modifier is tapped
  to arm it (it stays marked) and applies to the next key; then it is released
  on its own.
- **⌨ own** opens the full keyboard: the function strip, the modifier row, `esc`,
  `tab`, Home, End, Page Up, Page Down, the arrows and the QWERTY with symbols,
  `⌫`, `space`, `⏎` and **paste**. Opening it dismisses the system keyboard so
  two are not stacked; tapping the terminal brings it back.
- The file viewer's line numbers and highlighting are computed once per load and
  off the main thread, and a huge file is trimmed to the first 4,000 lines so the
  tab does not freeze.

`⌥` and `⌘` are sent as meta (`ESC` + key), because a remote PTY does not
receive Cmd; `⌘K` clears the screen as on macOS. With a hardware keyboard the
shortcuts in the next table still apply.

With a Mac keyboard or an external keyboard:

| Action | Shortcut |
| --- | --- |
| New session | `⌘T` |
| New terminal | `⌘⇧T` |
| New browser | `⌘⇧B` |
| Close tab | `⌘W` |
| Next / previous tab | `⌃⇥` / `⌃⇧⇥` |
| Next / previous tab | `⌘⇧]` / `⌘⇧[` |
| Go to tab n | `⌘1` … `⌘9` |
| Terminal: interrupt | `⌃C` |
| Terminal: clear | `⌃L` or `⌘K` |

In terminal tabs the control shortcuts go to the PTY; in chat and browser
`⌘`+letter still goes to the system.

### Settings

- Saved servers: add with QR, share QR and forget.
- URL, user and password of the active server.
- **OpenCode settings**: opens the server's web UI in a browser tab, over HTTPS
  if it is a Tailscale address.
- Default folder for sessions and terminals.
- File tree root: the folder **Files** opens in and the limit up to which you can
  go up with `..`.
- Test connection and server version, next to how much the server publishes
  right now (agents, models and commands) and **Reload**: with an agent that the
  chat does not list, it says whether the server leaves it out or the app does
  not read it.
- Shortcut list.
- A tap outside a text field (or dragging the list) dismisses the keyboard; a tap
  in another field moves the focus.
- **Self-checks**: pure-logic tests (tab serialisation, routing by `sessionID`,
  key table, browser URL, message parser, turn activity reducer, Markdown blocks,
  QR codes, saved servers, persistent terminal and its WebSocket control frames).

## Architecture

```
Opencode/
  Models/       Tab, settings, servers, messages and turn activity
  Networking/   HTTP/SSE client, PTY WebSocket and Keychain
  Store/        AppModel (servers, tabs, events) and workspaces
  Chat/         Model, activity bar, chat tab view and dictation
  Terminal/     Key table, own keyboard, PTY session and SwiftTerm view
  Browser/      WKWebView, address bar and URL validation
  Files/        Server tree, Markdown in blocks and highlighted viewer
  Views/        Adaptive root, tabs, settings, QR pairing and sessions
  Support/      Generic JSON, theme, haptics, keyboard, addresses, the
                dictation's text and self-checks
Docs/
  screenshots/  Interface views used in this README
  scripts/      pair-qr.sh: pairing QR in the computer's terminal
Tests/          Unit tests of the pure logic (swift test, no simulator)
Package.swift   SwiftPM package that compiles that logic for the tests
```

API assumptions:

- OpenCode v2 endpoints: `/api/info`, `/api/health`, `/api/location`,
  `/api/session` (create and list), `/api/session/{id}/prompt`,
  `/api/session/{id}/message`, `/api/session/{id}/model`,
  `/api/session/{id}/agent`, `/api/session/{id}/command`, `/api/event`,
  `/api/fs/list`, `/api/fs/read/*`, `/api/pty`, `/api/pty/{id}/connect`,
  `/api/pty/{id}/connect-token`,
  `/api/experimental/session/{id}/terminal`,
  `/api/experimental/persistent-pty/{id}`,
  `/api/experimental/persistent-pty/{id}/connect`,
  `/api/experimental/persistent-pty/{id}/connect-token`, `/api/model`,
  `/api/agent`, `/api/command` and `/api/session/{id}/permission`.
- OpenCode 2.2 terminals are the persistent ones: they are created in a session
  (`POST /api/experimental/session/{id}/terminal`), and their WebSocket sends the
  bytes as binary frames and the notices (`attached`, `exited`) as JSON text. The
  classic PTY (`POST /api/pty`) answers 500 in 2.2 and stays as an alternative
  for earlier servers.
- Permissions are answered with `{"decision": "once" | "always" | "reject"}`. The
  model and the agent are changed with `POST` to their routes (`{"model": {"id",
  "providerID", "variant"}}` and `{"agent": …}`) and slash commands with
  `{"name", "text"}`.
- `GET /api/agent` answers `{"location": {"directory": …}, "data": […]}` with
  **every** agent it registered for that location: the built-ins (`build` and
  `plan`, the subagents `general` and `explore`, the hidden `title`, `summary`
  and `compaction`), the project's `.opencode/agent(s)` files, `opencode.json`,
  the global folder and the plugins. The agent a session with no selection uses
  comes first; `mode` is `primary`, `subagent` or `all`, and only `hidden` keeps
  an agent out of the menus. The server never filters: it lists the subagents,
  which the app shows in a section apart, and it only takes
  `location[directory]`, so the app merges the app's folder with the server's
  own.
- `POST /api/session` takes `agent`, `model` (with its `variant`) and
  `location`: a new session is created already on the last used selection.
  `GET /api/session/{id}` answers its `agent` and `model` when it has one.
- The `/api/event` stream is filtered by `types` and feeds the turn bar:
  `session.execution.*`, `session.step.*`, `session.text.*`,
  `session.reasoning.*`, `session.tool.*`, `session.retry.scheduled`,
  `session.compaction.*`, `permission.*` and `form.*`. Each event is reduced to a
  phase, duplicates are discarded by `ordinal` as are the ones that arrive late,
  and the thread still rules: `/api/session/{id}/message` is what is read and
  what survives a reconnection. `agent.updated`, `model.updated`,
  `provider.updated`, `config.updated` and `location.reload` read the catalogue
  again, and `session.agent.selected` and `session.model.selected` put the chat's
  menus in line with a selection another client made.
- Servers that no longer publish `/api/info` answer with their web page: the app
  checks `/api/health` and `/api/location` for the version and the default
  folder.
- The location travels as `location[directory]=…`; PTY responses come wrapped in
  `{ location, data }` and session ones in `{ data }`. A location the server
  cannot open returns 500, so when creating a terminal it is retried without a
  location and the `cwd` the server returns is used.
- `/api/fs/list` and `/api/fs/read/*` receive paths relative to the location;
  with the root as the location, the tree shows the server's whole system.
- The PTY WebSocket sends UTF-8 text and a `0x00` + JSON control frame with the
  `cursor`.
- Responses and events are read with a generic JSON so new server fields are
  tolerated.

## Design

The interface follows OpenCode's web visual system: near-black canvas
(`#0A0A0A`), one monospaced typeface, 1 px rules instead of shadows, 2–6 px
corners and one blue accent used sparingly.

- **Type**: the session title at 16 pt, the thread's text at 12–13 pt,
  uppercase labels at 10 pt with tracking and meta lines at 11 pt. Nothing that
  is read is drawn under 10 pt, and the numbers that tick are monospaced digits.
- **Tap targets**: the visible control stays small, as on the site, and its tap
  target grows to 44 pt (`OCTheme.tapTarget`). The tab strip is 44 pt tall, a
  tab's close mark keeps a 28 pt box inside it, and **+** keeps a 30 pt box with
  a 44 pt target.
- **Tab strip**: the active tab is the one with a raised surface and a 1 px
  bright rule on top; each tab shows its state dot, its name and its unread
  count, and the whole tab is one VoiceOver element.
- **Context rule**: a 2 pt rule under the chat's title shows how full the
  context is (`24.3k/200k`). It turns amber from 70 % and red from 90 %, so the
  limit is seen without opening the menu, and it only appears when the server
  publishes the model's limit.
- **Permission card**: a flat panel with a single amber rule on top (not a
  rounded card with a coloured left border) and a lock that beats while it
  waits for an answer, because answering it is the only thing that moves the
  turn.
- **First screen**: with no server saved, it shows the pairing QR and the
  `opencode serve` command with a copy button, so the command is not typed by
  hand.

## Performance and stability

The turn arrives through the event stream and the thread is also read again
every 1.5 s: the app draws many times per second, which shows in long
conversations.

- Each message and each step is drawn again **only when it changed**: publishing
  the same value does not rebuild the whole conversation.
- The answer is read as Markdown **off the main thread**, once per change and
  a moment after the last one while the agent writes; the turn bar and the steps
  only show the beginning or the last 12 lines, never the whole block.
- The thread rules the stream: once the server has closed the turn's message,
  nothing from the stream reopens a step, changes its output or is added behind
  it. A step the stream missed the notice of used to stay «running» for ever,
  with the answer underneath and no way to see it until another prompt.
- While the agent writes, the thread follows the end **without animation** (an
  animation for every piece left the scroll behind and the thread short of its
  end); the animation is kept for the close of the turn and for the **New
  steps** button.
- The terminal gathers what arrives (a command like `yes` sends thousands of
  frames per second) and hands it over every 16 ms, with a limit: it used to
  leave the app inside the terminal and stop answering. A piece that is not
  UTF-8 is dropped in a bounded loop, not byte by byte.
- Connecting does not happen twice at once (the start, the return to the
  foreground and **Reconnect**): one event stream and one poll per server.
  Coming back to the foreground resumes the poll of the sessions that are still
  working.
- A tab opened with no connection no longer stays on **Preparing tab**: it keeps
  its view and loads when the server is back.

`Tests/OpencodeCoreTests/StreamTextTests.swift` covers what the turn adds up
(deltas are appended in place with the same rule as the merger) and that what
the bar shows stays bounded.

## Checks

In **Settings → Self-checks** the pure-logic tests run: tab and workspace
serialisation, event routing by `sessionID`, key table and own keyboard, browser
URL validation, message parser, QR code reading and saved servers.

The unit tests live in `Tests/OpencodeCoreTests` and run on the Mac with
`swift test` from the repository root. `Package.swift` compiles only the pure
logic (models, parsers, HTTP and WebSocket client, key table, file tree,
Markdown, addresses and pairing), so they need neither simulator nor server. They
cover tabs and workspace, connect links and QR, saved servers, message parser,
the turn activity (from the event to the phase, with duplicates and out-of-order
events), the mixing of the thread and the stream, Markdown in blocks, models,
agents and slash commands, the key table and the PTY frames, file chunking,
browser URLs, Tailscale detection, the permissions kept for their notifications,
the dictation's text (what is heard is cleaned and joined to the draft, never in
place of it) and the app's internal self-checks.

The app is built with Xcode (the **Opencode** scheme). The tests do not replace
checking the interface: the foldable, the Mac keyboard and the screens are only
checked in a simulator or on a physical foldable iPhone. The repository has no CI
configuration.

## Known limitations

- The permission notifications can be answered without opening the app; their
  arrival with the app fully closed is up to iOS's background refresh, so it may
  take a few minutes, and an instant arrival would need a silent push from a
  server of your own (APNs).
- No port proxy: the browser URL is typed by hand.
- Each server keeps its own tabs on the device; the state of chats and terminals
  lives on the server.
- The split pane and the bottom tab are saved as a preference, but the foldable's
  exact posture is approximated by the available width.
- The pairing QR is generated by the computer (`Docs/scripts/pair-qr.sh`) or by
  another iPhone with the app; `opencode serve` does not print it by itself.
- The simulator camera does not read QR codes: in the simulator use **Manual**,
  **Paste link** or **From photo**.
- The session persistent PTY (`/api/experimental/session/{id}/terminal`) is left
  out of this version because it is experimental.
