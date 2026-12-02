import SwiftUI

struct TabStripView: View {
    @EnvironmentObject private var model: AppModel

    var compact = false
    var onNewBrowser: (() -> Void)?

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(model.tabs) { item in
                        TabItemView(item: item, isActive: item.id == model.activeTabID, compact: compact)
                    }
                }
                .padding(.horizontal, 6)
            }

            NewTabMenu(compact: compact, onNewBrowser: onNewBrowser)
                .padding(.horizontal, 8)
        }
        .frame(height: OCTheme.tapTarget)
        .background(OCTheme.canvas)
        .overlay(alignment: .bottom) {
            OCDivider()
        }
    }
}

private struct TabItemView: View {
    @EnvironmentObject private var model: AppModel

    let item: TabItem
    let isActive: Bool
    let compact: Bool

    /// Name being edited while the rename dialog is open.
    @State private var draftTitle = ""
    @State private var isRenaming = false

    var body: some View {
        HStack(spacing: 6) {
            OCStatusDot(color: model.indicator(for: item).color, size: 4)
                .opacity(model.indicator(for: item) == .none ? 0 : 1)

            Image(systemName: item.tab.iconName)
                .font(.system(size: 10))
                .foregroundStyle(isActive ? OCTheme.textSecondary : OCTheme.textFaint)

            Text(model.title(for: item))
                .font(OCTheme.mono(12, weight: isActive ? .medium : .regular))
                .foregroundStyle(isActive ? OCTheme.textBright : OCTheme.textMuted)
                .lineLimit(1)
                .frame(maxWidth: compact ? 110 : 160, alignment: .leading)

            if model.unread(for: item) > 0 {
                Text("\(min(model.unread(for: item), 99))")
                    .font(OCTheme.mono(9, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(OCTheme.accent)
                    )
            }

            // The close mark stays small, as on the site, and its tap target
            // grows to the strip's height so it is not a 13 pt bullseye.
            Button {
                model.closeTab(item.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(isActive ? OCTheme.textSecondary : OCTheme.textFaint)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.t("Cerrar \(model.title(for: item))", "Close \(model.title(for: item))"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(isActive ? OCTheme.surfaceRaised : Color.clear)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(isActive ? OCTheme.textBright : Color.clear)
                .frame(height: 1)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            model.selectTab(item.id)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .accessibilityValue(unreadValue)
        .contextMenu {
            Button {
                draftTitle = model.title(for: item)
                isRenaming = true
            } label: {
                Label("Renombrar…", systemImage: "pencil")
            }

            Divider()

            Button("Cerrar") { model.closeTab(item.id) }
            if case .terminal = item.tab {
                Button("Cerrar y terminar", role: .destructive) {
                    model.closeTab(item.id, terminate: true)
                }
            }
            Divider()
            Button("Mover a la izquierda") { model.moveTab(item.id, by: -1) }
            Button("Mover a la derecha") { model.moveTab(item.id, by: 1) }
            if item.id != model.activeTabID {
                Divider()
                Button("Abrir al lado") { model.setSplit(item.id) }
                Button("Abrir abajo") { model.setBottom(item.id) }
            }
        }
        .alert("Renombrar pestaña", isPresented: $isRenaming) {
            TextField("Nombre", text: $draftTitle)

            Button("Guardar") {
                model.renameTab(item.id, to: draftTitle)
                Haptics.tap()
            }

            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("El nombre vacío devuelve el título que da el servidor. En un chat se cambia también en el servidor.")
        }
    }

    /// What the tab says for VoiceOver: the unread count, if any.
    private var unreadValue: String {
        let count = model.unread(for: item)
        guard count > 0 else { return "" }
        return model.t("\(count) mensajes sin leer", "\(count) unread messages")
    }
}

struct NewTabMenu: View {
    @EnvironmentObject private var model: AppModel

    var compact = false
    var onNewBrowser: (() -> Void)?

    var body: some View {
        Menu {
            Button {
                Task { await model.newChat() }
            } label: {
                Label("Nueva sesión", systemImage: "bubble.left.and.text.bubble.right")
            }

            Button {
                Task { await model.newTerminal() }
            } label: {
                Label("Nueva terminal", systemImage: "terminal")
            }

            Button {
                if let onNewBrowser {
                    onNewBrowser()
                } else {
                    model.newBrowser(rawURL: "")
                }
            } label: {
                Label("Nuevo navegador", systemImage: "globe")
            }

            Divider()

            Button {
                Task { await model.reopenLiveTerminals() }
            } label: {
                Label("Reabrir terminales vivas", systemImage: "arrow.clockwise")
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(OCTheme.textSecondary)
                .frame(width: compact ? 28 : 30, height: compact ? 28 : 30)
                .background(
                    RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                        .fill(OCTheme.surfaceButton)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                        .stroke(OCTheme.border, lineWidth: 1)
                )
                // The box stays at 30 pt and the tap target grows to 44.
                .frame(width: OCTheme.tapTarget, height: OCTheme.tapTarget)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(model.t("Nueva pestaña", "New tab"))
    }
}
