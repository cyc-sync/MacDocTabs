import Cocoa
import ApplicationServices
import Carbon

final class AppDelegate: NSObject, NSApplicationDelegate, TabBarPanelDelegate {
    private let axManager = AXWindowManager()
    private let panel = TabBarPanel()
    private let quickSearch = QuickSearchPanel()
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
    private let trafficLightClearance: CGFloat = 78

    private var activeApp: NSRunningApplication?
    private var activeBundleID: String?
    private var currentTabs: [OfficeTabItem] = []
    private var lastAnchorElement: AXUIElement?
    private var lastAnchorFrame: CGRect?
    private var detectedInsets: (left: CGFloat?, right: CGFloat?) = (nil, nil)
    private var lastBarWidth: CGFloat = 0
    private var lastSnapshotSignature: String = ""
    private var scrollOffsetByApp: [String: Int] = [:]
    private var lastActiveKeyByApp: [String: String] = [:]

    private var isTitlebarDragging = false
    private var dragMonitor: Any?
    private var fallbackTimer: Timer?
    private var trustPollTimer: Timer?
    private var debounceWorkItem: DispatchWorkItem?
    private var hotkeyTap: CFMachPort?
    private var hotkeyRunLoopSource: CFRunLoopSource?

    private let numberKeyCodes: [Int64] = [
        Int64(kVK_ANSI_1), Int64(kVK_ANSI_2), Int64(kVK_ANSI_3),
        Int64(kVK_ANSI_4), Int64(kVK_ANSI_5), Int64(kVK_ANSI_6),
        Int64(kVK_ANSI_7), Int64(kVK_ANSI_8), Int64(kVK_ANSI_9),
    ]

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        panel.tabDelegate = self
        settings.onChange = { [weak self] in
            self?.lastSnapshotSignature = ""
            self?.updateStatusItemVisibility()
            self?.refresh(force: true)
        }
        quickSearch.onSelectTab = { [weak self] tab in
            self?.tabBarDidSelectTab(tab)
        }
        quickSearch.onSelectRecent = { [weak self] path in
            self?.tabBarDidOpenRecent(path)
        }

        updateStatusItemVisibility()
        setupWorkspaceObservers()
        checkAccessibilityAndStart()

        if settings.menuBarIconMode == .hidden && !isAnyOfficeAppRunning() {
            showSettings()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        persistence.saveNow()
        deactivateOffice()
        trustPollTimer?.invalidate()
    }

    // MARK: - Main Menu (key equivalents for accessory app)

    // Accessory / LSUIElement apps have no visible menu bar, but AppKit still
    // dispatches key equivalents (Cmd+Q / Cmd+W) through NSApp.mainMenu.
    // Without a main menu those shortcuts are dead while our own window is key.
    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "关于 MacDocTabs",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        let hideItem = appMenu.addItem(
            withTitle: "隐藏 MacDocTabs",
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        )
        hideItem.keyEquivalentModifierMask = [.command]
        let hideOthersItem = appMenu.addItem(
            withTitle: "隐藏其他",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthersItem.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(
            withTitle: "全部显示",
            action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "退出 MacDocTabs",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu

        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(
            withTitle: "关闭窗口",
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        )
        windowMenuItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    // MARK: - Status Menu

    private func isAnyOfficeAppRunning() -> Bool {
        return NSWorkspace.shared.runningApplications.contains { app in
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
            case .hidden:
                shouldShow = false
            case .whenOfficeRunning:
                shouldShow = isAnyOfficeAppRunning()
            case .always:
                shouldShow = true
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
        let statusMI = NSMenuItem(title: "MacDocTabs 运行中", action: nil, keyEquivalent: "")
        statusMI.isEnabled = false
        statusMenuItem = statusMI
        menu.addItem(statusMI)

        menu.addItem(.separator())

        let enabledMI = NSMenuItem(title: "启用标签栏", action: #selector(toggleEnabled), keyEquivalent: "")
        enabledMI.target = self
        enabledMenuItem = enabledMI
        menu.addItem(enabledMI)

        let tempHideMI = NSMenuItem(title: "暂时隐藏标签栏 (⌘H)", action: #selector(toggleTempHide), keyEquivalent: "")
        tempHideMI.target = self
        tempHideMenuItem = tempHideMI
        menu.addItem(tempHideMI)

        let perAppMenu = NSMenu()
        let excelMI = NSMenuItem(title: "Microsoft Excel", action: #selector(togglePerApp(_:)), keyEquivalent: "")
        excelMI.target = self
        excelMI.representedObject = "com.microsoft.Excel"
        excelEnabledItem = excelMI
        perAppMenu.addItem(excelMI)

        let wordMI = NSMenuItem(title: "Microsoft Word", action: #selector(togglePerApp(_:)), keyEquivalent: "")
        wordMI.target = self
        wordMI.representedObject = "com.microsoft.Word"
        wordEnabledItem = wordMI
        perAppMenu.addItem(wordMI)

        let pptMI = NSMenuItem(title: "Microsoft PowerPoint", action: #selector(togglePerApp(_:)), keyEquivalent: "")
        pptMI.target = self
        pptMI.representedObject = "com.microsoft.Powerpoint"
        pptEnabledItem = pptMI
        perAppMenu.addItem(pptMI)

        let perAppRoot = NSMenuItem(title: "按应用启用", action: nil, keyEquivalent: "")
        perAppRoot.submenu = perAppMenu
        menu.addItem(perAppRoot)

        let syncMI = NSMenuItem(title: "切换标签时同步窗口大小", action: #selector(toggleSyncFrame), keyEquivalent: "")
        syncMI.target = self
        syncFrameMenuItem = syncMI
        menu.addItem(syncMI)

        menu.addItem(.separator())

        let overlayMI = NSMenuItem(title: "样式：标题栏嵌入", action: #selector(selectOverlayStyle), keyEquivalent: "")
        overlayMI.target = self
        overlayStyleMenuItem = overlayMI
        menu.addItem(overlayMI)

        let pillMI = NSMenuItem(title: "样式：悬浮胶囊", action: #selector(selectPillStyle), keyEquivalent: "")
        pillMI.target = self
        pillStyleMenuItem = pillMI
        menu.addItem(pillMI)

        menu.addItem(.separator())

        let searchItem = NSMenuItem(title: "快速搜索标签…", action: #selector(openQuickSearch), keyEquivalent: "")
        searchItem.target = self
        menu.addItem(searchItem)

        let prefsItem = NSMenuItem(title: "偏好设置…", action: #selector(openSettings), keyEquivalent: ",")
        prefsItem.target = self
        menu.addItem(prefsItem)

        menu.addItem(.separator())

        let accessMI = NSMenuItem(title: "打开辅助功能设置…", action: #selector(openAccessibilitySettings), keyEquivalent: "")
        accessMI.target = self
        accessibilityMenuItem = accessMI
        menu.addItem(accessMI)

        let hideIconItem = NSMenuItem(title: "隐藏菜单栏图标", action: #selector(hideMenuBarIcon), keyEquivalent: "")
        hideIconItem.target = self
        menu.addItem(hideIconItem)

        let quitItem = NSMenuItem(title: "退出 MacDocTabs", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        updateMenuStates()
    }

    private func updateMenuStates() {
        guard statusItem != nil else { return }
        let trusted = AXIsProcessTrusted()
        statusMenuItem?.title = trusted ? "MacDocTabs 运行中" : "等待辅助功能权限…"
        accessibilityMenuItem?.isHidden = trusted
        enabledMenuItem?.state = settings.isEnabled ? .on : .off
        tempHideMenuItem?.title = isTemporarilyHidden ? "恢复显示标签栏 (⌘H)" : "暂时隐藏标签栏 (⌘H)"
        excelEnabledItem?.state = settings.isAppEnabled(bundleID: "com.microsoft.Excel") ? .on : .off
        wordEnabledItem?.state = settings.isAppEnabled(bundleID: "com.microsoft.Word") ? .on : .off
        pptEnabledItem?.state = settings.isAppEnabled(bundleID: "com.microsoft.Powerpoint") ? .on : .off
        syncFrameMenuItem?.state = settings.syncWindowFrame ? .on : .off
        overlayStyleMenuItem?.state = (settings.barStyle == .titlebarOverlay) ? .on : .off
        pillStyleMenuItem?.state = (settings.barStyle == .floatingPill) ? .on : .off
    }

    @objc private func hideMenuBarIcon() {
        settings.menuBarIconMode = .hidden
    }

    @objc private func toggleEnabled() {
        settings.isEnabled.toggle()
        if !settings.isEnabled {
            panel.orderOut(nil)
        }
    }

    @objc private func toggleTempHide() {
        isTemporarilyHidden.toggle()
        updateMenuStates()
        if isTemporarilyHidden {
            panel.orderOut(nil)
        } else {
            refresh(force: true)
        }
    }

    @objc private func togglePerApp(_ sender: NSMenuItem) {
        guard let bid = sender.representedObject as? String else { return }
        settings.setAppEnabled(!settings.isAppEnabled(bundleID: bid), bundleID: bid)
    }

    @objc private func toggleSyncFrame() {
        settings.syncWindowFrame.toggle()
    }

    @objc private func selectOverlayStyle() {
        settings.barStyle = .titlebarOverlay
    }

    @objc private func selectPillStyle() {
        settings.barStyle = .floatingPill
    }

    @objc private func openQuickSearch() {
        tabBarDidRequestQuickSearch()
    }

    private func showSettings() {
        if settingsController == nil {
            let controller = SettingsWindowController()
            if let win = controller.window {
                NotificationCenter.default.addObserver(
                    self,
                    selector: #selector(onSettingsWindowWillClose(_:)),
                    name: NSWindow.willCloseNotification,
                    object: win
                )
            }
            settingsController = controller
        }
        settingsController?.show()
    }

    @objc private func onSettingsWindowWillClose(_ note: Notification) {
        guard settings.autoQuitWhenOfficeExits, !isAnyOfficeAppRunning() else { return }
        scheduleAutoQuitIfNeeded()
    }

    @objc private func openSettings() {
        showSettings()
    }

    @objc private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    // MARK: - Accessibility Trust

    private func checkAccessibilityAndStart() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(opts)
        updateMenuStates()

        if trusted {
            syncFrontmostApp()
        } else {
            trustPollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] t in
                guard let self = self else { return }
                if AXIsProcessTrusted() {
                    t.invalidate()
                    self.trustPollTimer = nil
                    self.updateStatusItemVisibility()
                    self.settingsController?.refreshAccessibilityStatus()
                    self.syncFrontmostApp()
                }
            }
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
        if quickSearch.isVisible || NSApp.isActive {
            return
        }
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
              OfficeAppTheme.all[bid] != nil,
              settings.autoQuitWhenOfficeExits else {
            return
        }
        scheduleAutoQuitIfNeeded()
    }

    private func scheduleAutoQuitIfNeeded() {
        autoQuitWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            if self.settings.autoQuitWhenOfficeExits
                && !self.isAnyOfficeAppRunning()
                && !(self.settingsController?.window?.isVisible ?? false) {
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
            return
        }
        guard OfficeAppTheme.all[bid] != nil else {
            deactivateOffice()
            return
        }
        activateOffice(app: app, bundleID: bid)
    }

    private func activateOffice(app: NSRunningApplication, bundleID: String) {
        activeApp = app
        activeBundleID = bundleID
        lastSnapshotSignature = ""

        axManager.attachObserver(pid: app.processIdentifier) { [weak self] in
            self?.scheduleRefresh()
        }
        startDragMonitor()
        startHotkeyTap()

        fallbackTimer?.invalidate()
        fallbackTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.refresh(force: false)
        }

        refresh(force: true)
    }

    private func deactivateOffice() {
        activeApp = nil
        activeBundleID = nil
        currentTabs = []
        lastAnchorElement = nil
        lastAnchorFrame = nil
        lastSnapshotSignature = ""
        isTitlebarDragging = false

        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        axManager.detachObserver()
        stopDragMonitor()
        stopHotkeyTap()
        fallbackTimer?.invalidate()
        fallbackTimer = nil

        panel.orderOut(nil)
    }

    private func scheduleRefresh() {
        debounceWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.refresh(force: false)
        }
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
                if self.isTitlebarDragging {
                    self.syncPanelPositionOnly()
                }
            case .leftMouseUp:
                if self.isTitlebarDragging {
                    self.isTitlebarDragging = false
                    self.scheduleRefresh()
                }
            default:
                break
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

    private func startHotkeyTap() {
        guard hotkeyTap == nil else { return }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon -> Unmanaged<CGEvent>? in
                guard let refcon = refcon else { return Unmanaged.passUnretained(event) }
                let delegate = Unmanaged<AppDelegate>.fromOpaque(refcon).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let tap = delegate.hotkeyTap {
                        CGEvent.tapEnable(tap: tap, enable: true)
                    }
                    return Unmanaged.passUnretained(event)
                }
                guard type == .keyDown else {
                    return Unmanaged.passUnretained(event)
                }
                if delegate.handleHotkeyEvent(event) {
                    return nil
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: refcon
        ) else {
            return
        }

        hotkeyTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        hotkeyRunLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func stopHotkeyTap() {
        if let tap = hotkeyTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let src = hotkeyRunLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
            }
        }
        hotkeyTap = nil
        hotkeyRunLoopSource = nil
    }

    private func handleHotkeyEvent(_ event: CGEvent) -> Bool {
        guard settings.isEnabled, activeApp != nil,
              let bid = activeBundleID, settings.isAppEnabled(bundleID: bid),
              // Only intercept when the active Office app is actually frontmost;
              // otherwise shortcuts leak into our own settings / search windows.
              NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bid else { return false }
        let flags = event.flags
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)

        let hasCtrl = flags.contains(.maskControl)
        let hasAlt = flags.contains(.maskAlternate)
        let hasCmd = flags.contains(.maskCommand)
        let hasShift = flags.contains(.maskShift)

        // Cmd+H Hide / Restore TabBar
        if settings.enableHideShortcut && hasCmd && !hasCtrl && !hasAlt && !hasShift && keyCode == Int64(kVK_ANSI_H) {
            if isTemporarilyHidden || !currentTabs.isEmpty {
                DispatchQueue.main.async { [weak self] in
                    self?.toggleTempHide()
                }
                return true
            }
        }

        guard !currentTabs.isEmpty else { return false }

        // Ctrl+Tab / Ctrl+Shift+Tab
        if hasCtrl && !hasCmd && !hasAlt && keyCode == Int64(kVK_Tab) {
            DispatchQueue.main.async { [weak self] in
                self?.switchByOffset(hasShift ? -1 : 1)
            }
            return true
        }

        // Ctrl+K Quick Search
        if settings.enableQuickSearchShortcut && hasCtrl && !hasCmd && !hasAlt && !hasShift && keyCode == Int64(kVK_ANSI_K) {
            DispatchQueue.main.async { [weak self] in
                self?.tabBarDidRequestQuickSearch()
            }
            return true
        }

        // Configurable 1..9 shortcut
        let matchModifier: Bool
        switch settings.numberShortcutModifier {
        case .control:
            matchModifier = hasCtrl && !hasAlt && !hasCmd && !hasShift
        case .controlOption:
            matchModifier = hasCtrl && hasAlt && !hasCmd && !hasShift
        case .commandOption:
            matchModifier = !hasCtrl && hasAlt && hasCmd && !hasShift
        case .disabled:
            matchModifier = false
        }

        if matchModifier, let idx = numberKeyCodes.firstIndex(of: keyCode) {
            DispatchQueue.main.async { [weak self] in
                self?.switchToIndex(idx)
            }
            return true
        }

        return false
    }

    private func switchByOffset(_ delta: Int) {
        guard currentTabs.count > 1 else { return }
        let activeIdx = currentTabs.firstIndex(where: { $0.isActive }) ?? 0
        let nextIdx = (activeIdx + delta + currentTabs.count) % currentTabs.count
        tabBarDidSelectTab(currentTabs[nextIdx])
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

        let baseLeft: CGFloat
        if settings.hasCustomLeftInset(for: bundleID) {
            baseLeft = settings.leftInset(for: bundleID)
        } else {
            baseLeft = detectedInsets.left ?? settings.titlebarLeftInset
        }

        let baseRight: CGFloat
        if settings.hasCustomRightInset(for: bundleID) {
            baseRight = settings.rightInset(for: bundleID)
        } else {
            baseRight = detectedInsets.right ?? settings.titlebarRightInset
        }

        let desiredLeft = max(minLeft, baseLeft)
        let desiredRight = max(minRight, baseRight)

        if w >= desiredLeft + desiredRight + minBarW {
            return (desiredLeft, desiredRight)
        }
        let availForInsets = max(0, w - minBarW)
        let totalDesired = desiredLeft + desiredRight
        if totalDesired <= 0 {
            return (minLeft, minRight)
        }
        let ratio = availForInsets / totalDesired
        let left = max(minLeft, floor(desiredLeft * ratio))
        let right = max(minRight, floor(availForInsets - left))
        return (left, right)
    }

    private func computeBarAXFrame(windowFrame wf: CGRect, bundleID: String?) -> CGRect {
        let (leftClearance, rightClearance) = computeClearances(forWidth: wf.width, bundleID: bundleID)
        let barX = wf.origin.x + leftClearance
        let barW = max(180, wf.width - leftClearance - rightClearance)
        let topOffset: CGFloat = (settings.barStyle == .floatingPill) ? 6 : 4
        let barY = wf.origin.y + topOffset
        return CGRect(x: barX, y: barY, width: barW, height: barHeight)
    }

    private func syncPanelPositionOnly() {
        guard settings.isEnabled, panel.isVisible, let anchor = lastAnchorElement,
              let wf = axManager.getFrame(anchor) else { return }

        lastAnchorFrame = wf
        let (leftClearance, rightClearance) = computeClearances(forWidth: wf.width, bundleID: activeBundleID)
        let targetW = max(180, wf.width - leftClearance - rightClearance)
        if lastBarWidth > 0 && abs(targetW - lastBarWidth) > 1 {
            refresh(force: true)
            return
        }
        let barAX = computeBarAXFrame(windowFrame: wf, bundleID: activeBundleID)
        panel.updatePositionOnly(cocoaFrame: AXWindowManager.axToCocoa(rect: barAX))
    }

    private func refresh(force: Bool) {
        guard settings.isEnabled, !isTemporarilyHidden, AXIsProcessTrusted(),
              let app = activeApp, let bid = activeBundleID,
              settings.isAppEnabled(bundleID: bid),
              let theme = OfficeAppTheme.all[bid], !app.isHidden else {
            panel.orderOut(nil)
            return
        }

        let (tabs, focusedWin) = axManager.collectTabs(for: app, bundleID: bid, persistence: persistence)
        currentTabs = tabs
        guard !tabs.isEmpty else {
            panel.orderOut(nil)
            return
        }

        // Pick a non-minimized anchor window for positioning the bar
        let activeTab = tabs.first(where: { $0.isActive && !$0.isMinimized })
        let fallbackTab = tabs.first(where: { !$0.isMinimized })
        guard let anchorTab = activeTab ?? fallbackTab else {
            panel.orderOut(nil)
            return
        }

        let anchor: AXUIElement
        if let fw = focusedWin, axManager.isValidOfficeWindow(fw), !anchorTab.isMinimized {
            anchor = fw
        } else {
            anchor = anchorTab.element
        }
        lastAnchorElement = anchor

        // Hide when fullscreen or when a modal Save/Open sheet or dialog is open
        if anchorTab.isFullScreen || axManager.hasModalSheetOrDialog(app: app, anchorWindow: anchor) {
            panel.orderOut(nil)
            return
        }

        guard let wf = axManager.getFrame(anchor) else {
            panel.orderOut(nil)
            return
        }
        lastAnchorFrame = wf
        if settings.autoAvoidTitlebarButtons {
            detectedInsets = axManager.detectTitlebarSafeInsets(for: anchor, windowFrame: wf)
        } else {
            detectedInsets = (nil, nil)
        }

        let barAX = computeBarAXFrame(windowFrame: wf, bundleID: bid)
        lastBarWidth = barAX.width

        // Overflow scroll calculation
        let cursorStart: CGFloat = 8 + 20 + 6
        let dropdownW: CGFloat = (tabs.count >= 10) ? 34 : 26
        let availW = max(100, barAX.width - cursorStart - 22 - 22 - dropdownW - 8 - 10)
        let minTabW = settings.tabWidthMode.minWidth
        let maxVisible = max(1, Int(floor(availW / minTabW)))

        let activeIdx = tabs.firstIndex(where: { $0.isActive }) ?? 0
        let activeKey = tabs[activeIdx].stableKey
        var offset = scrollOffsetByApp[bid] ?? 0

        if lastActiveKeyByApp[bid] != activeKey {
            lastActiveKeyByApp[bid] = activeKey
            if activeIdx < offset {
                offset = activeIdx
            } else if activeIdx >= offset + maxVisible {
                offset = activeIdx - maxVisible + 1
            }
        }
        let maxOffset = max(0, tabs.count - maxVisible)
        offset = max(0, min(maxOffset, offset))
        scrollOffsetByApp[bid] = offset

        let sig = tabs.map { $0.snapshotSignature }.joined(separator: ";") +
            "|off=\(offset)|max=\(maxVisible)|rect=\(barAX)|style=\(settings.barStyle.rawValue)"
        if !force && sig == lastSnapshotSignature && panel.isVisible {
            return
        }
        lastSnapshotSignature = sig

        let cocoaFrame = AXWindowManager.axToCocoa(rect: barAX)
        panel.update(
            cocoaFrame: cocoaFrame,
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

    func tabBarDidSelectTab(_ tab: OfficeTabItem) {
        guard let app = activeApp, let bid = activeBundleID else { return }
        axManager.focusWindow(
            item: tab,
            app: app,
            bundleID: bid,
            syncFrame: settings.syncWindowFrame
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            self?.refresh(force: true)
        }
    }

    func tabBarDidCloseTab(_ tab: OfficeTabItem) {
        axManager.closeWindow(tab.element)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            self?.refresh(force: true)
        }
    }

    func tabBarDidCloseTabs(_ tabs: [OfficeTabItem]) {
        for t in tabs {
            axManager.closeWindow(t.element)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.refresh(force: true)
        }
    }

    func tabBarDidSaveAllTabs() {
        guard let app = activeApp else { return }
        axManager.saveAllWindows(tabs: currentTabs, app: app)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.refresh(force: true)
        }
    }

    func tabBarDidTogglePin(_ tab: OfficeTabItem) {
        guard let bid = activeBundleID else { return }
        persistence.togglePin(bundleID: bid, key: tab.stableKey)
        refresh(force: true)
    }

    func tabBarDidSetAlias(_ tab: OfficeTabItem, alias: String?) {
        guard let bid = activeBundleID else { return }
        persistence.setAlias(bundleID: bid, key: tab.stableKey, alias: alias)
        refresh(force: true)
    }

    func tabBarDidSetColor(_ tab: OfficeTabItem, colorHex: String?) {
        guard let bid = activeBundleID else { return }
        persistence.setColorHex(bundleID: bid, key: tab.stableKey, hex: colorHex)
        refresh(force: true)
    }

    func tabBarDidReorder(fromKey: String, toKey: String) -> Bool {
        guard let bid = activeBundleID else { return false }
        let changed = axManager.reorderTab(bundleID: bid, fromKey: fromKey, toKey: toKey, persistence: persistence)
        if changed {
            refresh(force: true)
        }
        return changed
    }

    func tabBarDidRequestNewDocument() {
        guard let app = activeApp else { return }
        axManager.sendCmdN(to: app)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.refresh(force: true)
        }
    }

    func tabBarDidOpenRecent(_ path: String) {
        guard let bid = activeBundleID else { return }
        axManager.openDocument(path: path, bundleID: bid)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.refresh(force: true)
        }
    }

    func tabBarDidRequestSaveSession() {
        guard let bid = activeBundleID else { return }
        let docs = currentTabs.map { SessionDoc(bundleID: bid, path: $0.documentPath, title: $0.title) }
        guard !docs.isEmpty else { return }

        let alert = NSAlert()
        alert.messageText = "保存当前工作区会话"
        alert.informativeText = "将保存当前 \(docs.count) 个文档，以便日后一键重新打开。"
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
            let session = TabSession(id: UUID(), name: name.isEmpty ? "未命名工作区" : name, createdAt: Date(), docs: docs)
            persistence.addSession(session)
            refresh(force: true)
        }
    }

    func tabBarDidRequestRestoreSession(_ session: TabSession) {
        for doc in session.docs {
            if let path = doc.path {
                axManager.openDocument(path: path, bundleID: doc.bundleID)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.refresh(force: true)
        }
    }

    func tabBarDidRequestQuickSearch() {
        guard let bid = activeBundleID else { return }
        quickSearch.show(tabs: currentTabs, recentDocs: persistence.getRecent(bundleID: bid), relativeTo: lastAnchorFrame)
    }

    func tabBarDidRequestOpenSettings() {
        showSettings()
    }

    func tabBarDidScroll(delta: Int) {
        guard let bid = activeBundleID else { return }
        let cur = scrollOffsetByApp[bid] ?? 0
        let next = max(0, min(max(0, currentTabs.count - 1), cur + delta))
        if next != cur {
            scrollOffsetByApp[bid] = next
            refresh(force: true)
        }
    }

    func tabBarDidChangeStyle(_ style: BarStyle) {
        settings.barStyle = style
    }

    func tabBarDidResizeEdge(isLeft: Bool, deltaX: CGFloat, commit: Bool) {
        guard let bid = activeBundleID, let wf = lastAnchorFrame else { return }
        let (curLeft, curRight) = computeClearances(forWidth: wf.width, bundleID: bid)
        if isLeft {
            let maxLeft = max(76, wf.width - curRight - 200)
            let nextLeft = max(76, min(maxLeft, curLeft + deltaX))
            settings.setLeftInset(nextLeft, for: bid, notify: commit)
        } else {
            let maxRight = max(14, wf.width - curLeft - 200)
            let nextRight = max(14, min(maxRight, curRight - deltaX))
            settings.setRightInset(nextRight, for: bid, notify: commit)
        }
        if !commit {
            refresh(force: true)
        }
    }
}
