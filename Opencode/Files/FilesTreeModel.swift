import Foundation

/// Una fila visible del árbol de ficheros: la entrada del servidor y su
/// profundidad, que es lo que da la sangría.
struct FileTreeRow: Identifiable, Hashable {
    let entry: FileEntry
    let depth: Int

    var id: String { entry.normalizedPath }
    var path: String { entry.normalizedPath }
    var name: String { entry.name }
    var isDirectory: Bool { entry.isDirectory }
}

/// Árbol de ficheros del servidor con carga perezosa.
///
/// Solo pide los hijos de las carpetas que el usuario abre, los guarda y los
/// reutiliza al plegar y desplegar, y descarta las respuestas que llegan
/// después de reiniciar el árbol (otro servidor u otra raíz). Así la sección
/// aparece al momento con lo ya cargado y no se queda esperando una lista
/// enorme.
@MainActor
final class FilesTreeModel: ObservableObject {
    /// Raíz configurada, absoluta (`/` o `/home/tu/proyecto`). Es también la
    /// ubicación que se manda al servidor, así que el árbol no sale de ella.
    @Published private(set) var root = "/"

    /// Hijos ya pedidos, por carpeta. La clave `""` es la raíz; el resto son
    /// rutas relativas a ella (`""`, `config`, `config/agents`…).
    @Published private(set) var children: [String: [FileEntry]] = [:]

    @Published private(set) var loading: Set<String> = []
    @Published private(set) var errors: [String: String] = [:]
    @Published private(set) var expanded: Set<String> = []

    private var configuredRoot: String?
    /// Cambia al reiniciar el árbol para descartar respuestas viejas.
    private var generation = 0

    // MARK: - Filas visibles

    var rows: [FileTreeRow] {
        var output: [FileTreeRow] = []
        appendRows(folder: "", depth: 0, into: &output)
        return output
    }

    private func appendRows(folder: String, depth: Int, into output: inout [FileTreeRow]) {
        guard let entries = children[folder] else { return }

        for entry in entries {
            output.append(FileTreeRow(entry: entry, depth: depth))
            let path = entry.normalizedPath
            if entry.isDirectory, expanded.contains(path) {
                appendRows(folder: path, depth: depth + 1, into: &output)
            }
        }
    }

    var rootEntries: [FileEntry] { children[""] ?? [] }
    var isLoadingRoot: Bool { loading.contains("") }
    var rootError: String? { errors[""] }

    func isExpanded(_ path: String) -> Bool {
        expanded.contains(Self.key(path))
    }

    func isLoading(_ path: String) -> Bool {
        loading.contains(Self.key(path))
    }

    func error(_ path: String) -> String? {
        errors[Self.key(path)]
    }

    // MARK: - Carga

    /// Ajusta la raíz y carga su primer nivel. Si no cambia, no repite la
    /// petición salvo que falte.
    func configure(root newRoot: String, client: OpenCodeClient?) async {
        let value = Self.absolute(newRoot)

        if configuredRoot == value {
            if children[""] == nil, let client {
                await load(folder: "", client: client)
            }
            return
        }

        generation += 1
        configuredRoot = value
        root = value
        children = [:]
        loading = []
        errors = [:]
        expanded = []

        if let client {
            await load(folder: "", client: client)
        }
    }

    /// Olvida todo (otro servidor): la próxima `configure` vuelve a empezar.
    func invalidate() {
        generation += 1
        configuredRoot = nil
        children = [:]
        loading = []
        errors = [:]
        expanded = []
    }

    /// Abre o cierra una carpeta; al abrirla pide sus hijos si no los tiene.
    func toggle(_ path: String, client: OpenCodeClient?) async {
        let key = Self.key(path)
        guard !key.isEmpty else { return }

        // Si la última carga falló, volver a tocar reintenta en vez de cerrar.
        if expanded.contains(key), errors[key] == nil {
            expanded.remove(key)
            return
        }

        expanded.insert(key)
        if children[key] == nil {
            await load(folder: key, client: client, force: true)
        }
    }

    /// Despliega una carpeta y sus padres para dejarla a la vista, sin cerrar
    /// nada de camino.
    func expand(_ path: String, client: OpenCodeClient?) async {
        let key = Self.key(path)
        guard !key.isEmpty else { return }

        var accumulated = ""
        for component in key.split(separator: "/") {
            accumulated = accumulated.isEmpty
                ? String(component)
                : accumulated + "/" + component

            guard !expanded.contains(accumulated) else { continue }
            expanded.insert(accumulated)
            if children[accumulated] == nil {
                await load(folder: accumulated, client: client)
            }
        }
    }

    /// Recarga la raíz y todas las carpetas abiertas, sin cerrarlas.
    func refresh(client: OpenCodeClient?) async {
        guard let client else { return }

        let keep = expanded
        generation += 1
        children = [:]
        errors = [:]
        loading = []
        expanded = keep

        await load(folder: "", client: client, force: true)
        for path in keep.sorted() {
            await load(folder: path, client: client, force: true)
        }
    }

    private func load(folder: String, client: OpenCodeClient?, force: Bool = false) async {
        guard let client else { return }

        let key = Self.key(folder)
        if !force, children[key] != nil { return }
        if loading.contains(key) { return }

        let token = generation
        let location = root

        loading.insert(key)
        errors[key] = nil

        do {
            let entries = try await client.listFiles(path: key, directory: location)
            guard token == generation else { return }
            children[key] = Self.sorted(Self.scoped(entries, folder: key))
        } catch {
            guard token == generation else { return }
            children[key] = nil
            errors[key] = error.localizedDescription
        }

        if token == generation {
            loading.remove(key)
        }
    }

    // MARK: - Utilidades

    /// Carpetas primero y luego por nombre, como en el resto del árbol.
    private static func sorted(_ entries: [FileEntry]) -> [FileEntry] {
        entries.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// El servidor devuelve las rutas relativas a la ubicación, con la carpeta
    /// pedida delante (`config/agents/`). Si alguna versión devolviera solo el
    /// nombre, se recompone aquí para que las rutas del árbol sean únicas.
    private static func scoped(_ entries: [FileEntry], folder: String) -> [FileEntry] {
        guard !folder.isEmpty else { return entries }

        return entries.map { entry in
            let relative = entry.normalizedPath
            guard relative != folder, !relative.hasPrefix(folder + "/") else {
                return entry
            }

            return FileEntry(
                path: folder + "/" + relative + (entry.isDirectory ? "/" : ""),
                isDirectory: entry.isDirectory
            )
        }
    }

    /// Clave de una carpeta: relativa a la raíz y sin barras en los extremos.
    nonisolated static func key(_ path: String) -> String {
        path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// Ruta absoluta y sin barra final; vacía cuenta como `/`.
    nonisolated static func absolute(_ path: String) -> String {
        var value = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return "/" }
        if !value.hasPrefix("/") {
            value = "/" + value
        }
        while value.count > 1, value.hasSuffix("/") {
            value.removeLast()
        }
        return value
    }
}
