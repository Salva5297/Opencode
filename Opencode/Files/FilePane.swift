import SwiftUI
import UIKit

/// Visor de un fichero del servidor. Pinta el texto por líneas (solo las
/// visibles) con números, resaltado de sintaxis y, en los Markdown, una vista
/// previa renderizada que hace el documento legible sin salir de la app.
struct FilePane: View {
    @EnvironmentObject private var model: AppModel

    // Sin `@ObservedObject` la pestaña no se enteraba de cuándo terminaba la
    // carga y había que cambiar de pestaña y volver para ver el fichero.
    @ObservedObject var document: FileDocument

    @State private var showPreview: Bool

    init(document: FileDocument) {
        _document = ObservedObject(wrappedValue: document)
        _showPreview = State(initialValue: document.isMarkdown)
    }

    var body: some View {
        ZStack {
            OCTheme.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                header
                OCDivider()
                content
            }
        }
        .task {
            if document.text == nil {
                await document.load(client: model.client)
            }
        }
    }

    // MARK: - Cabecera

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(document.fileName)
                    .font(OCTheme.mono(13, weight: .medium))
                    .foregroundStyle(OCTheme.textBright)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if document.isMarkdown, document.text != nil {
                    Button(showPreview ? model.t("código", "code") : model.t("vista", "view")) {
                        showPreview.toggle()
                    }
                    .buttonStyle(OCGhostButtonStyle())
                }

                if document.text != nil {
                    Button {
                        UIPasteboard.general.string = document.text
                        Haptics.success()
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(OCGhostButtonStyle())
                    .accessibilityLabel(model.t("Copiar", "Copy"))
                }

                Button {
                    Task { await document.reload(client: model.client) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(OCGhostButtonStyle())
                .accessibilityLabel(model.t("Recargar archivo", "Reload file"))
            }

            HStack(spacing: 6) {
                Text(document.path)
                    .font(OCTheme.mono(9))
                    .foregroundStyle(OCTheme.textMuted)
                    .lineLimit(1)
                    .truncationMode(.head)

                Spacer(minLength: 4)

                if document.text != nil {
                    Text("\(document.lineCount) \(model.t("líneas", "lines"))")
                        .font(OCTheme.mono(9))
                        .foregroundStyle(OCTheme.textFaint)

                    if document.highlighted {
                        Text(model.t("resaltado", "highlighted"))
                            .font(OCTheme.mono(9))
                            .foregroundStyle(OCTheme.textFaint)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(OCTheme.canvas)
    }

    // MARK: - Contenido

    @ViewBuilder
    private var content: some View {
        if let error = document.error, document.text == nil {
            errorState(error)
        } else if document.text == nil {
            loadingState
        } else if showPreview, document.isMarkdown {
            MarkdownPreview(text: document.text ?? "")
        } else {
            sourceView
        }
    }

    private var sourceView: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if document.lines.isEmpty, document.lineCount > 0 {
                    // El resaltado se calcula fuera del hilo principal; con
                    // ficheros grandes esto evita una pestaña en blanco.
                    ProgressView()
                        .tint(OCTheme.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 180)
                }

                ForEach(document.lines) { line in
                    lineRow(line)
                }

                if document.truncated {
                    Text(model.t(
                        "Vista previa: las primeras \(document.lines.count) líneas de \(document.lineCount).",
                        "Preview: the first \(document.lines.count) lines of \(document.lineCount)."
                    ))
                    .font(OCTheme.mono(9))
                    .foregroundStyle(OCTheme.textFaint)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(OCTheme.surface)
                }
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .textSelection(.enabled)
    }

    private func lineRow(_ line: DocumentLine) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Text(line.number)
                .font(OCTheme.mono(10))
                .foregroundStyle(OCTheme.textFaint)
                .frame(width: document.gutterWidth, alignment: .trailing)
                .padding(.trailing, 8)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(OCTheme.surface)
                .overlay(alignment: .trailing) {
                    Rectangle()
                        .fill(OCTheme.borderSoft)
                        .frame(width: 1)
                }

            Text(line.attributed)
                .font(OCTheme.mono(11))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 8)
                .padding(.trailing, 14)
        }
    }

    private var loadingState: some View {
        VStack(spacing: 10) {
            ProgressView()
                .tint(OCTheme.textSecondary)
            OCEyebrow(text: model.t("Cargando archivo", "Loading file"))

            Text(document.path)
                .font(OCTheme.mono(10))
                .foregroundStyle(OCTheme.textMuted)
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorState(_ error: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 18))
                .foregroundStyle(OCTheme.amber)

            Text(error)
                .font(OCTheme.mono(11))
                .foregroundStyle(OCTheme.amber)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Button(model.t("Reintentar", "Retry")) {
                Task { await document.reload(client: model.client) }
            }
            .buttonStyle(OCSecondaryButtonStyle())
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
