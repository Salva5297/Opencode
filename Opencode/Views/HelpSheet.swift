import SwiftUI

/// What each part of the app is for, in the order someone meets it.
///
/// The app has several things that are not obvious the first time —agent,
/// model, power level, context, turn bar, permissions— and they were only
/// explained in scattered hints. They are all here, reachable from Settings and
/// from an empty chat.
struct HelpSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                OCTheme.canvas.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text(app.t(
                            "Todo lo que hace la app, en el orden en que te lo vas encontrando.",
                            "Everything the app does, in the order you come across it."
                        ))
                        .font(OCTheme.mono(12))
                        .foregroundStyle(OCTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                        ForEach(HelpTopic.all) { topic in
                            topicCard(topic)
                        }

                        Button(app.t("Entendido", "Got it")) { dismiss() }
                            .buttonStyle(OCSecondaryButtonStyle())
                            .padding(.top, 4)
                    }
                    .padding(18)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle(app.t("Cómo funciona", "How it works"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .accessibilityLabel(app.t("Cerrar la ayuda", "Close the help"))
                }
            }
            .toolbarBackground(OCTheme.canvas, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
        .presentationBackground(OCTheme.canvas)
    }

    private func topicCard(_ topic: HelpTopic) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Image(systemName: topic.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(OCTheme.accent)
                    .frame(width: 16)

                Text(app.t(topic.titleES, topic.titleEN))
                    .font(OCTheme.mono(12, weight: .semibold))
                    .foregroundStyle(OCTheme.textBright)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(app.t(topic.textES, topic.textEN))
                .font(OCTheme.mono(11))
                .foregroundStyle(OCTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 23)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: OCTheme.radiusPanel, style: .continuous)
                .fill(OCTheme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: OCTheme.radiusPanel, style: .continuous)
                .stroke(OCTheme.border, lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }
}

/// One subject of the help. The copy lives in both languages and `AppModel.t`
/// picks one, so the sheet follows the app's language like everything else.
struct HelpTopic: Identifiable {
    let id: Int
    let symbol: String
    let titleES: String
    let titleEN: String
    let textES: String
    let textEN: String

    static let all: [HelpTopic] = [
        HelpTopic(
            id: 0,
            symbol: "server.rack",
            titleES: "El servidor",
            titleEN: "The server",
            textES: "OpenCode corre en tu ordenador y la app habla con él por la red local o por Tailscale. Guarda su dirección y su contraseña en el Llavero. Sin servidor no hay nada con lo que trabajar: se añade escaneando su QR o pegando el enlace de conexión.",
            textEN: "OpenCode runs on your computer and the app talks to it over the local network or Tailscale. It keeps its address and password in the Keychain. Without a server there is nothing to work with: add one by scanning its QR or pasting the connect link."
        ),
        HelpTopic(
            id: 1,
            symbol: "rectangle.on.rectangle",
            titleES: "Las pestañas",
            titleEN: "The tabs",
            textES: "Cada pestaña es una conversación con el agente, una terminal en el servidor, una página web o un fichero. Mantienen su estado al cambiar de una a otra, y se cierran con ⌘W o con el aspa.",
            textEN: "Each tab is a conversation with the agent, a terminal on the server, a web page or a file. They keep their state when you switch, and close with ⌘W or the cross."
        ),
        HelpTopic(
            id: 2,
            symbol: "bubble.left.and.text.bubble.right",
            titleES: "La sesión",
            titleEN: "The session",
            textES: "Cada chat es una sesión del servidor: la conversación vive allí, así que es la misma que ves en el ordenador. «Sesiones» en la barra de arriba abre las que ya existen. La respuesta llega del servidor y se enseña con formato Markdown, en cuanto el servidor cierra el turno, aunque el flujo de eventos se adelante o pierda algún aviso.",
            textEN: "Each chat is a server session: the conversation lives there, so it is the same one you see on the computer. “Sessions” in the bar above opens the ones that already exist. The answer comes from the server and is shown as Markdown, as soon as the server closes the turn, even if the event stream gets ahead or misses a notice."
        ),
        HelpTopic(
            id: 3,
            symbol: "person.crop.circle",
            titleES: "Agente, modelo y nivel",
            titleEN: "Agent, model and level",
            textES: "La fila de encima del teclado elige quién responde (el agente), con qué modelo piensa y, si ese modelo lo permite, con cuánta potencia (default, low, high, max). El menú de agentes lista todos los que publica el servidor, con los subagentes aparte y «Actualizar agentes» al final. La elección vale para esta sesión, se hace en el servidor y la hereda la sesión nueva que abras.",
            textEN: "The row above the keyboard chooses who answers (the agent), which model it thinks with and, when that model allows it, how much power it uses (default, low, high, max). The agent menu lists every agent the server publishes, with the subagents apart and “Reload agents” at the end. The choice is for this session, is made on the server and the new session you open inherits it."
        ),
        HelpTopic(
            id: 4,
            symbol: "play.circle",
            titleES: "La barra del turno",
            titleEN: "The turn bar",
            textES: "Mientras el agente trabaja, la barra bajo el título dice la fase (razonando, escribiendo, ejecutando un comando), la acción del momento, cuánto lleva y deja detenerlo. Si el servidor calla, lo dice en vez de fingir que sigue. Al acabar llega la respuesta del servidor; si el aviso de fin se adelanta, la barra dice «Terminando» y el chat espera a tenerla.",
            textEN: "While the agent works, the bar under the title says the phase (thinking, writing, running a command), the action of the moment, how long it has been and lets you stop it. If the server goes quiet it says so instead of pretending it is still going. At the end the server's answer arrives; if the end notice comes first, the bar says “Finishing” and the chat waits until it has it."
        ),
        HelpTopic(
            id: 5,
            symbol: "gauge.with.dots.needle.67percent",
            titleES: "El contexto",
            titleEN: "The context",
            textES: "La línea fina bajo el título es lo llena que está la conversación respecto al tope del modelo. Cuando se acerca al final, «Compactar la conversación» la resume para poder seguir sin perder el hilo.",
            textEN: "The thin line under the title is how full the conversation is against the model's limit. When it gets close to the end, “Compact the conversation” sums it up so you can carry on without losing the thread."
        ),
        HelpTopic(
            id: 6,
            symbol: "lock",
            titleES: "Los permisos",
            titleEN: "The permissions",
            textES: "Antes de ejecutar un comando o tocar ficheros, el agente puede pedir permiso. La tarjeta sobre el compositor lo concede una vez, siempre o lo rechaza. Con las notificaciones activas se responde sin abrir la app.",
            textEN: "Before running a command or touching files, the agent may ask for permission. The card over the composer grants it once, always, or rejects it. With notifications on you can answer without opening the app."
        ),
        HelpTopic(
            id: 7,
            symbol: "circle.dashed",
            titleES: "Fuera de la app",
            titleEN: "Outside the app",
            textES: "Mientras hay un turno en marcha, la isla dinámica y la pantalla de bloqueo dicen qué está haciendo y cuánto lleva: al tocarlas vuelves a su chat. Cuando el turno termina, la tarjeta dice cómo fue y se queda hasta que la pulses o abras la app, y —con la app fuera— llega una notificación que abre esa conversación. Si el agente necesita un permiso, llega una notificación con «Una vez», «Siempre» y «Rechazar».",
            textEN: "While a turn is running, the Dynamic Island and the Lock Screen say what it is doing and for how long: tap to come back to its chat. When the turn ends, the card says how it went and stays until you tap it or open the app, and —with the app away— a notification arrives that opens that conversation. If the agent needs a permission, a notification arrives with “Once”, “Always” and “Reject”."
        ),
        HelpTopic(
            id: 8,
            symbol: "folder",
            titleES: "Archivos y terminal",
            titleEN: "Files and terminal",
            textES: "«Archivos» recorre el árbol del servidor desde la raíz que fijes en Ajustes, y abre cada fichero con colores. «Terminal» es un shell de verdad en el servidor; la barra de teclas añade ⌘, ⌃, ⌥, ⇧, esc y tab.",
            textEN: "“Files” walks the server's tree from the root you set in Settings, and opens each file with colours. “Terminal” is a real shell on the server; the key bar adds ⌘, ⌃, ⌥, ⇧, esc and tab."
        )
    ]
}
