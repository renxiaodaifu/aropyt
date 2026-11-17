import AppKit

@MainActor
final class QuickOpenController: NSWindowController, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let search = NSSearchField()
    private let table = NSTableView()
    private let status = NSTextField(labelWithString: "")
    private let root: URL
    private var files: [URL] = [], matches: [URL] = []
    private var scan: Task<Void, Never>?
    private var selectedURL: URL?
    private var indexing = true

    init(root: URL) {
        self.root = root
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 600, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = L10n.tr("quick.title", "Quick Open")
        panel.isReleasedWhenClosed = false
        super.init(window: panel)
        let stack = NSStackView(); stack.orientation = .vertical; stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        panel.contentView = stack
        search.placeholderString = L10n.tr("quick.placeholder", "Search Markdown filenames or paths…")
        search.delegate = self
        search.sendsSearchStringImmediately = true
        stack.addArrangedSubview(search)
        let column = NSTableColumn(identifier: .init("file")); table.addTableColumn(column)
        table.headerView = nil; table.rowHeight = 28
        table.dataSource = self; table.delegate = self
        table.target = self; table.doubleAction = #selector(choose(_:))
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.documentView = table
        stack.addArrangedSubview(scroll); stack.addArrangedSubview(status)
        status.font = .systemFont(ofSize: 12); status.textColor = .secondaryLabelColor
        for view in [search, scroll] { view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true }
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true
        status.stringValue = L10n.tr("quick.indexing", "Indexing files…")
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { scan?.cancel() }

    func present(on parent: NSWindow, completion: @escaping (URL?) -> Void) {
        guard let window else { return }
        parent.beginSheet(window) { [weak self] _ in
            self?.scan?.cancel()
            self?.window?.orderOut(nil)
            completion(self?.selectedURL)
        }
        window.makeFirstResponder(search)
        let root = self.root
        scan = Task { [weak self] in
            let worker = Task.detached { WorkspaceFileIndex.files(in: root, cancelled: { Task.isCancelled }) }
            let urls = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard !Task.isCancelled, let self else { return }
            self.files = urls; self.indexing = false; self.filter()
        }
    }
    func numberOfRows(in tableView: NSTableView) -> Int { matches.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let label = NSTextField(labelWithString: WorkspaceFileIndex.relativePath(matches[row], root: root))
        label.lineBreakMode = .byTruncatingMiddle; label.toolTip = matches[row].path
        return label
    }
    func controlTextDidChange(_ obj: Notification) { filter() }
    private func filter() {
        matches = WorkspaceFileIndex.matches(files, query: search.stringValue, root: root)
        table.reloadData()
        if !matches.isEmpty { table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
        status.stringValue = indexing ? L10n.tr("quick.indexing", "Indexing files…")
            : L10n.tr("quick.count", "%d results (up to 200) · Return to open · Esc to cancel", matches.count)
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) { choose(nil); return true }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) { cancelOperation(nil); return true }
        if commandSelector == #selector(NSResponder.moveDown(_:)) || commandSelector == #selector(NSResponder.moveUp(_:)) {
            guard !matches.isEmpty else { return true }
            let delta = commandSelector == #selector(NSResponder.moveDown(_:)) ? 1 : -1
            let row = max(0, min(matches.count - 1, table.selectedRow + delta))
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false); table.scrollRowToVisible(row)
            return true
        }
        return false
    }
    @objc private func choose(_ sender: Any?) {
        guard matches.indices.contains(table.selectedRow) else { return }
        selectedURL = matches[table.selectedRow]
        if let window { window.sheetParent?.endSheet(window) }
    }
    override func cancelOperation(_ sender: Any?) {
        selectedURL = nil
        if let window { window.sheetParent?.endSheet(window) }
    }
}
