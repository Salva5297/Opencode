import SwiftUI

struct TabStripView: View {
    @EnvironmentObject private var model: AppModel

    var compact = false
    var onNewBrowser: (() -> Void)?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.tabs) { item in
                    TabChip(item: item, isActive: item.id == model.activeTabID, compact: compact)
                }

                NewTabMenu(compact: compact, onNewBrowser: onNewBrowser)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, compact ? 8 : 6)
        }
        .background(.bar)
    }
}

private struct TabChip: View {
    @EnvironmentObject private var model: AppModel

    let item: TabItem
    let isActive: Bool
    let compact: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: item.tab.iconName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isActive ? Color.accentColor : .secondary)

            Text(model.title(for: item))
                .font(.system(size: 13, weight: isActive ? .semibold : .regular))
                .lineLimit(1)
                .frame(maxWidth: compact ? 120 : 180, alignment: .leading)

            Circle()
                .fill(model.indicator(for: item).color)
                .frame(width: 6, height: 6)
                .opacity(model.indicator(for: item) == .none ? 0 : 1)

            if model.unread(for: item) > 0 {
                Text("\(min(model.unread(for: item), 99))")
                    .font(.system(size: 10, weight: .bold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.accentColor))
                    .foregroundStyle(.white)
            }

            Button {
                model.closeTab(item.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("Cerrar") {
                    model.closeTab(item.id)
                }
                if case .terminal = item.tab {
                    Button("Cerrar y terminar", role: .destructive) {
                        model.closeTab(item.id, terminate: true)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isActive ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(isActive ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            model.selectTab(item.id)
        }
        .contextMenu {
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
                .font(.system(size: 14, weight: .semibold))
                .frame(width: compact ? 28 : 30, height: compact ? 28 : 30)
                .background(Circle().fill(Color.secondary.opacity(0.15)))
        }
    }
}
