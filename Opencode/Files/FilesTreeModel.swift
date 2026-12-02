import Foundation

/// A visible row of the file tree: the server entry and its depth, which is
/// what gives the indentation.
struct FileTreeRow: Identifiable, Hashable {
    let entry: FileEntry
    let depth: Int

    var id: String { entry.normalizedPath }
    var path: String { entry.normalizedPath }
    var name: String { entry.name }
    var isDirectory: Bool { entry.isDirectory }
}

/// File tree of the server with lazy loading.
///
/// It only requests the children of folders the user opens, caches them and
/// reuses them when folding and unfolding, and discards answers that arrive
/// after the tree is reset (another server or another root). That way the
/// section appears instantly with what is already loaded and does not wait for a
/// huge listing.
@MainActor
final class FilesTreeModel: ObservableObject {
    /// Configured root, absolute (`/` or `/home/you/project`). It is also the
    /// location sent to the server, so the tree does not go above it.
    @Published private(set) var root = "/"

    /// Children already requested, per folder. The key `""` is the root; the
    /// rest are paths relative to it (`""`, `config`, `config/agents`…).
    @Published private(set) var children: [String: [FileEntry]] = [:]

    @Published private(set) var loading: Set<String> = []
    @Published private(set) var errors: [String: String] = [:]
    @Published private(set) var expanded: Set<String> = []

    private var configuredRoot: String?
    /// Bumped when the tree is reset, to discard old answers.
    private var generation = 0

    // MARK: - Visible rows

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

    // MARK: - Loading

    /// Sets the root and loads its first level. If it does not change, the
    /// request is not repeated unless something is missing.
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

    /// Forgets everything (another server): the next `configure` starts over.
    func invalidate() {
        generation += 1
        configuredRoot = nil
        children = [:]
        loading = []
        errors = [:]
        expanded = []
    }

    /// Opens or closes a folder; opening it requests its children if it does
    /// not have them.
    func toggle(_ path: String, client: OpenCodeClient?) async {
        let key = Self.key(path)
        guard !key.isEmpty else { return }

        // If the last load failed, tapping again retries instead of closing.
        if expanded.contains(key), errors[key] == nil {
            expanded.remove(key)
            return
        }

        expanded.insert(key)
        if children[key] == nil {
            await load(folder: key, client: client, force: true)
        }
    }

    /// Expands a folder and its parents to bring it into view, closing nothing
    /// on the way.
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

    /// Reloads the root and every open folder, without closing them.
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

    // MARK: - Utilities

    /// Folders first and then by name, as in the rest of the tree.
    private static func sorted(_ entries: [FileEntry]) -> [FileEntry] {
        entries.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// The server returns paths relative to the location, with the requested
    /// folder in front (`config/agents/`). If any version returned only the
    /// name, it is rebuilt here so the tree's paths are unique.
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

    /// A folder's key: relative to the root and without slashes at either end.
    nonisolated static func key(_ path: String) -> String {
        path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// Absolute path without a trailing slash; empty counts as `/`.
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
