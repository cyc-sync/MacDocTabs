import Cocoa
import ApplicationServices
import Carbon

final class AppDelegate: NSObject, NSApplicationDelegate, TabBarPanelDelegate {
    private let axManager = AXWindowManager()
    private lazy var searchReader = AXWindowManager()
    private let panel = TabBarPanel()
    private var quickSearch: QuickSearchPanel?
    private var settingsController: SettingsWindowController?
    private let settings = SettingsStore.shared
    private let persistence = TabPersistenceStore.shared

    private var statusItem: NSStatusItem?
    private var statusMenuItem: NSMenuItem?
    private var enabledMenuItem: NSMenuItem?
    private var tempHideMenuItem: NSMenuItem?
    private var excelEnabledItem: NSMenuItem?
    private var wordEnabledItem: NSMenuItem?
    private var pptEnabledItem: NSMenuItem?
    private var overlayStyleMenuItem: NSMenuItem?
    private var pillStyleMenuItem: NSMenuItem?
    private var syncFrameMenuItem: NSMenuItem?
    private var accessibilityMenuItem: NSMenuItem?
    private var autoQuitWorkItem: DispatchWorkItem?

    private var isTemporarilyHidden = false
    private let barHeight: CGFloat = 28

    private var activeApp: NSRunningApplication?
    private var activeBundleID: String?
    private var histories: [String: TabHistory] = [:]
    private var reopening = Set<String>()
    private var currentTabs: [OfficeTabItem] = []
    private var lastAnchorElement: AXUIElement?
    private var lastAnchorFrame: CGRect?
    private var detectedInsets: (left: CGFloat?, right: CGFloat?) = (nil, nil)
    private var detectedInsetsCacheKey: String = ""
    private var lastBarWidth: CGFloat = 0
    private var lastSnapshotSignature: String = ""
    private var scrollOffsetByApp: [String: Int] = [:]
    private var lastActiveKeyByApp: [String: String] = [:]

    private var isTitlebarDragging = false
    private var dragMonitor: Any?
    private var batch: BatchOperation?
    private var scanGeneration = 0
    private var cachedScan: AXWindowManager.Scan?
    private var scanning = false
    private var pendingScan = false
    private var pollDelay: TimeInterval = 2
    private var visibleCount = 1
    private var readingFrame = false
    private var pendingFrame = false
    private var fallbackTimer: Timer?
    private var trustPollTimer: Timer?
    private var debounceWorkItem: DispatchWorkItem?
    private lazy var shortcuts = OfficeShortcuts()

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        shortcuts.onPress = { [weak self] action in self?.handleShortcut(action) }
        panel.tabDelegate = self
        settings.onChange = { [weak self] in
            guard let self = self else { return }
            self.lastSnapshotSignature = ""
            self.lastActiveKeyByApp.removeAll()
            self.detectedInsetsCacheKey = ""
            if self.settings.hideModifier == .disabled { self.isTemporarilyHidden = false }
            self.updateStatusItemVisibility()
            if !self.settings.isEnabled || self.activeBundleID.map({ !self.settings.isAppEnabled(bundleID: $0) }) == true {
                self.deactivateOffice()
            } else if self.activeApp == nil {
                self.syncFrontmostApp()
            } else {
                self.scanGeneration += 1
                self.refresh(force: true)
            }
        }

        updateStatusItemVisibility()
        setupWorkspaceObservers()
        checkAccessibilityAndStart()

        if settings.menuBarIconMode == .hidden && !isAnyOfficeAppRunning() {
            tabBarDidRequestOpenSettings()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        tabBarDidRequestOpenSettings()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        autoQuitWorkItem?.cancel()
        autoQuitWorkItem = nil
        persistence.saveNow()
        deactivateOffice()
        trustPollTimer?.invalidate()
        trustPollTimer = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Main Menu (key equivalents for accessory app)

    private func setupMainMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于 MacDocTabs", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let hideItem = appMenu.addItem(withTitle: "隐藏 MacDocTabs", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        hideItem.keyEquivalentModifierMask = [.command]
        let hideOthersItem = appMenu.addItem(withTitle: "隐藏其他", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthersItem.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "全部显示", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 MacDocTabs", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenuItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    // MARK: - Status Menu

    private func addStatusItem(
        to menu: NSMenu,
        title: String,
        action: Selector? = nil,
        key: String = "",
        represented: Any? = nil,
        enabled: Bool = true,
        submenu: NSMenu? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        if action != nil { item.target = self }
        item.representedObject = represented
        item.isEnabled = enabled
        item.submenu = submenu
        menu.addItem(item)
        return item
    }

    private func isAnyOfficeAppRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            guard let bid = app.bundleIdentifier else { return false }
            return OfficeAppTheme.all[bid] != nil && !app.isTerminated
        }
    }

    private func updateStatusItemVisibility() {
        let shouldShow: Bool
        if !AXIsProcessTrusted() {
            shouldShow = true
        } else {
            switch settings.menuBarIconMode {
            case .hidden: shouldShow = false
            case .whenOfficeRunning: shouldShow = isAnyOfficeAppRunning()
            case .always: shouldShow = true
            }
        }

        if shouldShow {
            if statusItem == nil {
                setupStatusMenu()
            } else {
                updateMenuStates()
            }
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
            statusMenuItem = nil
            enabledMenuItem = nil
            tempHideMenuItem = nil
            excelEnabledItem = nil
            wordEnabledItem = nil
            pptEnabledItem = nil
            overlayStyleMenuItem = nil
            pillStyleMenuItem = nil
            syncFrameMenuItem = nil
            accessibilityMenuItem = nil
        }
    }

    private func setupStatusMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item
        if let button = item.button {
            button.toolTip = "MacDocTabs"
            if let img = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "MacDocTabs") {
                img.isTemplate = true
                button.image = img
            } else {
                button.title = "Tab"
            }
        }

        let menu = NSMenu()
        statusMenuItem = addStatusItem(to: menu, title: "MacDocTabs 运行中", enabled: false)
        menu.addItem(.separator())

        enabledMenuItem = addStatusItem(to: menu, title: "启用标签栏", action: #selector(toggleEnabled))
        tempHideMenuItem = addStatusItem(to: menu, title: "暂时隐藏标签栏", action: #selector(toggleTempHide))

        let perAppMenu = NSMenu()
        excelEnabledItem = addStatusItem(to: perAppMenu, title: "Microsoft Excel", action: #selector(togglePerApp(_:)), represented: "com.microsoft.Excel")
        wordEnabledItem = addStatusItem(to: perAppMenu, title: "Microsoft Word", action: #selector(togglePerApp(_:)), represented: "com.microsoft.Word")
        pptEnabledItem = addStatusItem(to: perAppMenu, title: "Microsoft PowerPoint", action: #selector(togglePerApp(_:)), represented: "com.microsoft.Powerpoint")
        _ = addStatusItem(to: menu, title: "按应用启用", submenu: perAppMenu)

        syncFrameMenuItem = addStatusItem(to: menu, title: "切换标签时同步窗口大小", action: #selector(toggleSyncFrame))
        menu.addItem(.separator())

        overlayStyleMenuItem = addStatusItem(to: menu, title: "样式：标题栏嵌入", action: #selector(selectOverlayStyle))
        pillStyleMenuItem = addStatusItem(to: menu, title: "样式：悬浮胶囊", action: #selector(selectPillStyle))
        menu.addItem(.separator())

        _ = addStatusItem(to: menu, title: "快速搜索标签…", action: #selector(openQuickSearch))
        _ = addStatusItem(to: menu, title: "偏好设置…", action: #selector(openSettings), key: ",")
        menu.addItem(.separator())

        accessibilityMenuItem = addStatusItem(to: menu, title: "打开辅助功能设置…", action: #selector(openAccessibilitySettings))
        _ = addStatusItem(to: menu, title: "隐藏菜单栏图标", action: #selector(hideMenuBarIcon))
        _ = addStatusItem(to: menu, title: "退出 MacDocTabs", action: #selector(quitApp), key: "q")

        item.menu = menu
        updateMenuStates()
    }

    private func updateMenuStates() {
        guard statusItem != nil else { return }
        let trusted = AXIsProcessTrusted()
        statusMenuItem?.title = trusted ? "MacDocTabs 运行中" : "等待辅助功能权限…"
        accessibilityMenuItem?.isHidden = trusted
        enabledMenuItem?.state = settings.isEnabled ? .on : .off
        let hint = settings.hideModifier == .disabled ? "" : " (" + settings.hideModifier.rawValue + "H)"
        tempHideMenuItem?.title = (isTemporarilyHidden ? "恢复显示标签栏" : "暂时隐藏标签栏") + hint
        excelEnabledItem?.state = settings.isAppEnabled(bundleID: "com.microsoft.Excel") ? .on : .off
        wordEnabledItem?.state = settings.isAppEnabled(bundleID: "com.microsoft.Word") ? .on : .off
        pptEnabledItem?.state = settings.isAppEnabled(bundleID: "com.microsoft.Powerpoint") ? .on : .off
        syncFrameMenuItem?.state = settings.syncWindowFrame ? .on : .off
        overlayStyleMenuItem?.state = (settings.barStyle == .titlebarOverlay) ? .on : .off
        pillStyleMenuItem?.state = (settings.barStyle == .floatingPill) ? .on : .off
    }

    @objc private func hideMenuBarIcon() { settings.menuBarIconMode = .hidden }

    @objc private func toggleEnabled() {
        settings.isEnabled.toggle()
        if !settings.isEnabled { hidePanel() }
    }

    @objc private func toggleTempHide() {
        isTemporarilyHidden.toggle()
        updateMenuStates()
        if isTemporarilyHidden {
            scanGeneration += 1
            hidePanel()
        } else {
            refresh(force: true)
        }
    }

    @objc private func togglePerApp(_ sender: NSMenuItem) {
        guard let bid = sender.representedObject as? String else { return }
        settings.setAppEnabled(!settings.isAppEnabled(bundleID: bid), bundleID: bid)
    }

    @objc private func toggleSyncFrame() { settings.syncWindowFrame.toggle() }
    @objc private func selectOverlayStyle() { settings.barStyle = .titlebarOverlay }
    @objc private func selectPillStyle() { settings.barStyle = .floatingPill }
    @objc private func openQuickSearch() { tabBarDidRequestQuickSearch() }
    @objc private func openSettings() { tabBarDidRequestOpenSettings() }

    @objc private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func quitApp() { NSApp.terminate(nil) }

    // MARK: - Accessibility Trust

    private func startTrustPolling() {
        guard trustPollTimer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] t in
            guard let self = self else { return }
            if AXIsProcessTrusted() {
                t.invalidate()
                self.trustPollTimer = nil
                self.updateStatusItemVisibility()
                self.syncFrontmostApp()
            }
        }
        timer.tolerance = 0.5
        trustPollTimer = timer
    }

    private func checkAccessibilityAndStart() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(opts)
        updateMenuStates()

        if trusted {
            syncFrontmostApp()
        } else {
            startTrustPolling()
        }
    }

    // MARK: - Workspace & Screen Observers

    private func setupWorkspaceObservers() {
        let wsNC = NSWorkspace.shared.notificationCenter
        wsNC.addObserver(self, selector: #selector(onAppActivated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        wsNC.addObserver(self, selector: #selector(onAppDeactivated(_:)), name: NSWorkspace.didDeactivateApplicationNotification, object: nil)
        wsNC.addObserver(self, selector: #selector(onAppLaunched(_:)), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        wsNC.addObserver(self, selector: #selector(onAppTerminated(_:)), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        wsNC.addObserver(self, selector: #selector(onSpaceChanged(_:)), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(onScreenChanged(_:)),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    @objc private func onAppActivated(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        handleFrontApp(app)
    }

    @objc private func onAppDeactivated(_ note: Notification) {
        if quickSearch?.isVisible == true || NSApp.isActive { return }
        if let front = NSWorkspace.shared.frontmostApplication,
           let bid = front.bundleIdentifier,
           OfficeAppTheme.all[bid] != nil {
            return
        }
        deactivateOffice()
    }

    @objc private func onAppLaunched(_ note: Notification) {
        if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           let bid = app.bundleIdentifier,
           OfficeAppTheme.all[bid] != nil {
            autoQuitWorkItem?.cancel()
            autoQuitWorkItem = nil
        }
        updateStatusItemVisibility()
    }

    @objc private func onAppTerminated(_ note: Notification) {
        updateStatusItemVisibility()
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let bid = app.bundleIdentifier,
              OfficeAppTheme.all[bid] != nil else { return }
        if activeApp?.processIdentifier == app.processIdentifier { deactivateOffice() }
        histories[bid] = nil
        axManager.forgetWindows(bundleID: bid)
        guard settings.autoQuitWhenOfficeExits else { return }

        autoQuitWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            if !self.isAnyOfficeAppRunning() && !(self.settingsController?.window?.isVisible ?? false) {
                NSApp.terminate(nil)
            }
        }
        autoQuitWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: item)
    }

    @objc private func onSpaceChanged(_ note: Notification) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.syncFrontmostApp()
        }
    }

    @objc private func onScreenChanged(_ note: Notification) {
        scanGeneration += 1
        detectedInsetsCacheKey = ""
        refresh(force: true)
    }

    private func syncFrontmostApp() {
        if let front = NSWorkspace.shared.frontmostApplication {
            handleFrontApp(front)
        }
    }

    private func handleFrontApp(_ app: NSRunningApplication) {
        guard let bid = app.bundleIdentifier else {
            deactivateOffice()
            return
        }
        if bid == Bundle.main.bundleIdentifier {
            shortcuts.apply([:])
            fallbackTimer?.invalidate()
            debounceWorkItem?.cancel()
            scanGeneration += 1
            return
        }
        guard OfficeAppTheme.all[bid] != nil, settings.isEnabled, settings.isAppEnabled(bundleID: bid), AXIsProcessTrusted() else {
            deactivateOffice()
            return
        }
        activateOffice(app: app, bundleID: bid)
    }

    private func activateOffice(app: NSRunningApplication, bundleID: String) {
        if activeApp?.processIdentifier != app.processIdentifier {
            deactivateOffice()
        }
        activeApp = app
        activeBundleID = bundleID
        lastSnapshotSignature = ""
        detectedInsetsCacheKey = ""

        axManager.attachObserver(pid: app.processIdentifier) { [weak self] element, name in
            guard let self = self, self.activeApp?.isActive == true else { return }
            if name == kAXMovedNotification, let anchor = self.lastAnchorElement,
               CFEqual(element, anchor), self.panel.isVisible {
                self.syncPanelPositionOnly()
            } else {
                self.scheduleRefresh()
            }
        }
        startDragMonitor()
        updateShortcuts()

        resetPoll()
        refresh(force: true)
    }

    private func resetPoll() {
        pollDelay = 2
        schedulePoll()
    }

    private func schedulePoll() {
        fallbackTimer?.invalidate()
        guard activeApp?.isActive == true else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: pollDelay, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            self.pollDelay = min(10, self.pollDelay * 2)
            self.schedulePoll()
            self.refresh(force: false)
        }
        timer.tolerance = 0.4
        fallbackTimer = timer
    }

    private func deactivateOffice() {
        scanGeneration += 1
        pendingScan = false
        batch?.finish("已停止")
        activeApp = nil
        activeBundleID = nil
        cachedScan = nil
        currentTabs = []
        lastAnchorElement = nil
        lastAnchorFrame = nil
        lastSnapshotSignature = ""
        detectedInsetsCacheKey = ""
        isTitlebarDragging = false

        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        axManager.detachObserver()
        stopDragMonitor()
        shortcuts.apply([:])
        panel.clearSnapshot()
        fallbackTimer?.invalidate()
        fallbackTimer = nil

        hidePanel()
    }

    private func scheduleRefresh() {
        guard activeApp?.isActive == true, !isTitlebarDragging else { return }
        resetPoll()
        debounceWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.refresh(force: false) }
        debounceWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: item)
    }

    // MARK: - Titlebar Drag Monitor & Hotkeys

    private func startDragMonitor() {
        stopDragMonitor()
        dragMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self = self else { return }
            switch event.type {
            case .leftMouseDown:
                if let anchorFrame = self.lastAnchorFrame {
                    let axPt = AXWindowManager.cocoaPointToAX(NSEvent.mouseLocation)
                    self.isTitlebarDragging = self.axManager.isPointInTitlebar(axPt, windowFrame: anchorFrame)
                } else {
                    self.isTitlebarDragging = false
                }
            case .leftMouseDragged:
                if self.isTitlebarDragging { self.syncPanelPositionOnly() }
            case .leftMouseUp:
                if self.isTitlebarDragging {
                    self.isTitlebarDragging = false
                    self.scheduleRefresh()
                }
            default: break
            }
        }
    }

    private func stopDragMonitor() {
        if let m = dragMonitor {
            NSEvent.removeMonitor(m)
            dragMonitor = nil
        }
        isTitlebarDragging = false
    }

    private func updateShortcuts() {
        guard activeApp?.isActive == true, batch == nil, settings.isEnabled,
              let bid = activeBundleID, settings.isAppEnabled(bundleID: bid) else {
            shortcuts.apply([:])
            return
        }
        shortcuts.apply(OfficeShortcuts.bindings(
            visible: panel.isVisible, hidden: isTemporarilyHidden, count: currentTabs.count,
            selected: currentTabs.firstIndex(where: { $0.isActive }), hide: settings.hideModifier,
            search: settings.searchModifier, cycle: settings.cycleModifier, numbers: settings.numberShortcutModifier,
            canReopen: settings.reopenShortcut && lastClosedPath != nil && !isTemporarilyHidden &&
                (panel.isVisible || cachedScan?.presentIDs.isEmpty == true)))
    }

    private func handleShortcut(_ action: OfficeShortcuts.Action) {
        guard let app = activeApp, app.isActive, batch == nil,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { return }
        switch action {
        case .hide: toggleTempHide()
        case .search: tabBarDidRequestQuickSearch()
        case .reopen: tabBarDidReopen()
        case .next:
            if settings.recentSwitch && previousTab != nil { tabBarDidSelectPrevious() }
            else { switchByOffset(1) }
        case .previous: switchByOffset(-1)
        default: switchToIndex(action.index)
        }
    }

    private func switchByOffset(_ delta: Int) {
        guard currentTabs.count > 1 else { return }
        let activeIdx = currentTabs.firstIndex(where: { $0.isActive }) ?? 0
        tabBarDidSelectTab(currentTabs[(activeIdx + delta + currentTabs.count) % currentTabs.count])
    }

    private func switchToIndex(_ idx: Int) {
        guard idx >= 0 && idx < currentTabs.count else { return }
        tabBarDidSelectTab(currentTabs[idx])
    }

    // MARK: - Titlebar Overlay Geometry & Refresh

    private func computeClearances(forWidth w: CGFloat, bundleID: String?) -> (left: CGFloat, right: CGFloat) {
        let minBarW: CGFloat = 200
        let minLeft: CGFloat = 76
        let minRight: CGFloat = 14

        let baseLeft = settings.hasCustomLeftInset(for: bundleID)
            ? settings.leftInset(for: bundleID)
            : (detectedInsets.left ?? settings.titlebarLeftInset)
        let baseRight = settings.hasCustomRightInset(for: bundleID)
            ? settings.rightInset(for: bundleID)
            : (detectedInsets.right ?? settings.titlebarRightInset)

        let desiredLeft = max(minLeft, baseLeft)
        let desiredRight = max(minRight, baseRight)

        if w >= desiredLeft + desiredRight + minBarW {
            return (desiredLeft, desiredRight)
        }
        let availForInsets = max(0, w - minBarW)
        let totalDesired = desiredLeft + desiredRight
        guard totalDesired > 0 else { return (minLeft, minRight) }
        let ratio = availForInsets / totalDesired
        let left = min(w - minRight, max(minLeft, floor(desiredLeft * ratio)))
        let right = max(minRight, min(w - left, floor(availForInsets - left)))
        return (left, right)
    }

    private func computeBarAXFrame(windowFrame wf: CGRect, bundleID: String?) -> CGRect {
        let (leftClearance, rightClearance) = computeClearances(forWidth: wf.width, bundleID: bundleID)
        let barX = wf.origin.x + leftClearance
        let availableW = max(0, wf.width - leftClearance - rightClearance)
        let topOffset: CGFloat = (settings.barStyle == .floatingPill) ? 6 : 4
        return CGRect(x: barX, y: wf.origin.y + topOffset, width: availableW, height: barHeight)
    }

    private func syncPanelPositionOnly() {
        guard settings.isEnabled, panel.isVisible, AXWindowManager.hasAvailableScreens,
              let anchor = lastAnchorElement else { return }
        guard !readingFrame else { pendingFrame = true; return }
        readingFrame = true
        let generation = scanGeneration
        axManager.readFrame(anchor) { [weak self] frame in
            guard let self = self else { return }
            self.readingFrame = false
            defer {
                if self.pendingFrame {
                    self.pendingFrame = false
                    self.syncPanelPositionOnly()
                }
            }
            guard self.scanGeneration == generation, self.panel.isVisible, self.activeApp?.isActive == true,
                  let current = self.lastAnchorElement, CFEqual(current, anchor), let wf = frame else { return }
            self.lastAnchorFrame = wf
            let barAX = self.computeBarAXFrame(windowFrame: wf, bundleID: self.activeBundleID)
            if self.lastBarWidth > 0 && abs(barAX.width - self.lastBarWidth) > 1 {
                self.scheduleRefresh()
                return
            }
            self.panel.updatePositionOnly(cocoaFrame: AXWindowManager.axToCocoa(rect: barAX))
        }
    }

    private func refresh(force: Bool) {
        if !AXIsProcessTrusted() {
            deactivateOffice()
            updateStatusItemVisibility()
            startTrustPolling()
            return
        }
        guard AXWindowManager.hasAvailableScreens else {
            hidePanel()
            return
        }
        guard settings.isEnabled, !isTemporarilyHidden,
              let app = activeApp, let bid = activeBundleID,
              settings.isAppEnabled(bundleID: bid),
              OfficeAppTheme.all[bid] != nil, !app.isHidden else {
            hidePanel()
            return
        }

        guard app.isActive, !isTitlebarDragging else { return }
        guard !scanning else { pendingScan = true; return }
        scanning = true
        let generation = scanGeneration
        axManager.scan(app: app, avoid: settings.autoAvoidTitlebarButtons, cacheKey: detectedInsetsCacheKey) { [weak self] result in
            guard let self = self else { return }
            self.scanning = false
            defer {
                if self.pendingScan {
                    self.pendingScan = false
                    self.refresh(force: true)
                }
            }
            guard generation == self.scanGeneration, self.activeApp?.processIdentifier == app.processIdentifier,
                  !self.isTemporarilyHidden, !app.isHidden, !app.isTerminated else { return }
            guard let result = result else {
                self.detectedInsetsCacheKey = ""
                self.hidePanel()
                return
            }
            self.cachedScan = result
            if result.windows.isEmpty { self.panel.clearSnapshot() }
            let tabs = self.axManager.collectTabs(result, bundleID: bid, persistence: self.persistence)
            self.currentTabs = TabPresentation.arrange(tabs, grouping: self.settings.grouping)
            self.histories[bid, default: TabHistory()].observe(tabs, present: result.presentIDs,
                                                            recordFocus: self.batch == nil && !result.blocked)
            guard !result.blocked, let anchor = self.currentTabs.first(where: { $0.isActive }) else {
                self.hidePanel()
                self.lastAnchorFrame = nil
                self.lastAnchorElement = nil
                return
            }
            self.lastAnchorFrame = anchor.frame
            self.lastAnchorElement = anchor.element
            if !self.settings.autoAvoidTitlebarButtons {
                self.detectedInsets = (nil, nil)
                self.detectedInsetsCacheKey = ""
            } else if let insets = result.insets {
                self.detectedInsets = insets
                self.detectedInsetsCacheKey = result.insetKey
            }
            self.renderTabs(force: force)
        }
    }

    private func hidePanel() {
        panel.orderOut(nil)
        updateShortcuts()
    }

    private func renderTabs(force: Bool) {
        defer { updateShortcuts() }
        guard let bid = activeBundleID, let theme = OfficeAppTheme.all[bid],
              let wf = lastAnchorFrame, !isTemporarilyHidden else { return }
        let tabs = currentTabs
        let barAX = computeBarAXFrame(windowFrame: wf, bundleID: bid)
        guard barAX.width >= 200 else {
            hidePanel()
            return
        }
        lastBarWidth = barAX.width

        let cursorStart = TabBarContentView.cursorStart
        let dropdownW: CGFloat = (tabs.count >= 10) ? 34 : 26
        let availW = max(1, barAX.width - cursorStart - 22 - 22 - dropdownW - 8 - 10)
        let maxVisible = max(1, Int(floor(availW / settings.tabWidthMode.minWidth)))

        let resized = visibleCount != maxVisible
        visibleCount = maxVisible
        let activeIdx = tabs.firstIndex(where: { $0.isActive }) ?? 0
        let activeKey = tabs[activeIdx].stableKey
        var offset = scrollOffsetByApp[bid] ?? 0

        if resized || lastActiveKeyByApp[bid] != activeKey {
            lastActiveKeyByApp[bid] = activeKey
            if activeIdx < offset {
                offset = activeIdx
            } else if activeIdx >= offset + maxVisible {
                offset = activeIdx - maxVisible + 1
            }
        }
        offset = max(0, min(max(0, tabs.count - maxVisible), offset))
        scrollOffsetByApp[bid] = offset

        let sig = tabs.map { $0.snapshotSignature }.joined(separator: ";") +
            "|off=\(offset)|max=\(maxVisible)|rect=\(barAX)|style=\(settings.barStyle.rawValue)"
        if !force && sig == lastSnapshotSignature && panel.isVisible {
            return
        }
        lastSnapshotSignature = sig

        panel.update(
            cocoaFrame: AXWindowManager.axToCocoa(rect: barAX),
            theme: theme,
            tabs: tabs,
            recentDocs: persistence.getRecent(bundleID: bid),
            sessions: persistence.getSessions(),
            scrollOffset: offset,
            maxVisible: maxVisible,
            style: settings.barStyle,
            settings: settings
        )
    }

    // MARK: - TabBarPanelDelegate

    var previousTab: OfficeTabItem? {
        guard let bid = activeBundleID else { return nil }
        return histories[bid]?.previous(in: currentTabs)
    }

    var lastClosedPath: String? {
        guard let bid = activeBundleID, !reopening.contains(bid) else { return nil }
        return histories[bid]?.closed.first
    }

    func tabBarDidSelectPrevious() {
        if let tab = previousTab { tabBarDidSelectTab(tab) }
    }

    func tabBarDidReopen() {
        guard batch == nil, let bid = activeBundleID, let path = lastClosedPath else { return }
        reopening.insert(bid)
        updateShortcuts()
        axManager.openDocument(path: path, bundleID: bid) { [weak self] ok in
            guard let self = self else { return }
            self.reopening.remove(bid)
            self.histories[bid]?.forget(path)
            self.updateShortcuts()
            if !ok {
                let alert = NSAlert()
                alert.messageText = "无法重新打开文档"
                alert.informativeText = path
                alert.runModal()
            }
            self.syncFrontmostApp()
        }
    }

    func tabBarDidSelectTab(_ tab: OfficeTabItem) {
        guard let app = activeApp, let bid = activeBundleID else { return }
        guard batch == nil else { return }
        axManager.focusWindow(item: tab, app: app, bundleID: bid, syncFrame: settings.syncWindowFrame)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in self?.refresh(force: true) }
    }

    func tabBarDidCloseTab(_ tab: OfficeTabItem) {
        guard batch == nil else { return }
        axManager.closeWindow(tab.element)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in self?.refresh(force: true) }
    }

    func tabBarDidCloseTabs(_ tabs: [OfficeTabItem]) {
        startBatch(.close, tabs: tabs)
    }

    func tabBarDidSaveAllTabs() {
        startBatch(.save, tabs: currentTabs)
    }

    private func startBatch(_ action: BatchOperation.Action, tabs: [OfficeTabItem]) {
        guard batch == nil, let app = activeApp, !tabs.isEmpty else { return }
        batch = BatchOperation(action: action, tabs: tabs, app: app, ax: axManager) { [weak self] in
            self?.batch = nil
            self?.updateShortcuts()
            self?.scheduleRefresh()
        }
        updateShortcuts()
        batch?.start()
    }

    private func updateTabMetadata() {
        guard let snapshot = cachedScan, let bid = activeBundleID, panel.isVisible else {
            refresh(force: true)
            return
        }
        let tabs = axManager.collectTabs(snapshot, bundleID: bid, persistence: persistence)
        lastActiveKeyByApp[bid] = nil
        currentTabs = TabPresentation.arrange(tabs, grouping: settings.grouping)
        renderTabs(force: true)
    }

    func tabBarDidTogglePin(_ tab: OfficeTabItem) {
        guard batch == nil else { return }
        guard let bid = activeBundleID else { return }
        persistence.togglePin(bundleID: bid, key: tab.stableKey)
        updateTabMetadata()
    }

    func tabBarDidRequestAlias(_ tab: OfficeTabItem) { editLabel(tab, group: false) }
    func tabBarDidRequestGroup(_ tab: OfficeTabItem) { editLabel(tab, group: true) }

    private func editLabel(_ tab: OfficeTabItem, group: Bool) {
        guard let originBundleID = activeBundleID else { return }
        let originKey = tab.stableKey
        let alert = NSAlert()
        alert.messageText = group ? "设置标签分组" : "设置标签显示别名"
        alert.informativeText = group ? "相同名称的标签会排在一起。留空可移出分组。" : "仅修改标签栏显示名称，不会重命名原文件。留空可恢复默认标题。"
        alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.stringValue = (group ? tab.customGroup : persistence.getAlias(bundleID: originBundleID, key: originKey)) ?? ""
        input.placeholderString = group ? "输入分组名称" : tab.title
        alert.accessoryView = input
        alert.window.initialFirstResponder = input
        let originalApp = activeApp
        defer { originalApp?.activate(options: []) }
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            if group {
                persistence.setGroup(originBundleID, originKey, input.stringValue)
                settings.grouping = .custom
            } else {
                persistence.setAlias(bundleID: originBundleID, key: originKey, alias: input.stringValue)
            }
            updateTabMetadata()
        }
    }

    func tabBarDidSetColor(_ tab: OfficeTabItem, colorHex: String?) {
        guard let bid = activeBundleID else { return }
        persistence.setColorHex(bundleID: bid, key: tab.stableKey, hex: colorHex)
        updateTabMetadata()
    }

    func tabBarDidReorder(fromKey: String, toKey: String) -> Bool {
        guard let bid = activeBundleID else { return false }
        guard currentTabs.first(where: { $0.stableKey == fromKey })?.group ==
              currentTabs.first(where: { $0.stableKey == toKey })?.group else { return false }
        let changed = axManager.reorderTab(bundleID: bid, fromKey: fromKey, toKey: toKey, persistence: persistence)
        if changed { updateTabMetadata() }
        return changed
    }

    func tabBarDidRequestNewDocument() {
        guard let app = activeApp else { return }
        axManager.sendCmdN(to: app)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.refresh(force: true) }
    }

    func tabBarDidOpenRecent(_ path: String) {
        guard let bid = activeBundleID else { return }
        axManager.openDocument(path: path, bundleID: bid)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.refresh(force: true) }
    }

    func tabBarDidRequestSaveSession() {
        guard let bid = activeBundleID else { return }
        let docs = currentTabs.compactMap { tab in
            tab.documentPath.map { SessionDoc(bundleID: bid, path: $0, title: tab.title) }
        }
        let omitted = currentTabs.count - docs.count
        guard !docs.isEmpty else {
            let warning = NSAlert()
            warning.messageText = "没有可恢复的本地文件，请先保存文档。"
            warning.runModal()
            return
        }

        let alert = NSAlert()
        alert.messageText = "保存当前工作区会话"
        alert.informativeText = "将保存当前 \(docs.count) 个文档，以便日后一键重新打开。" + (omitted > 0 ? "另有 \(omitted) 个文档无本地路径，将跳过。" : "")
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm"
        input.stringValue = "工作区 \(df.string(from: Date()))"
        alert.accessoryView = input
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            let name = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            persistence.addSession(TabSession(id: UUID(), name: name.isEmpty ? "未命名工作区" : name, createdAt: Date(), docs: docs))
            refresh(force: true)
        }
    }

    func tabBarDidRequestRestoreSession(_ session: TabSession) {
        let group = DispatchGroup()
        var failures: [String] = []
        var opened = Set<String>()
        for doc in session.docs {
            guard let path = doc.path else { failures.append(doc.title); continue }
            guard opened.insert(path).inserted else { continue }
            group.enter()
            axManager.openDocument(path: path, bundleID: doc.bundleID) { success in
                if !success { failures.append(doc.title) }
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            self?.refresh(force: true)
            guard !failures.isEmpty else { return }
            let alert = NSAlert()
            alert.messageText = "有 \(failures.count) 个文档缺失或无法打开"
            alert.informativeText = failures.joined(separator: "\n")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    func tabBarDidRequestQuickSearch() {
        guard let bid = activeBundleID, batch == nil else { return }
        let panel = quickSearch ?? QuickSearchPanel()
        quickSearch = panel
        panel.onCancel = { [weak self] in self?.activeApp?.activate(options: []) }
        panel.onSelectTab = { [weak self] target, tab in
            guard let self = self,
                  let app = NSRunningApplication.runningApplications(withBundleIdentifier: target).first,
                  self.axManager.containsWindow(tab.element, in: AXUIElementCreateApplication(app.processIdentifier)) == true else {
                NSSound.beep()
                return
            }
            self.axManager.focusWindow(item: tab, app: app, bundleID: target, syncFrame: self.settings.syncWindowFrame)
        }
        panel.onSelectRecent = { [weak self] target, path in
            self?.axManager.openDocument(path: path, bundleID: target) { ok in
                if !ok { NSSound.beep() }
            }
        }
        let token = panel.show(bundleID: bid, tabs: currentTabs, recentDocs: persistence.getRecent(bundleID: bid),
                               relativeTo: lastAnchorFrame)
        for other in OfficeAppTheme.all.keys.sorted() where other != bid && settings.isAppEnabled(bundleID: other) {
            let recent = persistence.getRecent(bundleID: other)
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: other).first else {
                panel.append(bundleID: other, tabs: [], recentDocs: recent, generation: token)
                continue
            }
            // Read only when the user opens search. Do not attach background observers or change recent order.
            searchReader.scan(app: app, avoid: false, cacheKey: "") { [weak self, weak panel] scan in
                guard let self = self, let panel = panel, panel.isVisible else { return }
                let tabs = (scan?.windows ?? []).map { row in
                    let key = row.baseKey
                    return OfficeTabItem(id: row.wid, stableKey: key, element: row.element, title: row.title,
                        displayTitle: self.persistence.getAlias(bundleID: other, key: key) ?? row.title,
                        customGroup: self.persistence.group(other, key), isActive: false, isMinimized: row.isMinimized,
                        isFullScreen: row.isFullScreen, isPinned: self.persistence.isPinned(bundleID: other, key: key),
                        isEdited: row.isEdited, customColorHex: nil, frame: row.frame, documentPath: row.docPath)
                }
                panel.append(bundleID: other, tabs: TabPresentation.arrange(tabs, grouping: .none),
                             recentDocs: recent, generation: token)
            }
        }
    }

    func tabBarDidRequestOpenSettings() {
        let ctrl = settingsController ?? {
            let c = SettingsWindowController()
            c.onClose = { [weak self] in self?.settingsController = nil }
            settingsController = c
            return c
        }()
        ctrl.show()
    }

    func tabBarDidScroll(delta: Int) {
        guard let bid = activeBundleID else { return }
        let cur = scrollOffsetByApp[bid] ?? 0
        let next = max(0, min(max(0, currentTabs.count - visibleCount), cur + delta))
        if next != cur {
            scrollOffsetByApp[bid] = next
            renderTabs(force: true)
        }
    }

    func tabBarDidChangeStyle(_ style: BarStyle) { settings.barStyle = style }

    func tabBarDidResizeEdge(isLeft: Bool, deltaX: CGFloat, commit: Bool) {
        guard let bid = activeBundleID, let wf = lastAnchorFrame else { return }
        let (curLeft, curRight) = computeClearances(forWidth: wf.width, bundleID: bid)
        if isLeft {
            let nextLeft = max(76, min(max(76, wf.width - curRight - 200), curLeft + deltaX))
            settings.setLeftInset(nextLeft, for: bid, notify: commit)
        } else {
            let nextRight = max(14, min(max(14, wf.width - curLeft - 200), curRight - deltaX))
            settings.setRightInset(nextRight, for: bid, notify: commit)
        }
        if !commit { renderTabs(force: true) }
    }
}
