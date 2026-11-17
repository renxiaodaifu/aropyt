import AppKit

enum EditorInputPanel {
    static func show(window: NSWindow?, title: String, fields: [(String, String)], completion: @escaping ([String]?) -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: L10n.tr("editor.confirm", "OK"))
        alert.addButton(withTitle: L10n.tr("export.cancel", "Cancel"))
        let stack = NSStackView()
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 6
        stack.frame = NSRect(x: 0, y: 0, width: 320, height: fields.count * 56)
        var inputs: [NSTextField] = []
        for (label, value) in fields {
            stack.addArrangedSubview(NSTextField(labelWithString: label))
            let input = NSTextField(string: value)
            input.widthAnchor.constraint(equalToConstant: 320).isActive = true
            stack.addArrangedSubview(input); inputs.append(input)
        }
        alert.accessoryView = stack
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            completion(response == .alertFirstButtonReturn ? inputs.map(\.stringValue) : nil)
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: finish) }
        else { finish(alert.runModal()) }
    }
}
