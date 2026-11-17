import AppKit
import MarkdownCore

final class DocumentOutlineViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate {
    final class Node: NSObject {
        let heading: MarkdownHeading
        let index: Int
        var children: [Node] = []
        weak var parent: Node?
        init(_ heading: MarkdownHeading, index: Int) { self.heading = heading; self.index = index }
    }
    var onNavigate: ((Int, Int) -> Void)?
    var onRefresh: (() -> Void)?
    private let tree = NSOutlineView()
    private var roots: [Node] = []
    private var nodes: [Node] = []
    private var headings: [MarkdownHeading] = []
    private var selecting = false
    private var timer: Timer?

    override func loadView() {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 230, height: 600))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.backgroundColor = .controlBackgroundColor
        let column = NSTableColumn(identifier: .init("heading"))
        tree.addTableColumn(column)
        tree.outlineTableColumn = column
        tree.headerView = nil
        tree.rowHeight = 26
        tree.indentationPerLevel = 12
        tree.style = .plain
        tree.dataSource = self; tree.delegate = self
        tree.setAccessibilityLabel(L10n.tr("outline.title", "Outline"))
        scroll.documentView = tree
        view = scroll
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self, self.view.window != nil, !self.view.isHiddenOrHasHiddenAncestor else { return }
            self.onRefresh?()
        }
    }
    deinit { timer?.invalidate() }
    override func viewDidAppear() { super.viewDidAppear(); onRefresh?() }

    func update(_ headings: [MarkdownHeading], activeIndex: Int?) {
        _ = view
        selecting = true
        defer { selecting = false }
        if self.headings != headings {
            let collapsed = Set(nodes.filter { !$0.children.isEmpty && !tree.isItemExpanded($0) }.map(\.index))
            self.headings = headings
            roots = []; nodes = []
            var stack: [Node] = []
            for (index, heading) in headings.enumerated() {
                let node = Node(heading, index: index)
                while let last = stack.last, last.heading.level >= heading.level { stack.removeLast() }
                if let parent = stack.last { node.parent = parent; parent.children.append(node) }
                else { roots.append(node) }
                nodes.append(node); stack.append(node)
            }
            tree.reloadData()
            tree.expandItem(nil, expandChildren: true)
            for node in nodes where collapsed.contains(node.index) { tree.collapseItem(node) }
        }
        if let activeIndex, nodes.indices.contains(activeIndex) {
            var node = nodes[activeIndex]
            while tree.row(forItem: node) < 0, let parent = node.parent { node = parent }
            let row = tree.row(forItem: node)
            if row >= 0 { tree.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
        } else { tree.deselectAll(nil) }
    }
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? Node)?.children.count ?? roots.count
    }
    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        ((item as? Node)?.children ?? roots)[index]
    }
    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { !(item as! Node).children.isEmpty }
    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        let heading = (item as! Node).heading
        let label = NSTextField(labelWithString: heading.title.isEmpty ? "H\(heading.level)" : heading.title)
        label.font = .systemFont(ofSize: 13, weight: heading.level == 1 ? .semibold : .regular)
        label.lineBreakMode = .byTruncatingTail
        label.toolTip = heading.title
        return label
    }
    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !selecting, let node = tree.item(atRow: tree.selectedRow) as? Node else { return }
        onNavigate?(node.index, node.heading.offset)
    }
}
