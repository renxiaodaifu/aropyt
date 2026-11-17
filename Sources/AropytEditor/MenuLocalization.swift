import AppKit

enum MenuLocalization {
    static func localize(_ menu: NSMenu) {
        for item in menu.items {
            if let action = item.action, action == Selector(("undo:")) || action == Selector(("redo:")) {
                let undo = action == Selector(("undo:"))
                let prefix = undo ? L10n.tr("menu.edit.undo", "Undo") : L10n.tr("menu.edit.redo", "Redo")
                let oldPrefixes = undo ? ["Undo", "撤销"] : ["Redo", "重做"]
                var suffix = item.title
                if let old = oldPrefixes.first(where: { suffix.hasPrefix($0) }) {
                    suffix = String(suffix.dropFirst(old.count)).trimmingCharacters(in: .whitespaces)
                } else { suffix = "" }
                let names = ["Typing": "typing", "Paste": "paste", "Cut": "cut", "Delete": "delete",
                             "输入": "typing", "粘贴": "paste", "剪切": "cut", "删除": "delete"]
                if let key = names[suffix] { suffix = L10n.tr("undo.action." + key, suffix) }
                item.title = suffix.isEmpty ? prefix : prefix + " " + suffix
            }
            // These are system-inserted items. Keep their targets and validation intact.
            let titles: [String: (String, String)] = [
                "AutoFill": ("menu.system.autofill", "AutoFill"), "自动填充": ("menu.system.autofill", "AutoFill"),
                "Start Dictation…": ("menu.system.dictation", "Start Dictation…"),
                "Start Dictation...": ("menu.system.dictation", "Start Dictation…"),
                "开始听写…": ("menu.system.dictation", "Start Dictation…"),
                "Emoji & Symbols": ("menu.system.emoji", "Emoji & Symbols"),
                "表情与符号": ("menu.system.emoji", "Emoji & Symbols")
            ]
            if let (key, fallback) = titles[item.title] { item.title = L10n.tr(key, fallback) }
            if let submenu = item.submenu { localize(submenu) }
        }
    }
}
