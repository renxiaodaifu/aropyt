import AppKit

final class RecentItems {
    enum Kind: String { case files, directories }
    static let shared = RecentItems()
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    func urls(_ kind: Kind) -> [URL] {
        (defaults.stringArray(forKey: "Aropyt.recent." + kind.rawValue) ?? []).map { URL(fileURLWithPath: $0) }
    }
    func record(_ url: URL, kind: Kind) {
        let url = url.standardizedFileURL
        let updated = [url] + urls(kind).filter { $0 != url }
        defaults.set(updated.prefix(20).map(\.path), forKey: "Aropyt.recent." + kind.rawValue)
    }
    func clear(_ kind: Kind) { defaults.removeObject(forKey: "Aropyt.recent." + kind.rawValue) }
}

final class RecentItemsMenu: NSObject, NSMenuDelegate {
    private let kind: RecentItems.Kind
    init(_ kind: RecentItems.Kind) { self.kind = kind }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        for url in RecentItems.shared.urls(kind) {
            let title = url.lastPathComponent + " — " + url.deletingLastPathComponent().abbreviatingWithTildeInPath
            let item = NSMenuItem(title: title, action: #selector(openItem(_:)), keyEquivalent: "")
            item.representedObject = url; item.target = self; item.toolTip = url.path
            var directory: ObjCBool = false
            item.isEnabled = FileManager.default.fileExists(atPath: url.path, isDirectory: &directory)
                && directory.boolValue == (kind == .directories)
            menu.addItem(item)
        }
        if menu.items.isEmpty {
            let empty = NSMenuItem(title: L10n.tr("recent.empty", "No Recent Items"), action: nil, keyEquivalent: "")
            empty.isEnabled = false; menu.addItem(empty)
        }
        menu.addItem(.separator())
        let clear = NSMenuItem(title: L10n.tr("recent.clear", "Clear History"), action: #selector(clearHistory(_:)), keyEquivalent: "")
        clear.target = self; menu.addItem(clear)
    }
    @objc private func clearHistory(_ sender: Any?) { RecentItems.shared.clear(kind) }
    @objc private func openItem(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        if kind == .directories { (NSDocumentController.shared as? AppDocumentController)?.openDirectory(at: url) }
        else {
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                if let error { NSApp.presentError(error) }
            }
        }
    }
}

private extension URL {
    var abbreviatingWithTildeInPath: String { (path as NSString).abbreviatingWithTildeInPath }
}
