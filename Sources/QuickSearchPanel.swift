import Cocoa

final class QuickSearchPanel: NSPanel, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private struct SearchEntry {
        let bundleID: String
        let title: String
        let path: String?
        let tab: OfficeTabItem?
        let index: SearchIndex
        var identity: String { bundleID + (tab.map { "#\($0.id)" } ?? (path ?? "")) }
    }

    private let searchField = NSTextField()
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()

    private var entries: [SearchEntry] = []
    private var filtered: [SearchEntry] = []
    private var generation = 0

    var onSelectTab: ((String, OfficeTabItem) -> Void)?
    var onSelectRecent: ((String, String) -> Void)?
    var onCancel: (() -> Void)?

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
        searchField.placeholderString = "搜索 Office 文档 · 支持拼音首字母、目录和分组"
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

    func show(bundleID: String, tabs: [OfficeTabItem], recentDocs: [RecentDoc], relativeTo windowFrame: CGRect?) -> Int {
        generation += 1
        entries = []
        searchField.stringValue = ""
        append(bundleID: bundleID, tabs: tabs, recentDocs: recentDocs, generation: generation)

        if let wf = windowFrame {
            let cocoaWF = AXWindowManager.axToCocoa(rect: wf)
            setFrameOrigin(NSPoint(x: cocoaWF.midX - frame.width / 2, y: cocoaWF.maxY - frame.height - 60))
        } else {
            center()
        }

        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        makeFirstResponder(searchField)
        return generation
    }

    func append(bundleID: String, tabs: [OfficeTabItem], recentDocs: [RecentDoc], generation: Int) {
        guard generation == self.generation, let theme = OfficeAppTheme.all[bundleID] else { return }
        let paths = Set(tabs.compactMap { $0.documentPath })
        for tab in tabs {
            let labels = [tab.title, tab.displayTitle, tab.customGroup ?? "", theme.name]
            entries.append(SearchEntry(bundleID: bundleID, title: tab.displayTitle, path: tab.documentPath, tab: tab,
                                       index: SearchIndex(labels, path: tab.documentPath)))
        }
        for doc in recentDocs where !paths.contains(doc.path) {
            entries.append(SearchEntry(bundleID: bundleID, title: doc.title, path: doc.path, tab: nil,
                                       index: SearchIndex([doc.title, theme.name], path: doc.path)))
        }
        applyFilter(keepSelection: true)
    }

    private func dismissAndClear() {
        generation += 1
        entries = []
        orderOut(nil)
        filtered.removeAll(keepingCapacity: false)
        tableView.reloadData()
    }

    override func resignKey() {
        super.resignKey()
        if isVisible { dismissAndClear() }
    }

    private func applyFilter(keepSelection: Bool = false) {
        let selected = keepSelection && filtered.indices.contains(tableView.selectedRow) ? filtered[tableView.selectedRow].identity : nil
        let matches = entries.filter { $0.index.matches(searchField.stringValue) }
        filtered = matches.filter { $0.tab != nil } + matches.filter { $0.tab == nil }
        tableView.reloadData()
        if !filtered.isEmpty {
            let row = filtered.firstIndex { $0.identity == selected } ?? 0
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            tableView.scrollRowToVisible(row)
        }
    }

    func controlTextDidChange(_ obj: Notification) { applyFilter() }

    override func cancelOperation(_ sender: Any?) {
        dismissAndClear()
        onCancel?()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.moveUp(_:)) {
            guard !filtered.isEmpty else { return true }
            let row = max(0, tableView.selectedRow - 1)
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            tableView.scrollRowToVisible(row)
            return true
        }
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            guard !filtered.isEmpty else { return true }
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
            cancelOperation(nil)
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
        if let tab = entry.tab { onSelectTab?(entry.bundleID, tab) }
        else if let path = entry.path { onSelectRecent?(entry.bundleID, path) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { filtered.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("SearchCell")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
            let c = NSTableCellView()
            c.identifier = id
            let tf = NSTextField(labelWithString: "")
            tf.lineBreakMode = .byTruncatingMiddle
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
        let app = OfficeAppTheme.all[entry.bundleID]?.name ?? ""
        var prefix = "[" + app + "] "
        if let tab = entry.tab {
            if tab.isActive { prefix += "● " }
            if tab.isPinned { prefix += "[固定] " }
            if tab.isMinimized { prefix += "[最小化] " }
        } else { prefix += "[最近] " }
        cell.textField?.stringValue = prefix + entry.title
        subField?.stringValue = entry.path ?? "已打开窗口"
        return cell
    }
}
