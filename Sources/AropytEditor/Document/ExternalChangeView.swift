import AppKit

enum ExternalChangeView {
    static func comparison(current: String, disk: String) -> NSView {
        let stack = NSStackView()
        stack.orientation = .horizontal; stack.distribution = .fillEqually; stack.spacing = 12
        stack.frame = NSRect(x: 0, y: 0, width: 700, height: 360)
        let currentLines = current.components(separatedBy: "\n"), diskLines = disk.components(separatedBy: "\n")
        var prefix = 0, suffix = 0
        while prefix < min(currentLines.count, diskLines.count), currentLines[prefix] == diskLines[prefix] { prefix += 1 }
        while suffix < min(currentLines.count, diskLines.count) - prefix,
              currentLines[currentLines.count - suffix - 1] == diskLines[diskLines.count - suffix - 1] { suffix += 1 }
        for (title, text, lines, color) in [
            (L10n.tr("external.current", "Current Edits"), current, currentLines, NSColor.systemOrange),
            (L10n.tr("external.disk", "Disk Version"), disk, diskLines, NSColor.systemGreen)
        ] {
            let pane = NSStackView(); pane.orientation = .vertical; pane.alignment = .leading
            pane.addArrangedSubview(NSTextField(labelWithString: title))
            let scroll = NSScrollView(); scroll.hasVerticalScroller = true
            let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 340, height: 330))
            editor.isEditable = false; editor.isRichText = false
            editor.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            editor.string = text
            editor.isVerticallyResizable = true
            editor.autoresizingMask = [.width]
            editor.textContainer?.widthTracksTextView = true
            editor.textContainer?.containerSize = NSSize(width: 340, height: CGFloat.greatestFiniteMagnitude)
            let start = lines.prefix(prefix).reduce(0) { $0 + ($1 as NSString).length + 1 }
            let end = lines.prefix(lines.count - suffix).reduce(0) { $0 + ($1 as NSString).length + 1 }
            let length = (text as NSString).length
            let range = NSRange(location: min(start, length), length: max(0, min(end, length) - min(start, length)))
            editor.textStorage?.addAttribute(.backgroundColor, value: color.withAlphaComponent(0.18), range: range)
            scroll.documentView = editor
            pane.addArrangedSubview(scroll)
            scroll.widthAnchor.constraint(equalTo: pane.widthAnchor).isActive = true
            stack.addArrangedSubview(pane)
            pane.heightAnchor.constraint(equalTo: stack.heightAnchor).isActive = true
        }
        return stack
    }
}
