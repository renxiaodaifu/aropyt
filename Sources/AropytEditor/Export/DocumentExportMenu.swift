import AppKit
import WebKit

enum DocumentExportMenu {
    static func items() -> [(ShortcutAction, NSMenuItem)] {
        [(.exportPDF, #selector(MainViewController.exportPDF(_:))),
         (.exportHTML, #selector(MainViewController.exportHTML(_:)))].map { action, selector in
            let shortcut = ShortcutManager.shared.shortcut(for: action)
            let item = NSMenuItem(title: action.label, action: selector, keyEquivalent: shortcut.keyEquivalent)
            // AppKit aligns image columns within each separator-delimited group.
            item.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
            item.keyEquivalentModifierMask = shortcut.modifiers
            return (action, item)
        }
    }

    static func append(to menu: NSMenu) {
        if let existing = menu.items.first(where: { $0.identifier?.rawValue == "document-export" }) {
            existing.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
            existing.title = L10n.tr("export.menu", "Export")
            existing.submenu?.removeAllItems()
            items().forEach { existing.submenu?.addItem($0.1) }
            return
        }
        let item = NSMenuItem(title: L10n.tr("export.menu", "Export"), action: nil, keyEquivalent: "")
        item.identifier = NSUserInterfaceItemIdentifier("document-export")
        item.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
        let submenu = NSMenu(title: item.title)
        items().forEach { submenu.addItem($0.1) }
        item.submenu = submenu
        menu.addItem(.separator())
        menu.addItem(item)
    }
}

final class ExportMenuWebView: WKWebView {
    var customizeMenu: ((NSMenu) -> Void)?
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        customizeMenu?(menu)
        DocumentExportMenu.append(to: menu)
        MenuLocalization.localize(menu)
    }
}
