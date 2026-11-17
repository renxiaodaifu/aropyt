import Foundation

enum WorkspaceFileIndex {
    static func files(in root: URL, cancelled: () -> Bool = { false }) -> [URL] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var result: [URL] = []
        for case let url as URL in enumerator {
            if cancelled() { return [] }
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isSymbolicLink == true { enumerator.skipDescendants(); continue }
            if values.isRegularFile == true, WorkspaceFileSystem.isMarkdownFile(url) {
                result.append(root.appendingPathComponent(relativePath(url, root: root)))
            }
        }
        return result.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }
    static func relativePath(_ url: URL, root: URL) -> String {
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        if url.path.hasPrefix(prefix) { return String(url.path.dropFirst(prefix.count)) }
        let rootPath = root.resolvingSymlinksInPath().path
        return String(url.resolvingSymlinksInPath().path.dropFirst(rootPath.hasSuffix("/") ? rootPath.count : rootPath.count + 1))
    }
    static func matches(_ urls: [URL], query: String, root: URL) -> [URL] {
        let query = query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        guard !query.isEmpty else { return Array(urls.prefix(200)) }
        let scored = urls.compactMap { url -> (URL, Int)? in
            let name = url.lastPathComponent.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            let path = relativePath(url, root: root).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            if name.hasPrefix(query) { return (url, 0) }
            if name.contains(query) { return (url, 1) }
            if path.contains(query) { return (url, 2) }
            var next = query.startIndex
            for character in path where next != query.endIndex {
                if character == query[next] { next = query.index(after: next) }
            }
            return next == query.endIndex ? (url, 3) : nil
        }
        return scored.sorted { a, b in
            a.1 != b.1 ? a.1 < b.1 : a.0.path.localizedStandardCompare(b.0.path) == .orderedAscending
        }.prefix(200).map(\.0)
    }
}
