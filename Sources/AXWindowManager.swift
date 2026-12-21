import Cocoa
import ApplicationServices

// Private undocumented macOS Accessibility SPI used to map an AXUIElement to its CGWindowID.
// If macOS changes or removes this symbol in a future release, dynamic linking would fail.
@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ element: AXUIElement, _ outWindow: UnsafeMutablePointer<CGWindowID>) -> AXError

final class AXWindowManager {
    private var lastWindowFrames: [String: CGRect] = [:]
    private var sessionKeysByWID: [String: [CGWindowID: String]] = [:]

    private var observer: AXObserver?
    private var observedPID: pid_t = 0
    private var observedWindows: [CGWindowID: AXUIElement] = [:]
    private var observerCallback: (() -> Void)?

    private var isSavingAll = false
    private var saveAllGeneration = 0

    deinit {
        detachObserver()
    }

    // MARK: - Coordinate Conversion

    static var hasAvailableScreens: Bool {
        return !NSScreen.screens.isEmpty
    }

    static var primaryScreenHeight: CGFloat {
        return NSScreen.screens.first?.frame.height ?? 0
    }

    static func axToCocoa(rect: CGRect) -> CGRect {
        let h = primaryScreenHeight
        return CGRect(
            x: rect.origin.x,
            y: h - rect.origin.y - rect.height,
            width: rect.width,
            height: rect.height
        )
    }

    static func cocoaToAX(rect: CGRect) -> CGRect {
        let h = primaryScreenHeight
        return CGRect(
            x: rect.origin.x,
            y: h - rect.origin.y - rect.height,
            width: rect.width,
            height: rect.height
        )
    }

    static func cocoaPointToAX(_ pt: CGPoint) -> CGPoint {
        return CGPoint(x: pt.x, y: primaryScreenHeight - pt.y)
    }

    static func screenAXVisibleFrame(for axRect: CGRect) -> CGRect {
        let cocoaRect = axToCocoa(rect: axRect)
        let center = CGPoint(x: cocoaRect.midX, y: cocoaRect.midY)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else {
            return CGRect(x: 0, y: 25, width: 1440, height: 875)
        }
        return cocoaToAX(rect: visible)
    }

    // MARK: - Safe AX Attribute Helpers

    private func copyAttribute(_ element: AXUIElement, _ attr: String) -> CFTypeRef? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attr as CFString, &value)
        return err == .success ? value : nil
    }

    private func copyAXElement(_ element: AXUIElement, _ attr: String) -> AXUIElement? {
        guard let val = copyAttribute(element, attr),
              CFGetTypeID(val) == AXUIElementGetTypeID() else {
            return nil
        }
        return (val as! AXUIElement)
    }

    private func getString(_ element: AXUIElement, _ attr: String) -> String? {
        return copyAttribute(element, attr) as? String
    }

    private func getBool(_ element: AXUIElement, _ attr: String) -> Bool {
        if let num = copyAttribute(element, attr) as? NSNumber {
            return num.boolValue
        }
        return false
    }

    func isMinimized(_ element: AXUIElement) -> Bool {
        return getBool(element, kAXMinimizedAttribute)
    }

    func getFrame(_ element: AXUIElement) -> CGRect? {
        guard let posVal = copyAttribute(element, kAXPositionAttribute),
              let sizeVal = copyAttribute(element, kAXSizeAttribute),
              CFGetTypeID(posVal) == AXValueGetTypeID(),
              CFGetTypeID(sizeVal) == AXValueGetTypeID() else {
            return nil
        }
        var pos = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posVal as! AXValue, .cgPoint, &pos),
              AXValueGetValue(sizeVal as! AXValue, .cgSize, &size) else {
            return nil
        }
        return CGRect(origin: pos, size: size)
    }

    func getWindowID(_ element: AXUIElement) -> CGWindowID {
        var wid: CGWindowID = 0
        if _AXUIElementGetWindow(element, &wid) == .success && wid != 0 {
            return wid
        }
        return CGWindowID(truncatingIfNeeded: CFHash(element))
    }

    func getDocumentPath(_ element: AXUIElement) -> String? {
        guard let doc = getString(element, kAXDocumentAttribute), !doc.isEmpty else {
            return nil
        }
        if doc.hasPrefix("file://") {
            if let url = URL(string: doc), url.isFileURL {
                if let host = url.host, !host.isEmpty, host != "localhost" {
                    return nil
                }
                return url.path
            }
            var raw = String(doc.dropFirst("file://".count))
            if raw.hasPrefix("localhost/") {
                raw = String(raw.dropFirst("localhost".count))
            } else if !raw.hasPrefix("/") {
                // Non-localhost file:// host with unescaped path; do not silently strip host
                return nil
            }
            // If Office returned unescaped spaces/CJK on macOS 13, avoid blindly decoding literal %2F etc.
            if raw.contains(" ") {
                return raw
            }
            return raw.removingPercentEncoding ?? raw
        }
        return nil
    }

    static func stripEditedSuffix(_ title: String) -> String {
        for suffix in [" - Edited", " — 已编辑"] where title.hasSuffix(suffix) {
            let trimmed = String(title.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return title
    }

    func isDocumentEdited(_ element: AXUIElement, title: String) -> Bool {
        if getBool(element, "AXDocumentEdited") {
            return true
        }
        if let closeBtn = copyAXElement(element, kAXCloseButtonAttribute),
           getBool(closeBtn, "AXEdited") {
            return true
        }
        if title.hasSuffix(" - Edited") || title.hasSuffix(" — 已编辑") {
            return true
        }
        return false
    }

    func validOfficeWindowFrame(_ element: AXUIElement) -> CGRect? {
        if let subrole = getString(element, kAXSubroleAttribute),
           subrole != (kAXStandardWindowSubrole as String) {
            return nil
        }
        guard let frame = getFrame(element), frame.width >= 200 && frame.height >= 120 else {
            return nil
        }
        return frame
    }

    func isValidOfficeWindow(_ element: AXUIElement) -> Bool {
        return validOfficeWindowFrame(element) != nil
    }

    static let ignoredBackstageTitles: Set<String> = [
        "打开新的和最近使用的文件",
        "从模板新建",
        "Start",
        "New from Template",
        "Excel Workbook Gallery",
        "Word Document Gallery",
        "PowerPoint Presentation Gallery",
    ]

    func isIgnoredBackstageWindow(title: String, docPath: String?) -> Bool {
        guard docPath == nil else { return false }
        return Self.ignoredBackstageTitles.contains(Self.stripEditedSuffix(title))
    }

    func hasModalSheetOrDialog(app: NSRunningApplication, anchorWindow: AXUIElement) -> Bool {
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        if let focused = copyAXElement(appElement, kAXFocusedWindowAttribute),
           let subrole = getString(focused, kAXSubroleAttribute),
           subrole == (kAXDialogSubrole as String) || subrole == (kAXSystemDialogSubrole as String) || subrole == "AXSheet" {
            return true
        }
        if let children = copyAttribute(anchorWindow, kAXChildrenAttribute) as? [AXUIElement] {
            for child in children {
                if getString(child, kAXRoleAttribute) == (kAXSheetRole as String) {
                    return true
                }
            }
        }
        return false
    }

    func isPointInTitlebar(_ axPoint: CGPoint, windowFrame: CGRect) -> Bool {
        let titlebarRect = CGRect(
            x: windowFrame.origin.x,
            y: windowFrame.origin.y,
            width: windowFrame.width,
            height: 48
        )
        return titlebarRect.contains(axPoint)
    }

    /// Inspects AX children in the window's top titlebar band to find left/right
    /// occupied button edges so the tab bar avoids covering native controls.
    func detectTitlebarSafeInsets(for window: AXUIElement, windowFrame wf: CGRect) -> (left: CGFloat?, right: CGFloat?) {
        let controlRoles: Set<String> = [
            "AXButton", "AXCheckBox", "AXMenuButton", "AXPopUpButton",
            "AXTextField", "AXSearchField", "AXSegmentedControl", "AXRadioButton"
        ]
        let containerRoles: Set<String> = ["AXToolbar", "AXGroup", "AXSplitGroup"]

        var leftMaxX: CGFloat?
        var rightMinX: CGFloat?
        var visited = 0

        func scan(_ el: AXUIElement, depth: Int) {
            if depth > 4 || visited > 80 { return }
            guard let children = copyAttribute(el, kAXChildrenAttribute) as? [AXUIElement] else { return }
            for child in children {
                visited += 1
                if visited > 80 { return }
                let role = getString(child, kAXRoleAttribute) ?? ""
                guard let f = getFrame(child) else {
                    if containerRoles.contains(role) {
                        scan(child, depth: depth + 1)
                    }
                    continue
                }
                if f.minY > wf.origin.y + 52 || f.maxY < wf.origin.y {
                    continue
                }
                if controlRoles.contains(role) && f.width > 0 && f.width < wf.width * 0.42 && f.height <= 46 {
                    if f.midX < wf.origin.x + wf.width * 0.45 {
                        leftMaxX = max(leftMaxX ?? f.maxX, f.maxX)
                    } else if f.midX > wf.origin.x + wf.width * 0.55 {
                        rightMinX = min(rightMinX ?? f.minX, f.minX)
                    }
                } else if containerRoles.contains(role) {
                    scan(child, depth: depth + 1)
                }
            }
        }

        scan(window, depth: 0)
        let leftInset = leftMaxX.map { max(78, ceil($0 - wf.origin.x + 12)) }
        let rightInset = rightMinX.map { max(16, ceil(wf.maxX - $0 + 12)) }
        return (leftInset, rightInset)
    }

    // MARK: - Tab Collection & Ordering

    func collectTabs(
        for app: NSRunningApplication,
        bundleID: String,
        persistence: TabPersistenceStore = .shared
    ) -> (tabs: [OfficeTabItem], focusedWindow: AXUIElement?) {
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        guard let windows = copyAttribute(appElement, kAXWindowsAttribute) as? [AXUIElement] else {
            return ([], nil)
        }

        let focusedWin = copyAXElement(appElement, kAXFocusedWindowAttribute)
        let focusedID: CGWindowID? = focusedWin.map { getWindowID($0) }

        struct RawWin {
            let wid: CGWindowID
            let element: AXUIElement
            let title: String
            let docPath: String?
            let stableKey: String
            let frame: CGRect
            let isMinimized: Bool
            let isFullScreen: Bool
            let isEdited: Bool
        }

        var rawList: [RawWin] = []
        var seenWIDs = Set<CGWindowID>()
        var usedKeys = Set<String>()
        var existingSessionKeys = sessionKeysByWID[bundleID] ?? [:]

        // First pass: collect valid windows and deduplicate by wid in O(1)
        var prelim: [(wid: CGWindowID, element: AXUIElement, title: String, docPath: String?, baseKey: String, frame: CGRect)] = []
        for win in windows {
            guard let frame = validOfficeWindowFrame(win) else { continue }
            let wid = getWindowID(win)
            if !seenWIDs.insert(wid).inserted { continue }

            let rawTitle = getString(win, kAXTitleAttribute)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let title = rawTitle.isEmpty ? "Untitled" : rawTitle
            let docPath = getDocumentPath(win)
            if isIgnoredBackstageWindow(title: title, docPath: docPath) { continue }

            let canonicalTitle = Self.stripEditedSuffix(title)
            let baseKey = docPath ?? "title:\(canonicalTitle)"
            prelim.append((wid, win, title, docPath, baseKey, frame))
        }

        // Preserve existing session keys for live windows so z-order changes or closing the front
        // duplicate never steals another window's pin/alias/color/order slot.
        var nextSessionKeys: [CGWindowID: String] = [:]
        for p in prelim {
            if let existing = existingSessionKeys[p.wid],
               existing == p.baseKey || existing.hasPrefix(p.baseKey + "#"),
               !usedKeys.contains(existing) {
                nextSessionKeys[p.wid] = existing
                usedKeys.insert(existing)
            }
        }
        existingSessionKeys = nextSessionKeys

        for p in prelim {
            let stableKey: String
            if let kept = existingSessionKeys[p.wid] {
                stableKey = kept
            } else {
                var candidate = p.baseKey
                if usedKeys.contains(candidate) {
                    candidate = "\(p.baseKey)#\(p.wid)"
                }
                usedKeys.insert(candidate)
                existingSessionKeys[p.wid] = candidate
                stableKey = candidate
            }

            let isMin = getBool(p.element, kAXMinimizedAttribute)
            let isFS = getBool(p.element, "AXFullScreen")
            let isEd = isDocumentEdited(p.element, title: p.title)

            if p.wid == focusedID, let path = p.docPath {
                persistence.recordRecent(bundleID: bundleID, path: path, title: p.title)
            }

            rawList.append(RawWin(
                wid: p.wid,
                element: p.element,
                title: p.title,
                docPath: p.docPath,
                stableKey: stableKey,
                frame: p.frame,
                isMinimized: isMin,
                isFullScreen: isFS,
                isEdited: isEd
            ))
        }
        sessionKeysByWID[bundleID] = existingSessionKeys

        // Sync per-window destroy observers
        syncWindowObservers(for: rawList.map { ($0.wid, $0.element) })

        let byKey = Dictionary(uniqueKeysWithValues: rawList.map { ($0.stableKey, $0) })
        let sortedOrder = persistence.mergeOrder(bundleID: bundleID, openKeys: rawList.map { $0.stableKey })
        let pinnedSet = persistence.pinnedSet(bundleID: bundleID)

        var items: [OfficeTabItem] = []
        for k in sortedOrder {
            guard let r = byKey[k] else { continue }
            let isActive = (r.wid == focusedID)
            if isActive && !r.isMinimized {
                lastWindowFrames[bundleID] = r.frame
            }
            let alias = persistence.getAlias(bundleID: bundleID, key: k)
            let colorHex = persistence.getColorHex(bundleID: bundleID, key: k)
            items.append(OfficeTabItem(
                id: r.wid,
                stableKey: k,
                element: r.element,
                title: r.title,
                displayTitle: alias ?? r.title,
                isActive: isActive,
                isMinimized: r.isMinimized,
                isFullScreen: r.isFullScreen,
                isPinned: pinnedSet.contains(k),
                isEdited: r.isEdited,
                customColorHex: colorHex,
                frame: r.frame,
                documentPath: r.docPath
            ))
        }

        return (items, focusedWin)
    }

    func reorderTab(
        bundleID: String,
        fromKey: String,
        toKey: String,
        persistence: TabPersistenceStore = .shared
    ) -> Bool {
        guard fromKey != toKey else { return false }
        guard persistence.isPinned(bundleID: bundleID, key: fromKey) == persistence.isPinned(bundleID: bundleID, key: toKey) else {
            return false
        }
        var order = persistence.getOrder(bundleID: bundleID)
        guard let fromIdx = order.firstIndex(of: fromKey),
              let toIdx = order.firstIndex(of: toKey) else {
            return false
        }
        order.remove(at: fromIdx)
        order.insert(fromKey, at: toIdx)
        persistence.setOrder(bundleID: bundleID, keys: order)
        return true
    }

    // MARK: - Window Frame & Focus Actions

    func setWindowFrameSafe(element: AXUIElement, appElement: AXUIElement, targetFrame: CGRect) {
        let wasEnhanced = getBool(appElement, "AXEnhancedUserInterface")
        if wasEnhanced {
            AXUIElementSetAttributeValue(appElement, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse)
        }

        let cur = getFrame(element)
        var size = targetFrame.size
        var pos = targetFrame.origin

        if let cur = cur, targetFrame.height < cur.height {
            if let sizeVal = AXValueCreate(.cgSize, &size) {
                AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, sizeVal)
            }
        }
        if let posVal = AXValueCreate(.cgPoint, &pos) {
            AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, posVal)
        }
        if let sizeVal = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, sizeVal)
        }

        if wasEnhanced {
            AXUIElementSetAttributeValue(appElement, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
    }

    func focusWindow(
        item: OfficeTabItem,
        app: NSRunningApplication,
        bundleID: String,
        syncFrame: Bool
    ) {
        let appElement = AXUIElementCreateApplication(app.processIdentifier)

        if item.isMinimized {
            AXUIElementSetAttributeValue(item.element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }

        if syncFrame, !item.isMinimized {
            let focusedWin = copyAXElement(appElement, kAXFocusedWindowAttribute)
            var refFrame: CGRect? = nil
            if let fw = focusedWin, let fwFrame = validOfficeWindowFrame(fw), !getBool(fw, kAXMinimizedAttribute) {
                refFrame = fwFrame
            } else {
                refFrame = lastWindowFrames[bundleID]
            }
            if let targetFrame = refFrame {
                let currentID = focusedWin.map { getWindowID($0) }
                if currentID != item.id {
                    setWindowFrameSafe(element: item.element, appElement: appElement, targetFrame: targetFrame)
                }
            }
        }

        AXUIElementSetAttributeValue(item.element, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(item.element, kAXRaiseAction as CFString)
        app.activate(options: [])
    }

    func closeWindow(_ element: AXUIElement) {
        if let closeBtn = copyAXElement(element, kAXCloseButtonAttribute) {
            AXUIElementPerformAction(closeBtn, kAXPressAction as CFString)
        }
    }

    func sendCmdKey(_ keyCode: CGKeyCode, to app: NSRunningApplication) {
        app.activate(options: [])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard !app.isTerminated,
                  let src = CGEventSource(stateID: .hidSystemState),
                  let keyDown = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: true),
                  let keyUp = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: false) else {
                NSLog("MacDocTabs: failed to construct CGEvent for keyCode %d", keyCode)
                return
            }
            keyDown.flags = .maskCommand
            keyUp.flags = .maskCommand
            keyDown.postToPid(app.processIdentifier)
            keyUp.postToPid(app.processIdentifier)
        }
    }

    func sendCmdN(to app: NSRunningApplication) {
        sendCmdKey(0x2D, to: app) // 'N'
    }

    func cancelSaveAll() {
        saveAllGeneration += 1
        isSavingAll = false
    }

    func saveAllWindows(tabs: [OfficeTabItem], app: NSRunningApplication, onComplete: (() -> Void)? = nil) {
        guard !isSavingAll, !app.isTerminated else { return }
        // Only auto-save windows that already have a file path so we don't trigger Save As sheets mid-loop
        let targets = tabs.filter { !$0.isMinimized && $0.documentPath != nil }
        guard !targets.isEmpty else {
            onComplete?()
            return
        }
        let origActive = tabs.first(where: { $0.isActive && !$0.isMinimized })
        isSavingAll = true
        saveAllGeneration += 1
        let generation = saveAllGeneration

        func finish() {
            guard self.saveAllGeneration == generation else { return }
            self.isSavingAll = false
            if !app.isTerminated, let orig = origActive {
                AXUIElementSetAttributeValue(orig.element, kAXMainAttribute as CFString, kCFBooleanTrue)
                AXUIElementPerformAction(orig.element, kAXRaiseAction as CFString)
            }
            onComplete?()
        }

        func saveNext(index: Int) {
            guard self.saveAllGeneration == generation, !app.isTerminated else {
                self.isSavingAll = false
                return
            }
            if index >= targets.count {
                finish()
                return
            }
            let tab = targets[index]
            let mainErr = AXUIElementSetAttributeValue(tab.element, kAXMainAttribute as CFString, kCFBooleanTrue)
            let raiseErr = AXUIElementPerformAction(tab.element, kAXRaiseAction as CFString)
            guard mainErr == .success || raiseErr == .success else {
                NSLog("MacDocTabs: skipping Cmd+S for %@ because focus failed (main=%d raise=%d)", tab.title, mainErr.rawValue, raiseErr.rawValue)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    self?.saveNextStep(index: index + 1)
                }
                return
            }
            app.activate(options: [])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                guard let self = self, self.saveAllGeneration == generation, !app.isTerminated else {
                    self?.isSavingAll = false
                    return
                }
                if !self.hasModalSheetOrDialog(app: app, anchorWindow: tab.element) {
                    if let src = CGEventSource(stateID: .hidSystemState),
                       let down = CGEvent(keyboardEventSource: src, virtualKey: 0x01, keyDown: true),
                       let up = CGEvent(keyboardEventSource: src, virtualKey: 0x01, keyDown: false) {
                        down.flags = .maskCommand
                        up.flags = .maskCommand
                        down.postToPid(app.processIdentifier)
                        up.postToPid(app.processIdentifier)
                    } else {
                        NSLog("MacDocTabs: failed to create Cmd+S CGEvent for %@", tab.title)
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                    self?.saveNextStep(index: index + 1)
                }
            }
        }

        self.saveNextContinuation = { nextIdx in
            saveNext(index: nextIdx)
        }
        saveNext(index: 0)
    }

    private var saveNextContinuation: ((Int) -> Void)?

    private func saveNextStep(index: Int) {
        saveNextContinuation?(index)
    }

    func openDocument(path: String, bundleID: String) {
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path) else { return }
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = true
            NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: cfg, completionHandler: nil)
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - AXObserver

    private func syncWindowObservers(for windows: [(CGWindowID, AXUIElement)]) {
        guard let obs = observer else { return }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let currentIDs = Set(windows.map { $0.0 })

        for (wid, el) in observedWindows where !currentIDs.contains(wid) {
            AXObserverRemoveNotification(obs, el, kAXUIElementDestroyedNotification as CFString)
            observedWindows.removeValue(forKey: wid)
        }
        for (wid, el) in windows where observedWindows[wid] == nil {
            AXObserverAddNotification(obs, el, kAXUIElementDestroyedNotification as CFString, refcon)
            observedWindows[wid] = el
        }
    }

    func attachObserver(pid: pid_t, onEvent: @escaping () -> Void) {
        if observedPID == pid && observer != nil {
            observerCallback = onEvent
            return
        }
        detachObserver()
        observedPID = pid
        observerCallback = onEvent

        var obs: AXObserver?
        let err = AXObserverCreate(pid, { _, _, _, refcon in
            guard let refcon = refcon else { return }
            let mgr = Unmanaged<AXWindowManager>.fromOpaque(refcon).takeUnretainedValue()
            DispatchQueue.main.async {
                mgr.observerCallback?()
            }
        }, &obs)

        guard err == .success, let obs = obs else {
            NSLog("MacDocTabs: AXObserverCreate failed for pid %d (err=%d)", pid, err.rawValue)
            return
        }
        observer = obs

        let appElement = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let notifications: [String] = [
            kAXWindowCreatedNotification,
            kAXFocusedWindowChangedNotification,
            kAXUIElementDestroyedNotification,
            kAXTitleChangedNotification,
            kAXMovedNotification,
            kAXResizedNotification,
            kAXWindowMiniaturizedNotification,
            kAXWindowDeminiaturizedNotification,
        ]
        for notif in notifications {
            AXObserverAddNotification(obs, appElement, notif as CFString, refcon)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .commonModes)
    }

    func detachObserver() {
        if let obs = observer {
            for (_, el) in observedWindows {
                AXObserverRemoveNotification(obs, el, kAXUIElementDestroyedNotification as CFString)
            }
            observedWindows.removeAll()
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .commonModes)
            observer = nil
        }
        observedPID = 0
        observerCallback = nil
    }
}
