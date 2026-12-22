import Cocoa

final class QuickSearchPanel: NSPanel, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private enum SearchEntry {
        case openTab(OfficeTabItem)
        case recentDoc(RecentDoc)
    }

    private let searchField = NSTextField()
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()

    private var allTabs: [OfficeTabItem] = []
    private var recentDocs: [RecentDoc] = []
    private var filtered: [SearchEntry] = []

    var onSelectTab: ((OfficeTabItem) -> Void)?
    var onSelectRecent: ((String) -> Void)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 320),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isFloatingPanel = true
        level = .floating
        isReleasedWhenClosed = false
        collectionBehavior = [.moveToActiveSpace, .transient]

        let visual = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 460, height: 320))
        visual.material = .popover
        visual.blendingMode = .behindWindow
        visual.state = .active
        visual.autoresizingMask = [.width, .height]

        searchField.frame = NSRect(x: 16, y: 274, width: 428, height: 30)
        searchField.placeholderString = "搜索已打开的文档或最近文件… (↑↓ 选择，Enter 跳转，Esc 关闭)"
        searchField.isBezeled = false
        searchField.focusRingType = .none
        searchField.drawsBackground = false
        searchField.font = NSFont.systemFont(ofSize: 14)
        searchField.delegate = self
        searchField.autoresizingMask = [.width, .minYMargin]
        visual.addSubview(searchField)

        let sep = NSBox(frame: NSRect(x: 12, y: 266, width: 436, height: 1))
        sep.boxType = .separator
        sep.autoresizingMask = [.width, .minYMargin]
        visual.addSubview(sep)

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("item"))
        col.width = 430
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.rowHeight = 38
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(onDoubleClick)

        scrollView.frame = NSRect(x: 8, y: 8, width: 444, height: 252)
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.autoresizingMask = [.width, .height]
        visual.addSubview(scrollView)

        contentView = visual
    }

    func show(tabs: [OfficeTabItem], recentDocs: [RecentDoc], relativeTo windowFrame: CGRect?) {
        self.allTabs = tabs
        let openPaths = Set(tabs.compactMap { $0.documentPath })
        self.recentDocs = recentDocs.filter { !openPaths.contains($0.path) }
        searchField.stringValue = ""
        applyFilter()

        if let wf = windowFrame {
            let cocoaWF = AXWindowManager.axToCocoa(rect: wf)
            setFrameOrigin(NSPoint(x: cocoaWF.midX - frame.width / 2, y: cocoaWF.maxY - frame.height - 60))
        } else {
            center()
        }

        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        makeFirstResponder(searchField)
    }

    private func dismissAndClear() {
        orderOut(nil)
        allTabs.removeAll(keepingCapacity: false)
        recentDocs.removeAll(keepingCapacity: false)
        filtered.removeAll(keepingCapacity: false)
        tableView.reloadData()
    }

    override func resignKey() {
        super.resignKey()
        if isVisible { dismissAndClear() }
    }

    private func applyFilter() {
        let q = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var res: [SearchEntry] = []

        for tab in allTabs {
            if q.isEmpty ||
                tab.displayTitle.lowercased().contains(q) ||
                tab.title.lowercased().contains(q) ||
                (tab.documentPath?.lowercased().contains(q) ?? false) {
                res.append(.openTab(tab))
            }
        }
        for doc in recentDocs {
            if q.isEmpty ||
                doc.title.lowercased().contains(q) ||
                doc.path.lowercased().contains(q) {
                res.append(.recentDoc(doc))
            }
        }
        filtered = res
        tableView.reloadData()
        if !filtered.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
    }

    func controlTextDidChange(_ obj: Notification) { applyFilter() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.moveUp(_:)) {
            let row = max(0, tableView.selectedRow - 1)
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            tableView.scrollRowToVisible(row)
            return true
        }
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            let row = min(max(0, filtered.count - 1), tableView.selectedRow + 1)
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            tableView.scrollRowToVisible(row)
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            confirmSelection()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            dismissAndClear()
            return true
        }
        return false
    }

    @objc private func onDoubleClick() { confirmSelection() }

    private func confirmSelection() {
        let row = tableView.selectedRow
        guard row >= 0 && row < filtered.count else { return }
        let entry = filtered[row]
        dismissAndClear()
        switch entry {
        case .openTab(let tab): onSelectTab?(tab)
        case .recentDoc(let doc): onSelectRecent?(doc.path)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { filtered.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("SearchCell")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
            let c = NSTableCellView()
            c.identifier = id
            let tf = NSTextField(labelWithString: "")
            tf.lineBreakMode = .byTruncatingTail
            tf.frame = NSRect(x: 8, y: 17, width: 410, height: 17)
            tf.font = NSFont.systemFont(ofSize: 13, weight: .medium)
            let sub = NSTextField(labelWithString: "")
            sub.lineBreakMode = .byTruncatingMiddle
            sub.frame = NSRect(x: 8, y: 2, width: 410, height: 14)
            sub.font = NSFont.systemFont(ofSize: 11)
            sub.textColor = .secondaryLabelColor
            c.addSubview(tf)
            c.addSubview(sub)
            c.textField = tf
            return c
        }()

        let entry = filtered[row]
        let subField = cell.subviews.compactMap { $0 as? NSTextField }.last
        switch entry {
        case .openTab(let tab):
            var prefix = tab.isActive ? "● " : ""
            if tab.isPinned { prefix += "[固定] " }
            if tab.isMinimized { prefix += "[最小化] " }
            cell.textField?.stringValue = prefix + tab.displayTitle
            subField?.stringValue = tab.documentPath ?? "已打开窗口"
        case .recentDoc(let doc):
            cell.textField?.stringValue = "[最近] " + doc.title
            subField?.stringValue = doc.path
        }
        return cell
    }
}
