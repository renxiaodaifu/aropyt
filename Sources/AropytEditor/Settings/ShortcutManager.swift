import AppKit

enum ShortcutAction: String, CaseIterable {
    case newDocument
    case openDocument
    case quickOpen
    case save
    case exportPDF
    case exportHTML
    case close
    case toggleMode
    case bold
    case italic
    case settings

    static let displayOrder: [ShortcutAction] = [
        .newDocument,
        .openDocument,
        .quickOpen,
        .save,
        .exportPDF,
        .exportHTML,
        .close,
        .toggleMode,
        .bold,
        .italic,
        .settings,
    ]

    var label: String {
        switch self {
        case .newDocument: return L10n.tr("shortcut.action.new_document", "New Document")
        case .openDocument: return L10n.tr("shortcut.action.open_document", "Open Document")
        case .quickOpen: return L10n.tr("quick.title", "Quick Open…")
        case .save: return L10n.tr("shortcut.action.save", "Save")
        case .exportPDF: return L10n.tr("export.pdf", "Export as PDF…")
        case .exportHTML: return L10n.tr("export.html", "Export as HTML…")
        case .close: return L10n.tr("shortcut.action.close", "Close Window")
        case .toggleMode: return L10n.tr("shortcut.action.toggle_mode", "Toggle Source/Preview")
        case .bold: return L10n.tr("shortcut.action.bold", "Bold")
        case .italic: return L10n.tr("shortcut.action.italic", "Italic")
        case .settings: return L10n.tr("shortcut.action.settings", "Settings")
        }
    }

    var defaultShortcut: KeyboardShortcut {
        switch self {
        case .newDocument:
            return KeyboardShortcut(keyEquivalent: "n", modifiers: .command)
        case .openDocument:
            return KeyboardShortcut(keyEquivalent: "o", modifiers: .command)
        case .quickOpen:
            return KeyboardShortcut(keyEquivalent: "p", modifiers: .command)
        case .save:
            return KeyboardShortcut(keyEquivalent: "s", modifiers: .command)
        case .exportPDF:
            return KeyboardShortcut(keyEquivalent: "e", modifiers: .command)
        case .exportHTML:
            return KeyboardShortcut(keyEquivalent: "", modifiers: [])
        case .close:
            return KeyboardShortcut(keyEquivalent: "w", modifiers: .command)
        case .toggleMode:
            return KeyboardShortcut(keyEquivalent: "p", modifiers: [.command, .shift])
        case .bold:
            return KeyboardShortcut(keyEquivalent: "b", modifiers: .command)
        case .italic:
            return KeyboardShortcut(keyEquivalent: "i", modifiers: .command)
        case .settings:
            return KeyboardShortcut(keyEquivalent: ",", modifiers: .command)
        }
    }
}

struct KeyboardShortcut: Codable, Hashable {
    let keyEquivalent: String
    let modifierFlagsRawValue: UInt

    init(keyEquivalent: String, modifiers: NSEvent.ModifierFlags) {
        self.keyEquivalent = keyEquivalent.lowercased()
        self.modifierFlagsRawValue = modifiers.normalizedShortcutFlags.rawValue
    }

    var modifiers: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: modifierFlagsRawValue)
    }

    var formattedLabel: String {
        ShortcutFormatter.format(key: keyEquivalent, modifiers: modifiers)
    }
}

enum ShortcutFormatter {
    static func format(key: String, modifiers: NSEvent.ModifierFlags) -> String {
        guard !key.isEmpty else { return L10n.tr("shortcut.unassigned", "Not Set") }
        var parts: [String] = []
        if modifiers.contains(.control) { parts.append(L10n.tr("shortcut.key.ctrl", "Ctrl")) }
        if modifiers.contains(.option) { parts.append(L10n.tr("shortcut.key.option", "Option")) }
        if modifiers.contains(.shift) { parts.append(L10n.tr("shortcut.key.shift", "Shift")) }
        if modifiers.contains(.command) { parts.append(L10n.tr("shortcut.key.cmd", "Cmd")) }
        parts.append(key == " " ? L10n.tr("shortcut.key.space", "Space") : key.uppercased())
        return parts.joined(separator: " + ")
    }
}

final class ShortcutManager {

    static let shared = ShortcutManager()

    static let didChangeNotification = Notification.Name("AropytEditor.ShortcutManager.didChange")

    private static let storageKey = "AropytEditor.shortcuts"

    private let userDefaults: UserDefaults
    private var shortcutsByAction: [ShortcutAction: KeyboardShortcut]

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        self.shortcutsByAction = Self.loadShortcuts(from: userDefaults)
    }

    func shortcut(for action: ShortcutAction) -> KeyboardShortcut {
        shortcutsByAction[action] ?? action.defaultShortcut
    }

    func updateShortcut(for action: ShortcutAction, to shortcut: KeyboardShortcut) {
        shortcutsByAction[action] = shortcut
        persist()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    func conflictDescription(for shortcut: KeyboardShortcut,
                             excluding action: ShortcutAction? = nil) -> String? {
        guard !shortcut.keyEquivalent.isEmpty else { return nil }
        for candidate in ShortcutAction.displayOrder where candidate != action {
            if self.shortcut(for: candidate) == shortcut {
                return candidate.label
            }
        }
        return Self.reservedShortcutLabels[shortcut]
    }

    private func persist() {
        let stored = Dictionary(uniqueKeysWithValues: shortcutsByAction.map { pair in
            (pair.key.rawValue, pair.value)
        })
        if let data = try? JSONEncoder().encode(stored) {
            userDefaults.set(data, forKey: Self.storageKey)
        }
    }

    private static func loadShortcuts(from userDefaults: UserDefaults) -> [ShortcutAction: KeyboardShortcut] {
        var shortcuts = Dictionary(uniqueKeysWithValues: ShortcutAction.displayOrder.map { action in
            (action, action.defaultShortcut)
        })

        guard
            let data = userDefaults.data(forKey: storageKey),
            let stored = try? JSONDecoder().decode([String: KeyboardShortcut].self, from: data)
        else {
            return shortcuts
        }

        for action in ShortcutAction.displayOrder {
            if let shortcut = stored[action.rawValue] {
                let normalized = KeyboardShortcut(keyEquivalent: shortcut.keyEquivalent,
                                                  modifiers: shortcut.modifiers)
                // A shortcut may have been customized before a new fixed menu
                // command was introduced. Keep fixed system commands available
                // by falling back to this action's default in that case.
                if reservedShortcutLabels[normalized] == nil {
                    shortcuts[action] = normalized
                }
            }
        }
        // Preserve existing custom bindings when introducing the PDF default.
        if stored[ShortcutAction.quickOpen.rawValue] == nil,
           shortcuts.contains(where: { $0.key != .quickOpen && $0.value == ShortcutAction.quickOpen.defaultShortcut }) {
            shortcuts[.quickOpen] = KeyboardShortcut(keyEquivalent: "", modifiers: [])
        }
        if stored[ShortcutAction.exportPDF.rawValue] == nil,
           shortcuts.contains(where: { $0.key != .exportPDF && $0.value == ShortcutAction.exportPDF.defaultShortcut }) {
            shortcuts[.exportPDF] = KeyboardShortcut(keyEquivalent: "", modifiers: [])
        }
        return shortcuts
    }

    private static var reservedShortcutLabels: [KeyboardShortcut: String] {
        [
            KeyboardShortcut(keyEquivalent: "h", modifiers: .command): L10n.tr("menu.hide_app", "Hide AropytEditor"),
            KeyboardShortcut(keyEquivalent: "h", modifiers: [.command, .option]): L10n.tr("menu.hide_others", "Hide Others"),
            KeyboardShortcut(keyEquivalent: "q", modifiers: .command): L10n.tr("menu.quit_app", "Quit AropytEditor"),
            KeyboardShortcut(keyEquivalent: "l", modifiers: .command): L10n.tr("menu.file.reload", "Reload"),
            KeyboardShortcut(keyEquivalent: "s", modifiers: [.command, .shift]): L10n.tr("menu.file.save_as", "Save As..."),
            KeyboardShortcut(keyEquivalent: "z", modifiers: .command): L10n.tr("menu.edit.undo", "Undo"),
            KeyboardShortcut(keyEquivalent: "z", modifiers: [.command, .shift]): L10n.tr("menu.edit.redo", "Redo"),
            KeyboardShortcut(keyEquivalent: "x", modifiers: .command): L10n.tr("menu.edit.cut", "Cut"),
            KeyboardShortcut(keyEquivalent: "c", modifiers: .command): L10n.tr("menu.edit.copy", "Copy"),
            KeyboardShortcut(keyEquivalent: "v", modifiers: .command): L10n.tr("menu.edit.paste", "Paste"),
            KeyboardShortcut(keyEquivalent: "a", modifiers: .command): L10n.tr("menu.edit.select_all", "Select All"),
            KeyboardShortcut(keyEquivalent: "f", modifiers: .command): L10n.tr("menu.find.find", "Find..."),
            KeyboardShortcut(keyEquivalent: "r", modifiers: .command): L10n.tr("menu.find.replace", "Replace..."),
            KeyboardShortcut(keyEquivalent: "g", modifiers: .command): L10n.tr("menu.find.next", "Find Next"),
            KeyboardShortcut(keyEquivalent: "g", modifiers: [.command, .shift]): L10n.tr("menu.find.previous", "Find Previous"),
            KeyboardShortcut(keyEquivalent: "m", modifiers: .command): L10n.tr("menu.window.minimize", "Minimize"),
        ]
    }
}

private extension NSEvent.ModifierFlags {
    var normalizedShortcutFlags: NSEvent.ModifierFlags {
        intersection([.command, .shift, .option, .control])
    }
}
