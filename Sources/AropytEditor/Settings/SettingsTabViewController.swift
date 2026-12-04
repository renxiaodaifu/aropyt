import AppKit

/// 左右布局的设置界面：左侧 sidebar 列表，右侧 tab 内容。
final class SettingsTabViewController: NSSplitViewController {

    enum Tab: Int, CaseIterable {
        case general = 0
        case shortcuts = 1
        case theme = 2
        case typography = 3
        case syntax = 4
        case image = 5
        case about = 6

        var title: String {
            switch self {
            case .general:    return L10n.tr("settings.tabs.general", "General")
            case .shortcuts:  return L10n.tr("settings.tabs.shortcuts", "Shortcuts")
            case .theme:      return L10n.tr("settings.tabs.theme", "Theme")
            case .typography: return L10n.tr("settings.tabs.typography", "Typography")
            case .syntax:     return L10n.tr("settings.tabs.syntax", "Syntax Preferences")
            case .image:      return L10n.tr("settings.tabs.image", "Images")
            case .about:      return L10n.tr("settings.tabs.about", "About")
            }
        }

        var symbol: String {
            switch self {
            case .general:    return "gearshape"
            case .shortcuts:  return "keyboard"
            case .theme:      return "paintbrush"
            case .typography: return "textformat.size"
            case .syntax:     return "curlybraces"
            case .image:      return "photo"
            case .about:      return "info.circle"
            }
        }
    }

    private var sidebarVC: SidebarListViewController!
    private var contentContainerVC: ContentContainerViewController!
    private(set) var currentTab: Tab = .general
    private var tabControllers: [Tab: NSViewController] = [:]

    override func viewDidLoad() {
        super.viewDidLoad()

        // Sidebar
        let sidebar = SidebarListViewController()
        sidebar.tabs = Tab.allCases.map { (title: $0.title, symbol: $0.symbol) }
        sidebar.onSelect = { [weak self] index in
            guard let tab = Tab(rawValue: index) else { return }
            self?.switchTo(tab)
        }
        self.sidebarVC = sidebar

        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 150
        sidebarItem.maximumThickness = 150
        sidebarItem.canCollapse = false
        addSplitViewItem(sidebarItem)

        // Content
        let container = ContentContainerViewController()
        self.contentContainerVC = container

        let contentItem = NSSplitViewItem(viewController: container)
        contentItem.minimumThickness = 400
        addSplitViewItem(contentItem)

        switchTo(currentTab)
        sidebar.selectRow(currentTab.rawValue)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(languageDidChange(_:)),
            name: L10n.didChangeNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func selectTab(_ tab: Tab) {
        currentTab = tab
        guard isViewLoaded else { return }
        switchTo(tab)
        sidebarVC.selectRow(tab.rawValue)
    }

    private func switchTo(_ tab: Tab) {
        currentTab = tab
        contentContainerVC.setContent(viewController(for: tab))
    }

    private func viewController(for tab: Tab) -> NSViewController {
        if let vc = tabControllers[tab] { return vc }
        let vc: NSViewController
        switch tab {
        case .general:    vc = GeneralTabViewController()
        case .shortcuts:  vc = ShortcutsTabViewController()
        case .theme:      vc = ThemeTabViewController()
        case .typography: vc = TypographyTabViewController()
        case .syntax:     vc = SyntaxTabViewController()
        case .image:      vc = ImageTabViewController()
        case .about:      vc = AboutTabViewController()
        }
        tabControllers[tab] = vc
        return vc
    }

    @objc private func languageDidChange(_ notification: Notification) {
        let selectedTab = currentTab
        sidebarVC.tabs = Tab.allCases.map { (title: $0.title, symbol: $0.symbol) }
        sidebarVC.reloadData()
        tabControllers.removeAll()
        switchTo(selectedTab)
        sidebarVC.selectRow(selectedTab.rawValue)
    }
}

// MARK: - SidebarListViewController

/// 左侧列表，每行：图标 + 标题。
final class SidebarListViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {

    var tabs: [(title: String, symbol: String)] = []
    var onSelect: ((Int) -> Void)?

    private var tableView: NSTableView!

    override func loadView() {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = false
        scroll.borderType = .noBorder
        scroll.drawsBackground = false

        let tv = NSTableView()
        tv.style = .sourceList
        tv.headerView = nil
        tv.rowHeight = 36
        tv.allowsEmptySelection = false
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("item"))
        col.isEditable = false
        tv.addTableColumn(col)
        tv.dataSource = self
        tv.delegate = self

        scroll.documentView = tv
        self.tableView = tv
        self.view = scroll
    }

    func selectRow(_ row: Int) {
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    }

    func reloadData() {
        tableView.reloadData()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { tabs.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("SidebarCell")
        let cell: NSTableCellView
        if let reused = tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView {
            cell = reused
        } else {
            let c = NSTableCellView()
            c.identifier = id

            let img = NSImageView()
            img.translatesAutoresizingMaskIntoConstraints = false
            c.addSubview(img)
            c.imageView = img

            let tf = NSTextField(labelWithString: "")
            tf.translatesAutoresizingMaskIntoConstraints = false
            tf.font = NSFont.systemFont(ofSize: 13)
            c.addSubview(tf)
            c.textField = tf

            NSLayoutConstraint.activate([
                img.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 6),
                img.centerYAnchor.constraint(equalTo: c.centerYAnchor),
                img.widthAnchor.constraint(equalToConstant: 18),
                img.heightAnchor.constraint(equalToConstant: 18),
                tf.leadingAnchor.constraint(equalTo: img.trailingAnchor, constant: 6),
                tf.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -4),
                tf.centerYAnchor.constraint(equalTo: c.centerYAnchor),
            ])
            cell = c
        }

        let tab = tabs[row]
        cell.textField?.stringValue = tab.title
        cell.imageView?.image = NSImage(systemSymbolName: tab.symbol,
                                        accessibilityDescription: tab.title)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = tableView.selectedRow
        guard row >= 0 else { return }
        onSelect?(row)
    }
}

// MARK: - ContentContainerViewController

/// 右侧内容容器，纯容器，切换 tab 内容。
final class ContentContainerViewController: NSViewController {

    private var currentChild: NSViewController?

    override func loadView() {
        let v = NSView()
        v.wantsLayer = true
        self.view = v
    }

    func setContent(_ vc: NSViewController) {
        if let old = currentChild {
            old.view.removeFromSuperview()
            old.removeFromParent()
        }

        addChild(vc)
        let v = vc.view
        v.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(v)
        NSLayoutConstraint.activate([
            v.topAnchor.constraint(equalTo: view.topAnchor),
            v.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            v.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        currentChild = vc
    }
}
