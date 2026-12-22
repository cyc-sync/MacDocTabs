import Cocoa
import ApplicationServices
import Carbon

final class AppDelegate: NSObject, NSApplicationDelegate, TabBarPanelDelegate {
    private let axManager = AXWindowManager()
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
            self?.detectedInsetsCacheKey = ""
            self?.updateStatusItemVisibility()
            self?.refresh(force: true)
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
        tempHideMenuItem = addStatusItem(to: menu, title: "暂时隐藏标签栏 (⌘H)", action: #selector(toggleTempHide))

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
        tempHideMenuItem?.title = isTemporarilyHidden ? "恢复显示标签栏 (⌘H)" : "暂时隐藏标签栏 (⌘H)"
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
        if !settings.isEnabled { panel.orderOut(nil) }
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
              OfficeAppTheme.all[bid] != nil,
              settings.autoQuitWhenOfficeExits else {
            return
        }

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
        if bid == Bundle.main.bundleIdentifier { return }
        guard OfficeAppTheme.all[bid] != nil else {
            deactivateOffice()
            return
        }
        activateOffice(app: app, bundleID: bid)
    }

    private func activateOffice(app: NSRunningApplication, bundleID: String) {
        if activeBundleID != bundleID {
            axManager.cancelSaveAll()
        }
        activeApp = app
        activeBundleID = bundleID
        lastSnapshotSignature = ""
        detectedInsetsCacheKey = ""

        axManager.attachObserver(pid: app.processIdentifier) { [weak self] in
            self?.scheduleRefresh()
        }
        startDragMonitor()
        startHotkeyTap()

        fallbackTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.refresh(force: false)
        }
        timer.tolerance = 0.5
        fallbackTimer = timer

        refresh(force: true)
    }

    private func deactivateOffice() {
        axManager.cancelSaveAll()
        activeApp = nil
        activeBundleID = nil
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
        stopHotkeyTap()
        fallbackTimer?.invalidate()
        fallbackTimer = nil

        panel.orderOut(nil)
    }

    private func scheduleRefresh() {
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
                    if let tap = delegate.hotkeyTap { CGEvent.tapEnable(tap: tap, enable: true) }
                    return Unmanaged.passUnretained(event)
                }
                guard type == .keyDown else { return Unmanaged.passUnretained(event) }
                return delegate.handleHotkeyEvent(event) ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: refcon
        ) else {
            NSLog("MacDocTabs: CGEvent.tapCreate failed; global shortcuts disabled.")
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
            CFMachPortInvalidate(tap)
        }
        hotkeyTap = nil
        hotkeyRunLoopSource = nil
    }

    private func handleHotkeyEvent(_ event: CGEvent) -> Bool {
        guard settings.isEnabled, activeApp != nil,
              let bid = activeBundleID, settings.isAppEnabled(bundleID: bid),
              NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bid else { return false }
        let flags = event.flags
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)

        let hasCtrl = flags.contains(.maskControl)
        let hasAlt = flags.contains(.maskAlternate)
        let hasCmd = flags.contains(.maskCommand)
        let hasShift = flags.contains(.maskShift)

        if settings.enableHideShortcut && hasCmd && !hasCtrl && !hasAlt && !hasShift && keyCode == Int64(kVK_ANSI_H) {
            if isTemporarilyHidden || !currentTabs.isEmpty {
                DispatchQueue.main.async { [weak self] in self?.toggleTempHide() }
                return true
            }
        }

        guard !currentTabs.isEmpty else { return false }

        if hasCtrl && !hasCmd && !hasAlt && keyCode == Int64(kVK_Tab) {
            DispatchQueue.main.async { [weak self] in self?.switchByOffset(hasShift ? -1 : 1) }
            return true
        }

        if settings.enableQuickSearchShortcut && hasCtrl && !hasCmd && !hasAlt && !hasShift && keyCode == Int64(kVK_ANSI_K) {
            DispatchQueue.main.async { [weak self] in self?.tabBarDidRequestQuickSearch() }
            return true
        }

        let matchModifier: Bool
        switch settings.numberShortcutModifier {
        case .control: matchModifier = hasCtrl && !hasAlt && !hasCmd && !hasShift
        case .controlOption: matchModifier = hasCtrl && hasAlt && !hasCmd && !hasShift
        case .commandOption: matchModifier = !hasCtrl && hasAlt && hasCmd && !hasShift
        case .disabled: matchModifier = false
        }

        if matchModifier, let idx = numberKeyCodes.firstIndex(of: keyCode) {
            DispatchQueue.main.async { [weak self] in self?.switchToIndex(idx) }
            return true
        }

        return false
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
              let anchor = lastAnchorElement,
              let wf = axManager.getFrame(anchor) else { return }

        lastAnchorFrame = wf
        let barAX = computeBarAXFrame(windowFrame: wf, bundleID: activeBundleID)
        if lastBarWidth > 0 && abs(barAX.width - lastBarWidth) > 1 {
            refresh(force: true)
            return
        }
        panel.updatePositionOnly(cocoaFrame: AXWindowManager.axToCocoa(rect: barAX))
    }

    private func refresh(force: Bool) {
        if !AXIsProcessTrusted() {
            deactivateOffice()
            updateStatusItemVisibility()
            startTrustPolling()
            return
        }
        guard AXWindowManager.hasAvailableScreens else {
            panel.orderOut(nil)
            return
        }
        guard settings.isEnabled, !isTemporarilyHidden,
              let app = activeApp, let bid = activeBundleID,
              settings.isAppEnabled(bundleID: bid),
              let theme = OfficeAppTheme.all[bid], !app.isHidden else {
            panel.orderOut(nil)
            return
        }

        let (tabs, _) = axManager.collectTabs(for: app, bundleID: bid, persistence: persistence)
        currentTabs = tabs
        guard !tabs.isEmpty else {
            panel.orderOut(nil)
            return
        }

        // anchorTab is already validated (standard window, >=200x120, non-minimized, with fresh frame) by collectTabs
        guard let anchorTab = tabs.first(where: { $0.isActive && !$0.isMinimized }) ?? tabs.first(where: { !$0.isMinimized }) else {
            panel.orderOut(nil)
            return
        }

        let anchor = anchorTab.element
        let wf = anchorTab.frame
        lastAnchorElement = anchor

        if anchorTab.isFullScreen || axManager.hasModalSheetOrDialog(app: app, anchorWindow: anchor) {
            panel.orderOut(nil)
            return
        }

        lastAnchorFrame = wf

        let insetKey = "\(anchorTab.id)|\(Int(wf.width))x\(Int(wf.height))"
        if settings.autoAvoidTitlebarButtons {
            if force || detectedInsetsCacheKey != insetKey {
                detectedInsets = axManager.detectTitlebarSafeInsets(for: anchor, windowFrame: wf)
                detectedInsetsCacheKey = insetKey
            }
        } else {
            detectedInsets = (nil, nil)
            detectedInsetsCacheKey = ""
        }

        let barAX = computeBarAXFrame(windowFrame: wf, bundleID: bid)
        guard barAX.width >= 80 else {
            panel.orderOut(nil)
            return
        }
        lastBarWidth = barAX.width

        let cursorStart = TabBarContentView.cursorStart
        let dropdownW: CGFloat = (tabs.count >= 10) ? 34 : 26
        let availW = max(100, barAX.width - cursorStart - 22 - 22 - dropdownW - 8 - 10)
        let maxVisible = max(1, Int(floor(availW / settings.tabWidthMode.minWidth)))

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

    func tabBarDidSelectTab(_ tab: OfficeTabItem) {
        guard let app = activeApp, let bid = activeBundleID else { return }
        axManager.focusWindow(item: tab, app: app, bundleID: bid, syncFrame: settings.syncWindowFrame)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in self?.refresh(force: true) }
    }

    func tabBarDidCloseTab(_ tab: OfficeTabItem) {
        axManager.closeWindow(tab.element)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in self?.refresh(force: true) }
    }

    func tabBarDidCloseTabs(_ tabs: [OfficeTabItem]) {
        for t in tabs { axManager.closeWindow(t.element) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.refresh(force: true) }
    }

    func tabBarDidSaveAllTabs() {
        guard let app = activeApp else { return }
        axManager.saveAllWindows(tabs: currentTabs, app: app) { [weak self] in self?.refresh(force: true) }
    }

    func tabBarDidTogglePin(_ tab: OfficeTabItem) {
        guard let bid = activeBundleID else { return }
        persistence.togglePin(bundleID: bid, key: tab.stableKey)
        refresh(force: true)
    }

    func tabBarDidRequestAlias(_ tab: OfficeTabItem) {
        guard let originBundleID = activeBundleID else { return }
        let originKey = tab.stableKey
        let alert = NSAlert()
        alert.messageText = "设置标签显示别名"
        alert.informativeText = "仅修改标签栏显示名称，不会重命名原文件。留空可恢复默认标题。"
        alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.stringValue = (tab.displayTitle != tab.title) ? tab.displayTitle : ""
        input.placeholderString = tab.title
        alert.accessoryView = input
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            persistence.setAlias(bundleID: originBundleID, key: originKey, alias: input.stringValue)
            refresh(force: true)
        }
    }

    func tabBarDidSetColor(_ tab: OfficeTabItem, colorHex: String?) {
        guard let bid = activeBundleID else { return }
        persistence.setColorHex(bundleID: bid, key: tab.stableKey, hex: colorHex)
        refresh(force: true)
    }

    func tabBarDidReorder(fromKey: String, toKey: String) -> Bool {
        guard let bid = activeBundleID else { return false }
        let changed = axManager.reorderTab(bundleID: bid, fromKey: fromKey, toKey: toKey, persistence: persistence)
        if changed { refresh(force: true) }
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
            persistence.addSession(TabSession(id: UUID(), name: name.isEmpty ? "未命名工作区" : name, createdAt: Date(), docs: docs))
            refresh(force: true)
        }
    }

    func tabBarDidRequestRestoreSession(_ session: TabSession) {
        for doc in session.docs {
            if let path = doc.path { axManager.openDocument(path: path, bundleID: doc.bundleID) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.refresh(force: true) }
    }

    func tabBarDidRequestQuickSearch() {
        guard let bid = activeBundleID else { return }
        let panel = quickSearch ?? {
            let qs = QuickSearchPanel()
            qs.onSelectTab = { [weak self] tab in self?.tabBarDidSelectTab(tab) }
            qs.onSelectRecent = { [weak self] path in self?.tabBarDidOpenRecent(path) }
            quickSearch = qs
            return qs
        }()
        panel.show(tabs: currentTabs, recentDocs: persistence.getRecent(bundleID: bid), relativeTo: lastAnchorFrame)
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
        let next = max(0, min(max(0, currentTabs.count - 1), cur + delta))
        if next != cur {
            scrollOffsetByApp[bid] = next
            refresh(force: true)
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
        if !commit { refresh(force: true) }
    }
}
