# Snapshots of the iPhone Duo

The app is universal and adapts to a foldable: these are the same screens on
the **outer screen** (closed) and on the **inner one** (open). They are interface
views drawn from the implemented design, not device screenshots.

| Screen | Closed (outer) | Open (inner) |
| --- | --- | --- |
| **Voice** (new) | [voice](closed/voice.svg) | [voice](open/voice.svg) |
| Chat | [chat](closed/chat.svg) | [chat](open/chat.svg) |
| Terminal | [terminal](closed/terminal.svg) | [terminal](open/terminal.svg) |
| Browser | [browser](closed/browser.svg) | [browser](open/browser.svg) |
| Files | [files](closed/files.svg) | [files](open/files.svg) |
| Viewer | [viewer](closed/viewer.svg) | [viewer](open/viewer.svg) |
| Server sessions | [sessions](closed/sessions.svg) | [sessions](open/sessions.svg) |
| Pairing | [pairing](closed/pairing.svg) | [pairing](open/pairing.svg) |
| Settings | [settings](closed/settings.svg) | [settings](open/settings.svg) |

## How each posture is drawn

- **Closed** (390 × 844): the outer screen is compact, so the active tab fills
  it, the navigation bar carries the section's actions and the compact tab strip
  sits at the bottom, above the system bar with the four sections.
- **Open** (860 × 700): the content is full screen with the tab strip on top and
  the second tab pinned beside it, and the right rail (84 pt) holds the time,
  Wi-Fi, signal and battery, the navigation bar's actions below them and the four
  sections at the bottom, as the system places the native bars there.

## What each snapshot shows

- **Voice**: the microphone in the composer, lit while it listens; the notice
  above the field carries the level and the transcript as it arrives, and what is
  heard is written in the field when it ends, so it can be read and changed
  before it is sent.
- **Chat**: the turn bar with the phase, the step in progress and stop; the
  context as a 2 pt rule under the title; the process folded and the answer
  apart, with its Markdown.
- **Terminal**: the real PTY on the server with the app's own keys below it; on
  the open screen, a second terminal in another folder beside it.
- **Browser**: a native `WKWebView` with its address bar; on the open screen, the
  terminal beside it to call the same service.
- **Files** and **Viewer**: the server's tree, with a folder's children requested
  only when it opens, and the file in a code tab with the gutter and syntax
  highlighting; on the open screen, the tree beside the file and the source
  beside the Markdown preview.
- **Sessions**: the sessions that already exist on the server, with the
  identifier and when they were last used; on the open screen, the session opens
  in the pane beside the list.
- **Pairing**: the QR scanner and the other ways in (a photo, a pasted link or
  the details by hand); on the open screen the form keeps a readable column.
- **Settings**: servers, connection, internal checks and shortcuts.
