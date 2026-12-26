import Cocoa

final class SettingsWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let store = SettingsStore.shared
    private let persistence = TabPersistenceStore.shared
    private var changeObserver: NSObjectProtocol?
    private var isReloading = false
    private var sessions: [TabSession] = []

    var onClose: (() -> Void)?

    private var enabledCheck, excelCheck, wordCheck, pptCheck, launchOnOfficeCheck, autoQuitCheck, launchCheck, syncFrameCheck: NSButton!
    private var unsavedDotCheck, tooltipCheck, dblClickCloseCheck, dblClickNewCheck, autoAvoidCheck: NSButton!
    private var recentCheck, reopenCheck: NSButton!
    private var searchPopup, hidePopup, cyclePopup: NSPopUpButton!
    private var menuBarModePopup, barStylePopup, widthModePopup, fontSizePopup, shortcutModPopup: NSPopUpButton!
    private var leftInsetLabel, rightInsetLabel: NSTextField!
    private var leftInsetSlider, rightInsetSlider: NSSlider!

    private let sessionsTable = NSTableView()
    private let sessionsScroll = NSScrollView()
    private let emptySessionsLabel = NSTextField(wrappingLabelWithString: "暂无保存的会话。可在标签栏右键菜单或下拉菜单中保存当前标签为工作区。")

    init() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 480),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: true
        )
        win.title = "MacDocTabs 偏好设置"
        win.center()
        super.init(window: win)
        win.delegate = self

        buildUI(in: win)
        reload()

        changeObserver = NotificationCenter.default.addObserver(
            forName: SettingsStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self, self.window?.isVisible == true else { return }
            self.reload()
        }
    }

    deinit {
        if let obs = changeObserver { NotificationCenter.default.removeObserver(obs) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show() {
        reload()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { onClose?() }

    // MARK: - Pure AppKit UI Builders

    private func makeCheck(_ title: String) -> NSButton {
        NSButton(checkboxWithTitle: title, target: self, action: #selector(onToggleChanged(_:)))
    }

    private func makePopup(_ items: [String]) -> NSPopUpButton {
        let p = NSPopUpButton()
        p.addItems(withTitles: items)
        p.target = self
        p.action = #selector(onPopupChanged(_:))
        return p
    }

    private func makeCaption(_ text: String) -> NSTextField {
        let tf = NSTextField(wrappingLabelWithString: text)
        tf.font = NSFont.systemFont(ofSize: 11)
        tf.textColor = .secondaryLabelColor
        return tf
    }

    private func makeRow(_ labelText: String, control: NSView) -> NSView {
        let label = NSTextField(labelWithString: labelText)
        label.alignment = .right
        label.translatesAutoresizingMaskIntoConstraints = false
        label.widthAnchor.constraint(equalToConstant: 110).isActive = true
        let row = NSStackView(views: [label, control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        return row
    }

    private func makeSliderRow(minVal: Double, maxVal: Double, value: Double) -> (NSView, NSTextField, NSSlider) {
        let label = NSTextField(labelWithString: "")
        label.font = NSFont.systemFont(ofSize: 12)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.widthAnchor.constraint(equalToConstant: 145).isActive = true

        let slider = NSSlider(value: value, minValue: minVal, maxValue: maxVal, target: self, action: #selector(onSliderChanged(_:)))
        slider.isContinuous = true
        slider.translatesAutoresizingMaskIntoConstraints = false
        slider.widthAnchor.constraint(equalToConstant: 240).isActive = true

        let row = NSStackView(views: [label, slider])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        return (row, label, slider)
    }

    private func makeVStack(_ views: [NSView], spacing: CGFloat = 10) -> NSView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -18),
        ])
        return container
    }

    private func buildUI(in win: NSWindow) {
        enabledCheck = makeCheck("启用 Office 标签栏")
        excelCheck = makeCheck("Excel")
        wordCheck = makeCheck("Word")
        pptCheck = makeCheck("PowerPoint")
        launchOnOfficeCheck = makeCheck("随 Word / Excel / PowerPoint 自动启动（后台轻量监听）")
        autoQuitCheck = makeCheck("所有 Office 退出后自动退出 MacDocTabs")
        launchCheck = makeCheck("登录时直接启动主程序")
        menuBarModePopup = makePopup(MenuBarIconMode.allCases.map { $0.displayName })
        syncFrameCheck = makeCheck("切换标签时同步窗口大小与位置")
        barStylePopup = makePopup(BarStyle.allCases.map { $0.displayName })

        widthModePopup = makePopup(TabWidthMode.allCases.map { $0.displayName })
        fontSizePopup = makePopup(["11 pt", "12 pt", "13 pt"])
        unsavedDotCheck = makeCheck("显示未保存橙色圆点")
        tooltipCheck = makeCheck("悬停显示完整文件路径")
        dblClickCloseCheck = makeCheck("双击标签关闭文档")
        dblClickNewCheck = makeCheck("双击空白处新建文档")
        autoAvoidCheck = makeCheck("自动检测并避开 Office 标题栏按钮")
        let (leftRow, lLabel, lSlider) = makeSliderRow(minVal: 76, maxVal: 460, value: 280)
        let (rightRow, rLabel, rSlider) = makeSliderRow(minVal: 14, maxVal: 460, value: 260)
        leftInsetLabel = lLabel; leftInsetSlider = lSlider
        rightInsetLabel = rLabel; rightInsetSlider = rSlider

        shortcutModPopup = makePopup(ShortcutModifier.allCases.map { $0.displayName })
        func choices(_ modifiers: [TabModifier], _ key: String) -> [String] {
            modifiers.map { $0.rawValue + ($0 == .disabled ? "" : key) }
        }
        searchPopup = makePopup(choices(TabModifier.standard, "K"))
        hidePopup = makePopup(choices(TabModifier.hide, "H"))
        cyclePopup = makePopup(choices(TabModifier.standard, "Tab"))

        let appRow = NSStackView(views: [excelCheck, wordCheck, pptCheck])
        appRow.orientation = .horizontal
        appRow.spacing = 16

        let generalTab = makeVStack([
            enabledCheck, appRow, launchOnOfficeCheck, autoQuitCheck, launchCheck,
            makeRow("菜单栏图标：", control: menuBarModePopup),
            syncFrameCheck,
            makeRow("标签栏样式：", control: barStylePopup),
            makeCaption("标签栏直接覆盖在 Office 原生标题栏上方（避开左上角红绿灯），开启“同步窗口大小与位置”前不会强制移动或缩放窗口。"),
        ], spacing: 10)

        let resetBtn = NSButton(title: "重置各应用微调", target: self, action: #selector(onResetInsets))
        resetBtn.controlSize = .small
        resetBtn.font = NSFont.systemFont(ofSize: 11)
        let hintRow = NSStackView(views: [makeCaption("提示：直接拖动标签栏左/右边缘可为当前应用单独微调。"), resetBtn])
        hintRow.orientation = .horizontal
        hintRow.alignment = .centerY
        hintRow.spacing = 8

        let appearanceTab = makeVStack([
            makeRow("标签宽度：", control: widthModePopup),
            makeRow("字体大小：", control: fontSizePopup),
            unsavedDotCheck, tooltipCheck, dblClickCloseCheck, dblClickNewCheck, autoAvoidCheck,
            leftRow, rightRow, hintRow,
        ], spacing: 8)

        recentCheck = makeCheck("切换键优先返回上次使用的标签")
        reopenCheck = makeCheck("重新打开刚关闭的本地文档 (⇧⌘T)")
        let fixedHeader = NSTextField(labelWithString: "操作提示：")
        fixedHeader.font = NSFont.boldSystemFont(ofSize: 11)
        fixedHeader.textColor = .secondaryLabelColor
        let shortcutsTab = makeVStack([
            makeRow("数字直达快捷键：", control: shortcutModPopup),
            makeRow("快速搜索：", control: searchPopup),
            makeRow("隐藏或恢复：", control: hidePopup),
            makeRow("切换标签：", control: cyclePopup), recentCheck, reopenCheck, fixedHeader,
            makeCaption("• 切换标签时按住 ⇧ 可反向切换\n• 鼠标中键点击标签：关闭标签\n• 滚轮 / 触控板左右滑：滚动标签栏"),
        ], spacing: 12)

        let tabView = NSTabView(frame: NSRect(x: 12, y: 12, width: 456, height: 456))
        tabView.autoresizingMask = [.width, .height]
        for (title, view) in [("常规", generalTab), ("外观与交互", appearanceTab), ("快捷键", shortcutsTab), ("会话与记录", buildSessionsTab())] {
            let item = NSTabViewItem()
            item.label = title
            item.view = view
            tabView.addTabViewItem(item)
        }

        let root = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 480))
        root.addSubview(tabView)
        win.contentView = root
    }

    private func buildSessionsTab() -> NSView {
        let container = NSView()
        let title = NSTextField(labelWithString: "已保存的工作区会话")
        title.font = NSFont.boldSystemFont(ofSize: 13)
        let clearBtn = NSButton(title: "清空最近文档记录", target: self, action: #selector(onClearRecent))
        let header = NSStackView(views: [title, clearBtn])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.distribution = .equalSpacing
        header.translatesAutoresizingMaskIntoConstraints = false

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("session"))
        col.width = 400
        sessionsTable.addTableColumn(col)
        sessionsTable.headerView = nil
        sessionsTable.rowHeight = 42
        sessionsTable.selectionHighlightStyle = .none
        sessionsTable.dataSource = self
        sessionsTable.delegate = self

        sessionsScroll.documentView = sessionsTable
        sessionsScroll.hasVerticalScroller = true
        sessionsScroll.borderType = .bezelBorder
        sessionsScroll.translatesAutoresizingMaskIntoConstraints = false

        emptySessionsLabel.font = NSFont.systemFont(ofSize: 12)
        emptySessionsLabel.textColor = .secondaryLabelColor
        emptySessionsLabel.alignment = .center
        emptySessionsLabel.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(header)
        container.addSubview(sessionsScroll)
        container.addSubview(emptySessionsLabel)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: container.topAnchor, constant: 14),
            header.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            sessionsScroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 10),
            sessionsScroll.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            sessionsScroll.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            sessionsScroll.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -14),
            emptySessionsLabel.centerYAnchor.constraint(equalTo: sessionsScroll.centerYAnchor),
            emptySessionsLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 28),
            emptySessionsLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -28),
        ])
        return container
    }

    // MARK: - Sync & Actions

    func reload() {
        guard !isReloading else { return }
        isReloading = true
        defer { isReloading = false }

        enabledCheck.state = store.isEnabled ? .on : .off
        excelCheck.state = store.isAppEnabled(bundleID: "com.microsoft.Excel") ? .on : .off
        wordCheck.state = store.isAppEnabled(bundleID: "com.microsoft.Word") ? .on : .off
        pptCheck.state = store.isAppEnabled(bundleID: "com.microsoft.Powerpoint") ? .on : .off
        launchOnOfficeCheck.state = store.launchOnOfficeOpen ? .on : .off
        autoQuitCheck.state = store.autoQuitWhenOfficeExits ? .on : .off
        launchCheck.state = store.launchAtLogin ? .on : .off
        if let idx = MenuBarIconMode.allCases.firstIndex(of: store.menuBarIconMode) { menuBarModePopup.selectItem(at: idx) }
        syncFrameCheck.state = store.syncWindowFrame ? .on : .off
        if let idx = BarStyle.allCases.firstIndex(of: store.barStyle) { barStylePopup.selectItem(at: idx) }
        if let idx = TabWidthMode.allCases.firstIndex(of: store.tabWidthMode) { widthModePopup.selectItem(at: idx) }
        fontSizePopup.selectItem(at: [CGFloat(11), 12, 13].firstIndex(of: store.tabFontSize) ?? 1)

        unsavedDotCheck.state = store.showUnsavedDot ? .on : .off
        tooltipCheck.state = store.showFilePathTooltip ? .on : .off
        dblClickCloseCheck.state = store.doubleClickToClose ? .on : .off
        dblClickNewCheck.state = store.doubleClickBlankToNew ? .on : .off
        autoAvoidCheck.state = store.autoAvoidTitlebarButtons ? .on : .off

        leftInsetSlider.doubleValue = Double(store.titlebarLeftInset)
        leftInsetLabel.stringValue = "默认左侧留白 (\(Int(store.titlebarLeftInset)) pt)"
        rightInsetSlider.doubleValue = Double(store.titlebarRightInset)
        rightInsetLabel.stringValue = "默认右侧留白 (\(Int(store.titlebarRightInset)) pt)"

        if let idx = ShortcutModifier.allCases.firstIndex(of: store.numberShortcutModifier) { shortcutModPopup.selectItem(at: idx) }
        hidePopup.selectItem(at: TabModifier.hide.firstIndex(of: store.hideModifier) ?? 0)
        searchPopup.selectItem(at: TabModifier.standard.firstIndex(of: store.searchModifier) ?? 0)
        recentCheck.state = store.recentSwitch ? .on : .off
        reopenCheck.state = store.reopenShortcut ? .on : .off
        cyclePopup.selectItem(at: TabModifier.standard.firstIndex(of: store.cycleModifier) ?? 0)
        reloadSessions()
    }

    private func reloadSessions() {
        sessions = persistence.getSessions()
        sessionsScroll.isHidden = sessions.isEmpty
        emptySessionsLabel.isHidden = !sessions.isEmpty
        sessionsTable.reloadData()
    }

    @objc private func onToggleChanged(_ sender: NSButton) {
        guard !isReloading else { return }
        let on = (sender.state == .on)
        switch sender {
        case recentCheck: store.recentSwitch = on
        case reopenCheck: store.reopenShortcut = on
        case enabledCheck: store.isEnabled = on
        case excelCheck: store.setAppEnabled(on, bundleID: "com.microsoft.Excel")
        case wordCheck: store.setAppEnabled(on, bundleID: "com.microsoft.Word")
        case pptCheck: store.setAppEnabled(on, bundleID: "com.microsoft.Powerpoint")
        case launchOnOfficeCheck, launchCheck:
            let watcher = sender === launchOnOfficeCheck
            launchOnOfficeCheck.isEnabled = false
            launchCheck.isEnabled = false
            DispatchQueue.global(qos: .userInitiated).async { [weak self, store] in
                if watcher { store.launchOnOfficeOpen = on } else { store.launchAtLogin = on }
                DispatchQueue.main.async {
                    self?.launchOnOfficeCheck.isEnabled = true
                    self?.launchCheck.isEnabled = true
                    self?.reload()
                }
            }
        case autoQuitCheck: store.autoQuitWhenOfficeExits = on
        case syncFrameCheck: store.syncWindowFrame = on
        case unsavedDotCheck: store.showUnsavedDot = on
        case tooltipCheck: store.showFilePathTooltip = on
        case dblClickCloseCheck: store.doubleClickToClose = on
        case dblClickNewCheck: store.doubleClickBlankToNew = on
        case autoAvoidCheck: store.autoAvoidTitlebarButtons = on
        default: break
        }
    }

    @objc private func onPopupChanged(_ sender: NSPopUpButton) {
        guard !isReloading else { return }
        let idx = sender.indexOfSelectedItem
        switch sender {
        case menuBarModePopup where idx >= 0 && idx < MenuBarIconMode.allCases.count: store.menuBarIconMode = MenuBarIconMode.allCases[idx]
        case barStylePopup where idx >= 0 && idx < BarStyle.allCases.count: store.barStyle = BarStyle.allCases[idx]
        case widthModePopup where idx >= 0 && idx < TabWidthMode.allCases.count: store.tabWidthMode = TabWidthMode.allCases[idx]
        case fontSizePopup where idx >= 0 && idx < 3: store.tabFontSize = [11, 12, 13][idx]
        case hidePopup where TabModifier.hide.indices.contains(idx): store.hideModifier = TabModifier.hide[idx]
        case searchPopup where TabModifier.standard.indices.contains(idx): store.searchModifier = TabModifier.standard[idx]
        case cyclePopup where TabModifier.standard.indices.contains(idx): store.cycleModifier = TabModifier.standard[idx]
        case shortcutModPopup where idx >= 0 && idx < ShortcutModifier.allCases.count: store.numberShortcutModifier = ShortcutModifier.allCases[idx]
        default: break
        }
    }

    @objc private func onSliderChanged(_ sender: NSSlider) {
        guard !isReloading else { return }
        let stepped = (sender.doubleValue / 10.0).rounded() * 10.0
        sender.doubleValue = stepped
        if sender === leftInsetSlider {
            leftInsetLabel.stringValue = "默认左侧留白 (\(Int(stepped)) pt)"
            store.titlebarLeftInset = CGFloat(stepped)
        } else if sender === rightInsetSlider {
            rightInsetLabel.stringValue = "默认右侧留白 (\(Int(stepped)) pt)"
            store.titlebarRightInset = CGFloat(stepped)
        }
    }

    @objc private func onResetInsets() { store.resetPerAppInsets() }
    @objc private func onClearRecent() { persistence.clearRecent() }

    @objc private func onDeleteSession(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let id = UUID(uuidString: raw) else { return }
        persistence.removeSession(id: id)
        reloadSessions()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { sessions.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0 && row < sessions.count else { return nil }
        let sess = sessions[row]
        let cellID = NSUserInterfaceItemIdentifier("SessionRow")
        let cell = (tableView.makeView(withIdentifier: cellID, owner: self) as? NSTableCellView) ?? {
            let c = NSTableCellView()
            c.identifier = cellID
            let nameField = NSTextField(labelWithString: "")
            nameField.font = NSFont.systemFont(ofSize: 13, weight: .medium)
            nameField.frame = NSRect(x: 8, y: 20, width: 310, height: 18)
            let countField = NSTextField(labelWithString: "")
            countField.font = NSFont.systemFont(ofSize: 11)
            countField.textColor = .secondaryLabelColor
            countField.frame = NSRect(x: 8, y: 4, width: 310, height: 15)
            let delBtn = NSButton(title: "删除", target: self, action: #selector(onDeleteSession(_:)))
            delBtn.bezelStyle = .rounded
            delBtn.controlSize = .small
            delBtn.frame = NSRect(x: 332, y: 10, width: 54, height: 22)
            c.addSubview(nameField)
            c.addSubview(countField)
            c.addSubview(delBtn)
            c.textField = nameField
            return c
        }()
        let fields = cell.subviews.compactMap { $0 as? NSTextField }
        fields.first?.stringValue = sess.name
        fields.last?.stringValue = "\(sess.docs.count) 个文档"
        cell.subviews.compactMap { $0 as? NSButton }.first?.identifier = NSUserInterfaceItemIdentifier(sess.id.uuidString)
        return cell
    }
}
