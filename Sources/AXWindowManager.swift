import Cocoa
import ApplicationServices

// Private undocumented macOS Accessibility SPI used to map an AXUIElement to its CGWindowID.
// If macOS changes or removes this symbol in a future release, dynamic linking would fail.
@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ element: AXUIElement, _ outWindow: UnsafeMutablePointer<CGWindowID>) -> AXError

final class AXWindowManager {
    private static let frameAttrs: CFArray = [kAXPositionAttribute, kAXSizeAttribute] as CFArray
    private static let titlebarChildAttrs: CFArray = [kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute] as CFArray
    private static let windowBatchAttrs: CFArray = [
        kAXSubroleAttribute,
        kAXPositionAttribute,
        kAXSizeAttribute,
        kAXTitleAttribute,
        kAXDocumentAttribute,
        kAXMinimizedAttribute,
        "AXFullScreen",
        "AXDocumentEdited",
        kAXCloseButtonAttribute,
    ] as CFArray

    private var lastWindowFrames: [String: CGRect] = [:]
    private var sessionKeysByWID: [String: [CGWindowID: String]] = [:]

    private var observer: AXObserver?
    private var observedPID: pid_t = 0
    private var observedWindows: [CGWindowID: AXUIElement] = [:]
    private var observerCallback: ((AXUIElement, String) -> Void)?

    private var previousWindows: [String: [CGWindowID: AXUIElement]] = [:]
    private let scanQueue = DispatchQueue(label: "MacDocTabs.windowScan", qos: .userInitiated)

    deinit {
        detachObserver()
    }

    // MARK: - Coordinate Conversion

    static var hasAvailableScreens: Bool { !NSScreen.screens.isEmpty }
    static var primaryScreenHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    static func axToCocoa(rect: CGRect) -> CGRect {
        CGRect(x: rect.origin.x, y: primaryScreenHeight - rect.origin.y - rect.height, width: rect.width, height: rect.height)
    }

    static func cocoaToAX(rect: CGRect) -> CGRect {
        axToCocoa(rect: rect)
    }

    static func cocoaPointToAX(_ pt: CGPoint) -> CGPoint {
        CGPoint(x: pt.x, y: primaryScreenHeight - pt.y)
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

    // MARK: - Safe & Batched AX Attribute Helpers

    private func copyAttribute(_ element: AXUIElement, _ attr: String) -> CFTypeRef? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attr as CFString, &value)
        return err == .success ? value : nil
    }

    private func copyMultipleAttributes(_ element: AXUIElement, _ attrs: CFArray) -> [AnyObject]? {
        var values: CFArray?
        let err = AXUIElementCopyMultipleAttributeValues(element, attrs, AXCopyMultipleAttributeOptions(rawValue: 0), &values)
        guard err == .success, let arr = values as? [AnyObject] else { return nil }
        return arr
    }

    private func axPoint(from val: AnyObject) -> CGPoint? {
        guard CFGetTypeID(val) == AXValueGetTypeID() else { return nil }
        var pt = CGPoint.zero
        return AXValueGetValue(val as! AXValue, .cgPoint, &pt) ? pt : nil
    }

    private func axSize(from val: AnyObject) -> CGSize? {
        guard CFGetTypeID(val) == AXValueGetTypeID() else { return nil }
        var sz = CGSize.zero
        return AXValueGetValue(val as! AXValue, .cgSize, &sz) ? sz : nil
    }

    private func axElement(from val: AnyObject) -> AXUIElement? {
        guard CFGetTypeID(val) == AXUIElementGetTypeID() else { return nil }
        return (val as! AXUIElement)
    }

    private func copyAXElement(_ element: AXUIElement, _ attr: String) -> AXUIElement? {
        copyAttribute(element, attr).flatMap { axElement(from: $0) }
    }

    private func getString(_ element: AXUIElement, _ attr: String) -> String? {
        copyAttribute(element, attr) as? String
    }

    private func getBool(_ element: AXUIElement, _ attr: String) -> Bool {
        (copyAttribute(element, attr) as? NSNumber)?.boolValue ?? false
    }

    func isMinimized(_ element: AXUIElement) -> Bool {
        getBool(element, kAXMinimizedAttribute)
    }

    func getFrame(_ element: AXUIElement) -> CGRect? {
        if let vals = copyMultipleAttributes(element, Self.frameAttrs), vals.count == 2,
           let pos = axPoint(from: vals[0]), let size = axSize(from: vals[1]) {
            return CGRect(origin: pos, size: size)
        }
        guard let posVal = copyAttribute(element, kAXPositionAttribute),
              let sizeVal = copyAttribute(element, kAXSizeAttribute),
              let pos = axPoint(from: posVal),
              let size = axSize(from: sizeVal) else {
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

    private static func parseDocumentPath(_ doc: String?) -> String? {
        guard let doc = doc, !doc.isEmpty, doc.hasPrefix("file://") else { return nil }
        if let url = URL(string: doc), url.isFileURL {
            if let host = url.host, !host.isEmpty, host != "localhost" { return nil }
            return url.path
        }
        var raw = String(doc.dropFirst("file://".count))
        if raw.hasPrefix("localhost/") {
            raw = String(raw.dropFirst("localhost".count))
        } else if !raw.hasPrefix("/") {
            return nil
        }
        return raw.contains(" ") ? raw : (raw.removingPercentEncoding ?? raw)
    }

    func getDocumentPath(_ element: AXUIElement) -> String? {
        Self.parseDocumentPath(getString(element, kAXDocumentAttribute))
    }

    static func stripEditedSuffix(_ title: String) -> String {
        for suffix in [" - Edited", " — 已编辑"] where title.hasSuffix(suffix) {
            let trimmed = String(title.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return title
    }

    private func isDocumentEdited(axDocEdited: Bool, closeButton: AXUIElement?, title: String) -> Bool {
        if axDocEdited || title.hasSuffix(" - Edited") || title.hasSuffix(" — 已编辑") {
            return true
        }
        if let closeBtn = closeButton {
            AXUIElementSetMessagingTimeout(closeBtn, 0.25)
            return getBool(closeBtn, "AXEdited")
        }
        return false
    }

    static func isDocumentWindow(subrole: String?, minimized: Bool, path: String?, bundleID: String?) -> Bool {
        if subrole == nil || subrole == kAXStandardWindowSubrole { return true }
        // Excel reports a minimized workbook as AXDialog. Never accept ordinary dialogs.
        return bundleID == "com.microsoft.Excel" && minimized && path != nil && subrole == kAXDialogSubrole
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
        validOfficeWindowFrame(element) != nil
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
        AXUIElementSetMessagingTimeout(appElement, 0.35)
        if let focused = copyAXElement(appElement, kAXFocusedWindowAttribute) {
            AXUIElementSetMessagingTimeout(focused, 0.35)
            let subrole = getString(focused, kAXSubroleAttribute)
            if subrole == (kAXDialogSubrole as String) || subrole == (kAXSystemDialogSubrole as String)
                || subrole == "AXSheet" || getBool(focused, kAXModalAttribute)
                || getString(focused, kAXRoleAttribute) == (kAXSheetRole as String) {
                return true
            }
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
        CGRect(x: windowFrame.origin.x, y: windowFrame.origin.y, width: windowFrame.width, height: 48).contains(axPoint)
    }

    /// Inspects AX children in the window's top titlebar band using batched attribute IPC
    /// to find left/right occupied button edges so the tab bar avoids native controls.
    func detectTitlebarSafeInsets(for window: AXUIElement, windowFrame wf: CGRect) -> (left: CGFloat?, right: CGFloat?) {
        let controlRoles: Set<String> = [
            "AXButton", "AXCheckBox", "AXMenuButton", "AXPopUpButton",
            "AXTextField", "AXSearchField", "AXSegmentedControl", "AXRadioButton"
        ]
        let containerRoles: Set<String> = ["AXToolbar", "AXGroup", "AXSplitGroup"]

        var leftMaxX: CGFloat?
        var rightMinX: CGFloat?
        let deadline = ProcessInfo.processInfo.systemUptime + 1
        var visited = 0

        func scan(_ el: AXUIElement, depth: Int) {
            if depth > 4 || visited > 80 { return }
            guard let children = copyAttribute(el, kAXChildrenAttribute) as? [AXUIElement] else { return }
            for child in children {
                visited += 1
                if visited > 80 || ProcessInfo.processInfo.systemUptime >= deadline { return }
                AXUIElementSetMessagingTimeout(child, 0.15)

                let role: String
                let frame: CGRect?
                if let vals = copyMultipleAttributes(child, Self.titlebarChildAttrs), vals.count == 3 {
                    role = vals[0] as? String ?? ""
                    if let pos = axPoint(from: vals[1]), let sz = axSize(from: vals[2]) {
                        frame = CGRect(origin: pos, size: sz)
                    } else {
                        frame = nil
                    }
                } else {
                    role = getString(child, kAXRoleAttribute) ?? ""
                    frame = getFrame(child)
                }

                guard let f = frame else {
                    if containerRoles.contains(role) { scan(child, depth: depth + 1) }
                    continue
                }
                if f.minY > wf.origin.y + 52 || f.maxY < wf.origin.y { continue }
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

    struct PrelimWin {
        let wid: CGWindowID
        let element: AXUIElement
        let title: String
        let docPath: String?
        let baseKey: String
        let frame: CGRect
        let isMinimized: Bool
        let isFullScreen: Bool
        let isEdited: Bool
    }

    struct Scan {
        let windows: [PrelimWin]
        var presentIDs: Set<CGWindowID> = []
        let focusedID: CGWindowID?
        let blocked: Bool
        let insetKey: String
        let insets: (left: CGFloat?, right: CGFloat?)?
    }

    // Only read AX properties on this queue. Observer and persistence state stay on main.
    func scan(app: NSRunningApplication, avoid: Bool, cacheKey: String, completion: @escaping (Scan?) -> Void) {
        scanQueue.async {
            let result = self.readWindows(app: app, avoid: avoid, cacheKey: cacheKey)
            DispatchQueue.main.async { completion(result) }
        }
    }

    func readFrame(_ element: AXUIElement, completion: @escaping (CGRect?) -> Void) {
        scanQueue.async {
            let frame = self.getFrame(element)
            DispatchQueue.main.async { completion(frame) }
        }
    }

    private func readWindows(app: NSRunningApplication, avoid: Bool, cacheKey: String) -> Scan? {
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.4)
        guard let windows = copyAttribute(appElement, kAXWindowsAttribute) as? [AXUIElement] else { return nil }
        let focusedID = copyAXElement(appElement, kAXFocusedWindowAttribute).map(getWindowID)
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        var seenWIDs = Set<CGWindowID>()
        var prelim: [PrelimWin] = []
        prelim.reserveCapacity(windows.count)

        // Single batched IPC per window retrieves subrole, position, size, title, document, minimized, fullscreen, edited, and closeButton
        var presentIDs = Set<CGWindowID>()
        for win in windows {
            let wid = getWindowID(win)
            presentIDs.insert(wid)
            guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            AXUIElementSetMessagingTimeout(win, 0.35)
            let frame: CGRect?
            let rawTitle: String
            let docPath: String?
            let isMin: Bool
            let isFS: Bool
            let isEd: Bool

            if let vals = copyMultipleAttributes(win, Self.windowBatchAttrs), vals.count == 9 {

                guard let pos = axPoint(from: vals[1]), let sz = axSize(from: vals[2]),
                      sz.width >= 200 && sz.height >= 120 else { continue }
                frame = CGRect(origin: pos, size: sz)
                rawTitle = (vals[3] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                docPath = Self.parseDocumentPath(vals[4] as? String)
                isMin = (vals[5] as? NSNumber)?.boolValue ?? false
                guard Self.isDocumentWindow(subrole: vals[0] as? String, minimized: isMin,
                                            path: docPath, bundleID: app.bundleIdentifier) else { continue }
                isFS = (vals[6] as? NSNumber)?.boolValue ?? false
                let axEdited = (vals[7] as? NSNumber)?.boolValue ?? false
                let title = rawTitle.isEmpty ? "Untitled" : rawTitle
                if isIgnoredBackstageWindow(title: title, docPath: docPath) { continue }
                isEd = isDocumentEdited(axDocEdited: axEdited, closeButton: axElement(from: vals[8]), title: title)
            } else {
                guard let f = getFrame(win), f.width >= 200, f.height >= 120 else { continue }
                frame = f
                rawTitle = getString(win, kAXTitleAttribute)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                docPath = getDocumentPath(win)
                let title = rawTitle.isEmpty ? "Untitled" : rawTitle
                if isIgnoredBackstageWindow(title: title, docPath: docPath) { continue }
                isMin = getBool(win, kAXMinimizedAttribute)
                guard Self.isDocumentWindow(subrole: getString(win, kAXSubroleAttribute), minimized: isMin,
                                            path: docPath, bundleID: app.bundleIdentifier) else { continue }
                isFS = getBool(win, "AXFullScreen")
                isEd = isDocumentEdited(
                    axDocEdited: getBool(win, "AXDocumentEdited"),
                    closeButton: copyAXElement(win, kAXCloseButtonAttribute),
                    title: title
                )
            }

            guard let validFrame = frame else { continue }
            if !seenWIDs.insert(wid).inserted { continue }

            let title = rawTitle.isEmpty ? "Untitled" : rawTitle
            let canonicalTitle = Self.stripEditedSuffix(title)
            let baseKey = docPath ?? "title:\(canonicalTitle)"
            prelim.append(PrelimWin(
                wid: wid, element: win, title: title, docPath: docPath,
                baseKey: baseKey, frame: validFrame,
                isMinimized: isMin, isFullScreen: isFS, isEdited: isEd
            ))
        }

        guard let anchor = prelim.first(where: { $0.wid == focusedID && !$0.isMinimized }),
              !anchor.isFullScreen, !hasModalSheetOrDialog(app: app, anchorWindow: anchor.element) else {
            return Scan(windows: prelim, presentIDs: presentIDs, focusedID: focusedID, blocked: true, insetKey: "", insets: nil)
        }
        let key = "\(anchor.wid)|\(anchor.frame.size)"
        let insets = avoid && key != cacheKey ? detectTitlebarSafeInsets(for: anchor.element, windowFrame: anchor.frame) : nil
        return Scan(windows: prelim, presentIDs: presentIDs, focusedID: focusedID, blocked: false, insetKey: key, insets: insets)
    }

    func collectTabs(_ scan: Scan, bundleID: String, persistence: TabPersistenceStore) -> [OfficeTabItem] {
        let prelim = scan.windows
        let focusedID = scan.focusedID
        let previous = previousWindows[bundleID] ?? [:]
        previousWindows[bundleID] = Dictionary(uniqueKeysWithValues: prelim.map { ($0.wid, $0.element) })
        // Preserve existing session keys for live windows so z-order changes or closing a duplicate
        // never steals another window's pin/alias/color/order slot.
        var usedKeys = Set<String>()
        let previousKeys = sessionKeysByWID[bundleID] ?? [:]
        var nextSessionKeys: [CGWindowID: String] = [:]
        for p in prelim {
            if let existing = previousKeys[p.wid], let prior = previous[p.wid], CFEqual(prior, p.element),
               existing == p.baseKey || existing.hasPrefix(p.baseKey + "#") || (existing.hasPrefix("title:") && p.docPath == nil),
               !usedKeys.contains(existing) {
                nextSessionKeys[p.wid] = existing
                usedKeys.insert(existing)
            }
        }
        var existingSessionKeys = nextSessionKeys
        var byKey: [String: PrelimWin] = [:]
        var keys: [String] = []
        for p in prelim {
            var key = existingSessionKeys[p.wid] ?? p.baseKey
            if existingSessionKeys[p.wid] == nil {
                while usedKeys.contains(key) { key += "#\(p.wid)" }
                usedKeys.insert(key)
                existingSessionKeys[p.wid] = key
            }
            if p.docPath != nil, let old = previousKeys[p.wid], old.hasPrefix("title:"),
               !nextSessionKeys.values.contains(old), let element = previous[p.wid], CFEqual(element, p.element) {
                persistence.migrateKey(bundleID: bundleID, from: old, to: key)
            }
            keys.append(key)
            byKey[key] = p
            if p.wid == focusedID, let path = p.docPath {
                persistence.recordRecent(bundleID: bundleID, path: path, title: p.title)
            }
        }
        sessionKeysByWID[bundleID] = existingSessionKeys
        syncWindowObservers(for: prelim.map { ($0.wid, $0.element) })
        let sortedOrder = persistence.mergeOrder(bundleID: bundleID, openKeys: keys)
        let pinnedSet = persistence.pinnedSet(bundleID: bundleID)

        var items: [OfficeTabItem] = []
        items.reserveCapacity(sortedOrder.count)
        for k in sortedOrder {
            guard let r = byKey[k] else { continue }
            let isActive = (r.wid == focusedID)
            if isActive && !r.isMinimized {
                lastWindowFrames[bundleID] = r.frame
            }
            items.append(OfficeTabItem(
                id: r.wid,
                stableKey: k,
                element: r.element,
                title: r.title,
                displayTitle: persistence.getAlias(bundleID: bundleID, key: k) ?? r.title,
                customGroup: persistence.group(bundleID, k),
                isActive: isActive,
                isMinimized: r.isMinimized,
                isFullScreen: r.isFullScreen,
                isPinned: pinnedSet.contains(k),
                isEdited: r.isEdited,
                customColorHex: persistence.getColorHex(bundleID: bundleID, key: k),
                frame: r.frame,
                documentPath: r.docPath
            ))
        }

        return items
    }

    func reorderTab(
        bundleID: String,
        fromKey: String,
        toKey: String,
        persistence: TabPersistenceStore = .shared
    ) -> Bool {
        guard fromKey != toKey,
              persistence.isPinned(bundleID: bundleID, key: fromKey) == persistence.isPinned(bundleID: bundleID, key: toKey) else {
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

        if let cur = cur, targetFrame.height < cur.height, let sizeVal = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, sizeVal)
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
            let refFrame: CGRect?
            if let fw = focusedWin, let fwFrame = validOfficeWindowFrame(fw), !getBool(fw, kAXMinimizedAttribute) {
                refFrame = fwFrame
            } else {
                refFrame = lastWindowFrames[bundleID]
            }
            if let targetFrame = refFrame, focusedWin.map({ getWindowID($0) }) != item.id {
                setWindowFrameSafe(element: item.element, appElement: appElement, targetFrame: targetFrame)
            }
        }

        AXUIElementSetAttributeValue(item.element, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(item.element, kAXRaiseAction as CFString)
        app.activate(options: [])
    }

    @discardableResult
    func closeWindow(_ element: AXUIElement) -> Bool {
        if let closeBtn = copyAXElement(element, kAXCloseButtonAttribute) {
            return AXUIElementPerformAction(closeBtn, kAXPressAction as CFString) == .success
        }
        return false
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

    func focusedWindow(_ app: AXUIElement) -> AXUIElement? {
        copyAXElement(app, kAXFocusedWindowAttribute)
    }

    func containsWindow(_ window: AXUIElement, in app: AXUIElement) -> Bool? {
        (copyAttribute(app, kAXWindowsAttribute) as? [AXUIElement])?.contains { CFEqual($0, window) }
    }

    func editedState(_ window: AXUIElement) -> Bool? {
        let doc = copyAttribute(window, "AXDocumentEdited") as? Bool
        let button = copyAXElement(window, kAXCloseButtonAttribute)
        let edited = button.flatMap { copyAttribute($0, "AXEdited") as? Bool }
        guard let title = getString(window, kAXTitleAttribute) else { return nil }
        if doc == true || edited == true || Self.stripEditedSuffix(title) != title { return true }
        return doc ?? edited
    }

    func openDocument(path: String, bundleID: String, completion: @escaping (Bool) -> Void = { _ in }) {
        let url = URL(fileURLWithPath: path)
        DispatchQueue.global(qos: .userInitiated).async {
            let exists = FileManager.default.fileExists(atPath: path)
            DispatchQueue.main.async {
                guard exists, let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
                    completion(false)
                    return
                }
                NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: .init()) { _, error in
                    DispatchQueue.main.async { completion(error == nil) }
                }
            }
        }
    }

    // MARK: - AXObserver

    func forgetWindows(bundleID: String) {
        previousWindows[bundleID] = nil
        sessionKeysByWID[bundleID] = nil
        lastWindowFrames[bundleID] = nil
    }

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

    func attachObserver(pid: pid_t, onEvent: @escaping (AXUIElement, String) -> Void) {
        if observedPID == pid && observer != nil {
            observerCallback = onEvent
            return
        }
        detachObserver()
        observedPID = pid
        observerCallback = onEvent

        var obs: AXObserver?
        let err = AXObserverCreate(pid, { _, element, name, refcon in
            guard let refcon = refcon else { return }
            let mgr = Unmanaged<AXWindowManager>.fromOpaque(refcon).takeUnretainedValue()
            mgr.observerCallback?(element, name as String)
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
