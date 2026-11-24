import SwiftUI

/// Árbol de ficheros del servidor. Muestra lo que el proceso de OpenCode puede
/// leer, desde la raíz del sistema o desde la carpeta fijada en Ajustes, y abre
/// cada fichero en una pestaña de código de la sección Sesión.
///
/// El árbol se carga por niveles: solo se piden los hijos de las carpetas que
/// se abren, y se guardan para no repetir la petición al plegar y desplegar.
struct FilesPane: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var tree = FilesTreeModel()

    private var root: String { model.filesRootDirectory }

    var body: some View {
        NavigationStack {
            ZStack {
                OCTheme.canvas.ignoresSafeArea()

                content
            }
            .navigationTitle(model.t("Archivos", "Files"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            Task { await tree.configure(root: root, client: model.client) }
                        } label: {
                            Label(model.t("Raíz configurada", "Configured root"), systemImage: "folder.badge.gearshape")
                        }

                        if let key = sessionFolderKey {
                            Button {
                                Task {
                                    await tree.expand(key, client: model.client)
                                }
                            } label: {
                                Label(model.t("Carpeta de la sesión", "Session folder"), systemImage: "arrow.turn.down.right")
                            }
                        }

                        if FilesTreeModel.absolute(root) != "/" {
                            Button {
                                Task { await tree.configure(root: "/", client: model.client) }
                            } label: {
                                Label(model.t("Raíz del servidor", "Server root"), systemImage: "externaldrive")
                            }
                        }
                    } label: {
                        Label(model.t("Ir a", "Go to"), systemImage: "folder")
                    }

                    Button {
                        Task { await tree.refresh(client: model.client) }
                    } label: {
                        Label(model.t("Recargar", "Reload"), systemImage: "arrow.clockwise")
                    }
                }
            }
            .toolbarBackground(OCTheme.canvas, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .task {
                // La raíz se lee de los ajustes del servidor al abrir la
                // sección; después el árbol conserva lo que haya cargado.
                await tree.configure(root: root, client: model.client)
            }
            .onChange(of: model.activeServerID) { _, _ in
                tree.invalidate()
                Task { await tree.configure(root: root, client: model.client) }
            }
            .onChange(of: model.filesRootDirectory) { _, newRoot in
                Task { await tree.configure(root: newRoot, client: model.client) }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if tree.isLoadingRoot, tree.rootEntries.isEmpty {
            ProgressView()
                .tint(OCTheme.textSecondary)
        } else if let error = tree.rootError, tree.rootEntries.isEmpty {
            errorState(error)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    pathHeader
                    OCDivider()

                    ForEach(tree.rows) { row in
                        rowView(row)
                    }

                    if tree.rows.isEmpty, !tree.isLoadingRoot {
                        Text(model.t(
                            "Esta carpeta está vacía o el servidor no deja verla.",
                            "This folder is empty or the server does not allow it."
                        ))
                        .font(OCTheme.mono(11))
                        .foregroundStyle(OCTheme.textMuted)
                        .padding(14)
                    }
                }
                .padding(.vertical, 6)
            }
            .refreshable {
                await tree.refresh(client: model.client)
            }
        }
    }

    private var pathHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(tree.root)
                .font(OCTheme.mono(10))
                .foregroundStyle(OCTheme.textMuted)
                .lineLimit(2)
                .textSelection(.enabled)

            HStack(spacing: 6) {
                OCStatusDot(
                    color: tree.rootEntries.isEmpty ? OCTheme.textFaint : OCTheme.green,
                    size: 4
                )

                Text(model.t(
                    "\(tree.rootEntries.count) entradas · carga por carpetas",
                    "\(tree.rootEntries.count) entries · loads per folder"
                ))
                .font(OCTheme.mono(9))
                .foregroundStyle(OCTheme.textFaint)
                .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func rowView(_ row: FileTreeRow) -> some View {
        let key = row.path
        let expanded = tree.isExpanded(key)
        let loading = tree.isLoading(key)
        let error = tree.error(key)

        return Button {
            if row.isDirectory {
                Haptics.selection()
                Task { await tree.toggle(key, client: model.client) }
            } else {
                model.openFile(path: key, directory: tree.root)
            }
        } label: {
            HStack(spacing: 7) {
                Color.clear
                    .frame(width: CGFloat(row.depth) * 13, height: 1)

                if row.isDirectory {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(OCTheme.textFaint)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .frame(width: 9)
                } else {
                    Color.clear
                        .frame(width: 9, height: 1)
                }

                Image(systemName: icon(for: row))
                    .font(.system(size: 11))
                    .foregroundStyle(row.isDirectory ? OCTheme.textSecondary : OCTheme.textMuted)
                    .frame(width: 14)

                Text(row.name)
                    .font(OCTheme.mono(12))
                    .foregroundStyle(row.isDirectory ? OCTheme.textBright : OCTheme.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 0)

                if loading {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(OCTheme.textMuted)
                } else if error != nil {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 9))
                        .foregroundStyle(OCTheme.amber)
                } else if !row.isDirectory {
                    Image(systemName: "arrow.up.forward.app")
                        .font(.system(size: 9))
                        .foregroundStyle(OCTheme.textFaint)
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if row.isDirectory {
                Button {
                    Task { await tree.toggle(key, client: model.client) }
                } label: {
                    Label(
                        expanded ? model.t("Cerrar carpeta", "Collapse folder") : model.t("Abrir carpeta", "Expand folder"),
                        systemImage: expanded ? "chevron.down" : "chevron.right"
                    )
                }

                Button {
                    Task { await model.newTerminal(cwd: absolutePath(for: key)) }
                } label: {
                    Label(model.t("Terminal en esta carpeta", "Terminal in this folder"), systemImage: "terminal")
                }
            } else {
                Button {
                    model.openFile(path: key, directory: tree.root)
                } label: {
                    Label(model.t("Abrir", "Open"), systemImage: "doc.text")
                }
            }
        }
    }

    private func icon(for row: FileTreeRow) -> String {
        guard !row.isDirectory else { return "folder" }
        switch (row.name as NSString).pathExtension.lowercased() {
        case "md", "markdown", "mdx":
            return "doc.richtext"
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "svg":
            return "photo"
        case "json", "yml", "yaml", "toml", "plist":
            return "curlybraces"
        default:
            return "doc.text"
        }
    }

    private func absolutePath(for path: String) -> String {
        let clean = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !clean.isEmpty else { return tree.root }
        return (tree.root == "/" ? "" : tree.root) + "/" + clean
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

            HStack(spacing: 8) {
                Button(model.t("Raíz configurada", "Configured root")) {
                    Task { await tree.configure(root: root, client: model.client) }
                }
                .buttonStyle(OCSecondaryButtonStyle())

                Button(model.t("Reintentar", "Retry")) {
                    Task { await tree.refresh(client: model.client) }
                }
                .buttonStyle(OCGhostButtonStyle())
            }
        }
        .padding(24)
    }

    /// La carpeta de la sesión activa, relativa a la raíz, si cuelga de ella.
    private var sessionFolderKey: String? {
        let raw = model.filesDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }

        let absolute = FilesTreeModel.absolute(raw)
        let limit = FilesTreeModel.absolute(root)

        guard absolute != limit else { return nil }

        if limit == "/" {
            return FilesTreeModel.key(absolute)
        }

        guard absolute.hasPrefix(limit + "/") else { return nil }
        return FilesTreeModel.key(String(absolute.dropFirst(limit.count)))
    }
}
