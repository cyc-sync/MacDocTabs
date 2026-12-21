import Cocoa

protocol TabBarPanelDelegate: AnyObject {
    func tabBarDidSelectTab(_ tab: OfficeTabItem)
    func tabBarDidCloseTab(_ tab: OfficeTabItem)
    func tabBarDidCloseTabs(_ tabs: [OfficeTabItem])
    func tabBarDidSaveAllTabs()
    func tabBarDidTogglePin(_ tab: OfficeTabItem)
    func tabBarDidRequestAlias(_ tab: OfficeTabItem)
    func tabBarDidSetAlias(_ tab: OfficeTabItem, alias: String?)
    func tabBarDidSetColor(_ tab: OfficeTabItem, colorHex: String?)
    func tabBarDidReorder(fromKey: String, toKey: String) -> Bool
    func tabBarDidRequestNewDocument()
    func tabBarDidOpenRecent(_ path: String)
    func tabBarDidRequestSaveSession()
    func tabBarDidRequestRestoreSession(_ session: TabSession)
    func tabBarDidRequestQuickSearch()
    func tabBarDidRequestOpenSettings()
    func tabBarDidScroll(delta: Int)
    func tabBarDidChangeStyle(_ style: BarStyle)
    func tabBarDidResizeEdge(isLeft: Bool, deltaX: CGFloat, commit: Bool)
}

private struct HitRegion {
    enum Kind {
        case resizeLeft
        case resizeRight
        case close
        case tab
        case newButton
        case searchButton
        case dropdown
    }
    let kind: Kind
    let tabIndex: Int
    let rect: CGRect
}

private final class MenuTabRef: NSObject {
    let stableKey: String
    let colorHex: String?
    init(stableKey: String, colorHex: String? = nil) {
        self.stableKey = stableKey
        self.colorHex = colorHex
    }
}

private final class MenuRecentRef: NSObject {
    let path: String
    init(path: String) { self.path = path }
}

private final class MenuSessionRef: NSObject {
    let session: TabSession
    init(session: TabSession) { self.session = session }
}

final class TabBarPanel: NSPanel {
    private let effectView = NSVisualEffectView()
    private let borderLayer = CAShapeLayer()
    private let contentViewImpl = TabBarContentView()

    weak var tabDelegate: TabBarPanelDelegate? {
        didSet { contentViewImpl.delegate = tabDelegate }
    }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 28),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .ignoresCycle, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        acceptsMouseMovedEvents = true

        effectView.wantsLayer = true
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.material = .headerView
        effectView.layer?.masksToBounds = true

        contentViewImpl.wantsLayer = true
        contentViewImpl.autoresizingMask = [.width, .height]

        effectView.addSubview(contentViewImpl)
        borderLayer.fillColor = NSColor.clear.cgColor
        borderLayer.lineWidth = 1.0
        effectView.layer?.addSublayer(borderLayer)

        contentView = effectView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func update(
        cocoaFrame: CGRect,
        theme: OfficeAppTheme,
        tabs: [OfficeTabItem],
        recentDocs: [RecentDoc],
        sessions: [TabSession],
        scrollOffset: Int,
        maxVisible: Int,
        style: BarStyle,
        settings: SettingsStore
    ) {
        if frame != cocoaFrame {
            setFrame(cocoaFrame, display: false)
        }

        let isFloating = (style == .floatingPill)
        hasShadow = isFloating
        effectView.material = isFloating ? .popover : .headerView
        let radius: CGFloat = isFloating ? 10.0 : 6.0
        effectView.layer?.cornerRadius = radius
        effectView.layer?.maskedCorners = [
            .layerMinXMinYCorner, .layerMaxXMinYCorner,
            .layerMinXMaxYCorner, .layerMaxXMaxYCorner
        ]

        let bounds = CGRect(origin: .zero, size: cocoaFrame.size)
        effectView.frame = bounds
        contentViewImpl.frame = bounds
        updateBorder(bounds: bounds, radius: radius, isFloating: isFloating)

        contentViewImpl.update(
            theme: theme,
            tabs: tabs,
            recentDocs: recentDocs,
            sessions: sessions,
            scrollOffset: scrollOffset,
            maxVisible: maxVisible,
            style: style,
            settings: settings
        )

        if !isVisible {
            orderFrontRegardless()
        }
    }

    func updatePositionOnly(cocoaFrame: CGRect) {
        if frame != cocoaFrame {
            setFrame(cocoaFrame, display: false)
        }
    }

    private func updateBorder(bounds: CGRect, radius: CGFloat, isFloating: Bool) {
        let insetBounds = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = CGPath(roundedRect: insetBounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        borderLayer.frame = bounds
        borderLayer.path = path
        let alpha: CGFloat = isFloating ? 0.55 : 0.25
        borderLayer.strokeColor = NSColor.separatorColor.withAlphaComponent(alpha).cgColor
    }
}

final class TabBarContentView: NSView, NSViewToolTipOwner {
    static let cursorStart: CGFloat = 10 + 20 + 6

    weak var delegate: TabBarPanelDelegate?

    private var theme: OfficeAppTheme = OfficeAppTheme.all["com.microsoft.Excel"]!
    private var tabs: [OfficeTabItem] = []
    private var recentDocs: [RecentDoc] = []
    private var sessions: [TabSession] = []
    private var scrollOffset: Int = 0
    private var maxVisible: Int = 1
    private var currentStyle: BarStyle = .titlebarOverlay
    private var settings: SettingsStore = .shared

    private var hitRegions: [HitRegion] = []
    private var tabRectsCache: [(index: Int, rect: CGRect)] = []
    private var cachedLayout: (
        regions: [HitRegion],
        tabRects: [(index: Int, rect: CGRect)],
        newBtnRect: CGRect,
        searchBtnRect: CGRect,
        dropdownRect: CGRect,
        badgeRect: CGRect
    )?
    private var hoverKind: HitRegion.Kind?
    private var hoverIndex: Int = -1
    private var trackingArea: NSTrackingArea?

    private var dragKey: String?
    private var dragStartX: CGFloat = 0
    private var dragCurrentX: CGFloat = 0
    private var dragActive: Bool = false
    private var dragIsPinned: Bool = false

    private var resizeActive: Bool = false
    private var resizeIsLeft: Bool = false
    private var resizeDidMove: Bool = false
    private var resizeLastScreenX: CGFloat = 0

    private var scrollAccumulator: CGFloat = 0

    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let ta = trackingArea {
            removeTrackingArea(ta)
        }
        let ta = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(ta)
        trackingArea = ta
    }

    func update(
        theme: OfficeAppTheme,
        tabs: [OfficeTabItem],
        recentDocs: [RecentDoc],
        sessions: [TabSession],
        scrollOffset: Int,
        maxVisible: Int,
        style: BarStyle,
        settings: SettingsStore
    ) {
        self.theme = theme
        self.tabs = tabs
        self.recentDocs = recentDocs
        self.sessions = sessions
        self.scrollOffset = scrollOffset
        self.maxVisible = maxVisible
        self.currentStyle = style
        self.settings = settings
        // Synchronously rebuild layout and hitRegions so drag/mouse events never index stale rects against updated tabs
        let layout = computeLayout()
        cachedLayout = layout
        hitRegions = layout.regions
        tabRectsCache = layout.tabRects
        rebuildTooltips(tabRects: layout.tabRects)
        needsDisplay = true
    }

    private func rebuildTooltips(tabRects: [(index: Int, rect: CGRect)]) {
        removeAllToolTips()
        guard settings.showFilePathTooltip else { return }
        for (idx, rect) in tabRects {
            addToolTip(rect, owner: self, userData: UnsafeMutableRawPointer(bitPattern: idx + 1))
        }
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        guard let raw = data else { return "" }
        let idx = Int(bitPattern: raw) - 1
        guard idx >= 0 && idx < tabs.count else { return "" }
        let tab = tabs[idx]
        var lines: [String] = []
        if tab.displayTitle != tab.title {
            lines.append("\(tab.displayTitle) (\(tab.title))")
        } else {
            lines.append(tab.title)
        }
        if let path = tab.documentPath {
            lines.append(path)
        }
        var badges: [String] = []
        if tab.isPinned { badges.append("已固定") }
        if tab.isEdited { badges.append("未保存") }
        if tab.isMinimized { badges.append("已最小化") }
        if !badges.isEmpty {
            lines.append(badges.joined(separator: " · "))
        }
        return lines.joined(separator: "\n")
    }

    private func computeLayout() -> (
        regions: [HitRegion],
        tabRects: [(index: Int, rect: CGRect)],
        newBtnRect: CGRect,
        searchBtnRect: CGRect,
        dropdownRect: CGRect,
        badgeRect: CGRect
    ) {
        let w = bounds.width
        let h = bounds.height

        let badgeRect = CGRect(x: 10, y: floor((h - 18) / 2), width: 20, height: 18)
        let cursorStart: CGFloat = Self.cursorStart
        let rightPadding: CGFloat = 10
        let dropdownW: CGFloat = (tabs.count >= 10) ? 34 : 26
        let searchBtnW: CGFloat = 22
        let newBtnW: CGFloat = 22
        let availW = max(100, w - cursorStart - newBtnW - searchBtnW - dropdownW - 8 - rightPadding)

        let startIdx = max(0, min(scrollOffset, max(0, tabs.count - 1)))
        let endIdx = min(tabs.count - 1, startIdx + max(1, maxVisible) - 1)
        let visibleCount = max(1, endIdx - startIdx + 1)
        let widthMode = settings.tabWidthMode
        let tabW = max(widthMode.minWidth, min(widthMode.maxWidth, floor(availW / CGFloat(visibleCount))))

        var regions: [HitRegion] = []
        regions.append(HitRegion(kind: .resizeLeft, tabIndex: -1, rect: CGRect(x: 0, y: 0, width: 6, height: h)))
        regions.append(HitRegion(kind: .resizeRight, tabIndex: -1, rect: CGRect(x: w - 6, y: 0, width: 6, height: h)))
        var tabRects: [(Int, CGRect)] = []
        var cursorX = cursorStart

        if !tabs.isEmpty && startIdx <= endIdx {
            for i in startIdx...endIdx {
                let tab = tabs[i]
                let tabRect = CGRect(x: cursorX, y: 0, width: tabW, height: h)
                tabRects.append((i, tabRect))

                if !tab.isPinned {
                    let closeSize: CGFloat = 15
                    let cx = tabRect.maxX - closeSize - 5
                    let closeHit = CGRect(x: cx - 2, y: 0, width: closeSize + 4, height: h)
                    regions.append(HitRegion(kind: .close, tabIndex: i, rect: closeHit))
                }
                regions.append(HitRegion(kind: .tab, tabIndex: i, rect: tabRect))
                cursorX += tabW
            }
        }

        let newBtnRect = CGRect(x: cursorX + 3, y: floor((h - 20) / 2), width: 20, height: 20)
        regions.append(HitRegion(kind: .newButton, tabIndex: -1, rect: CGRect(x: cursorX + 1, y: 0, width: 22, height: h)))

        let dropdownRect = CGRect(x: w - dropdownW - rightPadding, y: floor((h - 20) / 2), width: dropdownW, height: 20)
        regions.append(HitRegion(kind: .dropdown, tabIndex: -1, rect: CGRect(x: dropdownRect.minX, y: 0, width: dropdownW, height: h)))

        let searchBtnRect = CGRect(x: dropdownRect.minX - searchBtnW - 2, y: floor((h - 20) / 2), width: searchBtnW, height: 20)
        regions.append(HitRegion(kind: .searchButton, tabIndex: -1, rect: CGRect(x: searchBtnRect.minX, y: 0, width: searchBtnW, height: h)))

        return (regions, tabRects, newBtnRect, searchBtnRect, dropdownRect, badgeRect)
    }

    override func draw(_ dirtyRect: NSRect) {
        let layout = cachedLayout ?? computeLayout()
        cachedLayout = nil
        hitRegions = layout.regions
        tabRectsCache = layout.tabRects

        let h = bounds.height

        // Left app badge
        let badgePath = NSBezierPath(roundedRect: layout.badgeRect, xRadius: 5, yRadius: 5)
        theme.accentColor.setFill()
        badgePath.fill()

        if let sym = NSImage(systemSymbolName: theme.symbolName, accessibilityDescription: theme.name) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
            let img = sym.withSymbolConfiguration(cfg) ?? sym
            img.isTemplate = true
            let tint = NSImage(size: img.size, flipped: false) { r in
                NSColor.white.set()
                img.draw(in: r)
                r.fill(using: .sourceAtop)
                return true
            }
            let iconSize: CGFloat = 12
            let iconRect = CGRect(
                x: layout.badgeRect.midX - iconSize / 2,
                y: layout.badgeRect.midY - iconSize / 2,
                width: iconSize,
                height: iconSize
            )
            tint.draw(in: iconRect)
        }

        // Tabs
        for (idx, tabRect) in layout.tabRects {
            guard idx >= 0 && idx < tabs.count else { continue }
            let tab = tabs[idx]
            let isHoverTab = (hoverKind == .tab && hoverIndex == idx)
            let isHoverClose = (hoverKind == .close && hoverIndex == idx)
            let isDragged = (dragActive && dragKey == tab.stableKey)

            let tabAccent = tab.customColorHex.flatMap { NSColor(hex: $0) } ?? theme.accentColor

            var drawRect = tabRect
            if isDragged {
                let dx = dragCurrentX - dragStartX
                drawRect.origin.x += max(-24, min(24, dx))
            }

            let cardRect = CGRect(x: drawRect.minX + 1.5, y: 2.5, width: drawRect.width - 3, height: h - 5)
            if isDragged {
                tabAccent.withAlphaComponent(0.22).setFill()
                NSBezierPath(roundedRect: cardRect, xRadius: 5.5, yRadius: 5.5).fill()
            } else if tab.isActive {
                tabAccent.withAlphaComponent(0.15).setFill()
                NSBezierPath(roundedRect: cardRect, xRadius: 5.5, yRadius: 5.5).fill()

                let accentBar = CGRect(x: drawRect.minX + 6, y: h - 2.5, width: drawRect.width - 12, height: 2)
                tabAccent.setFill()
                NSBezierPath(roundedRect: accentBar, xRadius: 1, yRadius: 1).fill()
            } else if let customCol = tab.customColorHex.flatMap({ NSColor(hex: $0) }) {
                customCol.withAlphaComponent(isHoverTab || isHoverClose ? 0.16 : 0.09).setFill()
                NSBezierPath(roundedRect: cardRect, xRadius: 5.5, yRadius: 5.5).fill()
            } else if isHoverTab || isHoverClose {
                NSColor.labelColor.withAlphaComponent(0.06).setFill()
                NSBezierPath(roundedRect: cardRect, xRadius: 5.5, yRadius: 5.5).fill()
            }

            if !tab.isActive {
                NSColor.separatorColor.withAlphaComponent(0.45).setFill()
                NSRect(x: drawRect.maxX - 0.5, y: 6, width: 1, height: h - 12).fill()
            }

            var textPadL: CGFloat = 8
            if tab.isPinned {
                let dotRect = CGRect(x: drawRect.minX + 7, y: floor(h / 2) - 3, width: 6, height: 6)
                tabAccent.setFill()
                NSBezierPath(ovalIn: dotRect).fill()
                textPadL = 17
            } else if tab.customColorHex != nil {
                let dotRect = CGRect(x: drawRect.minX + 7, y: floor(h / 2) - 2.5, width: 5, height: 5)
                tabAccent.setFill()
                NSBezierPath(ovalIn: dotRect).fill()
                textPadL = 16
            }

            if settings.showUnsavedDot && tab.isEdited {
                let editRect = CGRect(x: drawRect.minX + textPadL, y: floor(h / 2) - 2.5, width: 5, height: 5)
                NSColor.systemOrange.setFill()
                NSBezierPath(ovalIn: editRect).fill()
                textPadL += 8
            }

            let closeSize: CGFloat = 15
            let rightReserved: CGFloat = tab.isPinned ? 7 : (closeSize + 9)
            let textMaxW = max(18, drawRect.width - textPadL - rightReserved)

            let fontSize = settings.tabFontSize
            var font = tab.isActive ? NSFont.systemFont(ofSize: fontSize, weight: .semibold) : NSFont.systemFont(ofSize: fontSize, weight: .regular)
            if tab.isMinimized {
                font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
            }
            let textColor: NSColor
            if tab.isMinimized {
                textColor = NSColor.tertiaryLabelColor
            } else if tab.isActive {
                textColor = NSColor.labelColor
            } else {
                textColor = NSColor.secondaryLabelColor
            }

            let pStyle = NSMutableParagraphStyle()
            pStyle.lineBreakMode = .byTruncatingTail
            pStyle.alignment = .left

            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: textColor,
                .paragraphStyle: pStyle,
            ]
            let lineH = fontSize + 3
            let textRect = CGRect(x: drawRect.minX + textPadL, y: floor((h - lineH) / 2), width: textMaxW, height: lineH)
            (tab.displayTitle as NSString).draw(in: textRect, withAttributes: attrs)

            if !tab.isPinned {
                let cx = drawRect.maxX - closeSize - 5
                let cy = floor((h - closeSize) / 2)
                let closeRect = CGRect(x: cx, y: cy, width: closeSize, height: closeSize)
                if isHoverClose {
                    NSColor.systemRed.withAlphaComponent(0.16).setFill()
                    NSBezierPath(roundedRect: closeRect, xRadius: 4, yRadius: 4).fill()
                }
                let closeAttrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                    .foregroundColor: isHoverClose ? NSColor.systemRed : NSColor.tertiaryLabelColor,
                ]
                let xStr = "×" as NSString
                let xSize = xStr.size(withAttributes: closeAttrs)
                xStr.draw(at: CGPoint(x: closeRect.midX - xSize.width / 2, y: closeRect.midY - xSize.height / 2 - 0.5), withAttributes: closeAttrs)
            }
        }

        // "+" new document button
        if hoverKind == .newButton {
            NSColor.labelColor.withAlphaComponent(0.08).setFill()
            NSBezierPath(roundedRect: layout.newBtnRect, xRadius: 4.5, yRadius: 4.5).fill()
        }
        let plusAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let plusStr = "+" as NSString
        let plusSize = plusStr.size(withAttributes: plusAttrs)
        plusStr.draw(at: CGPoint(x: layout.newBtnRect.midX - plusSize.width / 2, y: layout.newBtnRect.midY - plusSize.height / 2 - 0.5), withAttributes: plusAttrs)

        // Quick search button
        if hoverKind == .searchButton {
            NSColor.labelColor.withAlphaComponent(0.08).setFill()
            NSBezierPath(roundedRect: layout.searchBtnRect, xRadius: 4.5, yRadius: 4.5).fill()
        }
        if let searchImg = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "搜索标签") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)
            let img = searchImg.withSymbolConfiguration(cfg) ?? searchImg
            img.isTemplate = true
            let sRect = CGRect(x: layout.searchBtnRect.midX - 6, y: layout.searchBtnRect.midY - 6, width: 12, height: 12)
            NSColor.secondaryLabelColor.set()
            img.draw(in: sRect, from: .zero, operation: .sourceOver, fraction: 0.85)
        }

        // "▾" dropdown button
        if hoverKind == .dropdown {
            NSColor.labelColor.withAlphaComponent(0.08).setFill()
            NSBezierPath(roundedRect: layout.dropdownRect, xRadius: 4.5, yRadius: 4.5).fill()
        }
        let dropLabel = (tabs.count > maxVisible) ? "\(tabs.count)▾" : "▾"
        let dropAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let dropStr = dropLabel as NSString
        let dropSize = dropStr.size(withAttributes: dropAttrs)
        dropStr.draw(at: CGPoint(x: layout.dropdownRect.midX - dropSize.width / 2, y: layout.dropdownRect.midY - dropSize.height / 2), withAttributes: dropAttrs)

        // Left & right edge resize grip indicators
        let leftGripAlpha: CGFloat = ((resizeActive && resizeIsLeft) || hoverKind == .resizeLeft) ? 0.65 : 0.20
        NSColor.secondaryLabelColor.withAlphaComponent(leftGripAlpha).setFill()
        let leftGripRect = CGRect(x: 2.0, y: floor((h - 12) / 2), width: 1.5, height: 12)
        NSBezierPath(roundedRect: leftGripRect, xRadius: 0.75, yRadius: 0.75).fill()

        let rightGripAlpha: CGFloat = ((resizeActive && !resizeIsLeft) || hoverKind == .resizeRight) ? 0.65 : 0.20
        NSColor.secondaryLabelColor.withAlphaComponent(rightGripAlpha).setFill()
        let rightGripRect = CGRect(x: bounds.width - 3.5, y: floor((h - 12) / 2), width: 1.5, height: 12)
        NSBezierPath(roundedRect: rightGripRect, xRadius: 0.75, yRadius: 0.75).fill()
    }

    // MARK: - Mouse & Menu Events

    private func hitTestRegion(at point: CGPoint) -> HitRegion? {
        return hitRegions.first(where: { $0.rect.contains(point) })
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let hit = hitTestRegion(at: p)
        let newKind = hit?.kind
        let newIdx = hit?.tabIndex ?? -1
        if newKind == .resizeLeft || newKind == .resizeRight {
            NSCursor.resizeLeftRight.set()
        } else if hoverKind == .resizeLeft || hoverKind == .resizeRight {
            NSCursor.arrow.set()
        }
        if newKind != hoverKind || newIdx != hoverIndex {
            hoverKind = newKind
            hoverIndex = newIdx
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if (hoverKind == .resizeLeft || hoverKind == .resizeRight) && !resizeActive {
            NSCursor.arrow.set()
        }
        if hoverKind != nil {
            hoverKind = nil
            hoverIndex = -1
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let hit = hitTestRegion(at: p) else {
            dragKey = nil
            resizeActive = false
            return
        }
        if hit.kind == .resizeLeft || hit.kind == .resizeRight {
            resizeActive = true
            resizeIsLeft = (hit.kind == .resizeLeft)
            resizeDidMove = false
            resizeLastScreenX = NSEvent.mouseLocation.x
            dragKey = nil
            needsDisplay = true
            return
        }
        guard hit.kind == .tab, hit.tabIndex < tabs.count else {
            dragKey = nil
            return
        }
        let tab = tabs[hit.tabIndex]
        dragKey = tab.stableKey
        dragStartX = p.x
        dragCurrentX = p.x
        dragActive = false
        dragIsPinned = tab.isPinned
    }

    override func mouseDragged(with event: NSEvent) {
        if resizeActive {
            let curX = NSEvent.mouseLocation.x
            let dx = curX - resizeLastScreenX
            resizeLastScreenX = curX
            if abs(dx) > 0.2 {
                resizeDidMove = true
                delegate?.tabBarDidResizeEdge(isLeft: resizeIsLeft, deltaX: dx, commit: false)
            }
            return
        }
        guard let key = dragKey else { return }
        let p = convert(event.locationInWindow, from: nil)
        dragCurrentX = p.x
        if !dragActive && abs(p.x - dragStartX) >= 8 {
            dragActive = true
            needsDisplay = true
        }
        guard dragActive else { return }

        if let targetHit = hitRegions.first(where: { $0.kind == .tab && p.x >= $0.rect.minX && p.x <= $0.rect.maxX }),
           targetHit.tabIndex < tabs.count {
            let targetTab = tabs[targetHit.tabIndex]
            if targetTab.stableKey != key && targetTab.isPinned == dragIsPinned {
                if delegate?.tabBarDidReorder(fromKey: key, toKey: targetTab.stableKey) == true {
                    dragStartX = p.x
                }
            }
        } else {
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        if resizeActive {
            let shouldCommit = resizeDidMove
            resizeActive = false
            resizeDidMove = false
            NSCursor.arrow.set()
            if shouldCommit {
                delegate?.tabBarDidResizeEdge(isLeft: resizeIsLeft, deltaX: 0, commit: true)
            }
            needsDisplay = true
            return
        }
        if dragActive {
            dragKey = nil
            dragActive = false
            needsDisplay = true
            return
        }
        dragKey = nil

        let p = convert(event.locationInWindow, from: nil)
        let hit = hitTestRegion(at: p)

        if event.clickCount == 2 {
            if let hit = hit, hit.kind == .tab, hit.tabIndex < tabs.count {
                if settings.doubleClickToClose && !tabs[hit.tabIndex].isPinned {
                    delegate?.tabBarDidCloseTab(tabs[hit.tabIndex])
                    return
                }
            } else if hit == nil && settings.doubleClickBlankToNew {
                delegate?.tabBarDidRequestNewDocument()
                return
            }
        }

        guard let hit = hit else { return }

        switch hit.kind {
        case .resizeLeft, .resizeRight:
            break
        case .close:
            if hit.tabIndex >= 0 && hit.tabIndex < tabs.count {
                delegate?.tabBarDidCloseTab(tabs[hit.tabIndex])
            }
        case .tab:
            if hit.tabIndex >= 0 && hit.tabIndex < tabs.count {
                delegate?.tabBarDidSelectTab(tabs[hit.tabIndex])
            }
        case .newButton:
            delegate?.tabBarDidRequestNewDocument()
        case .searchButton:
            delegate?.tabBarDidRequestQuickSearch()
        case .dropdown:
            showAllTabsMenu(at: CGPoint(x: hit.rect.minX, y: bounds.height + 2))
        }
    }

    override func otherMouseUp(with event: NSEvent) {
        guard event.buttonNumber == 2 else { return }
        let p = convert(event.locationInWindow, from: nil)
        if let hit = hitTestRegion(at: p), (hit.kind == .tab || hit.kind == .close), hit.tabIndex < tabs.count {
            let tab = tabs[hit.tabIndex]
            if !tab.isPinned {
                delegate?.tabBarDidCloseTab(tab)
            }
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let hit = hitTestRegion(at: p), (hit.kind == .tab || hit.kind == .close), hit.tabIndex < tabs.count {
            showContextMenu(for: hit.tabIndex, at: p)
        } else {
            showAllTabsMenu(at: p)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        scrollAccumulator += delta
        let threshold: CGFloat = 18.0
        if abs(scrollAccumulator) >= threshold {
            let steps = Int(scrollAccumulator / threshold)
            scrollAccumulator -= CGFloat(steps) * threshold
            delegate?.tabBarDidScroll(delta: steps > 0 ? -1 : 1)
        }
    }

    // MARK: - Native NSMenu (stableKey payloads avoid TOCTOU index drift)

    private func resolveTab(from sender: NSMenuItem) -> OfficeTabItem? {
        guard let ref = sender.representedObject as? MenuTabRef else { return nil }
        return tabs.first(where: { $0.stableKey == ref.stableKey })
    }

    private func appendStyleAndAppItems(to menu: NSMenu) {
        menu.addItem(.separator())

        let saveAllItem = NSMenuItem(title: "保存全部文档", action: #selector(onSaveAll), keyEquivalent: "")
        saveAllItem.target = self
        menu.addItem(saveAllItem)

        let closeAllItem = NSMenuItem(title: "关闭全部非固定标签", action: #selector(onCloseAll), keyEquivalent: "")
        closeAllItem.target = self
        closeAllItem.isEnabled = tabs.contains { !$0.isPinned }
        menu.addItem(closeAllItem)

        menu.addItem(.separator())

        // Recent files submenu
        let recentMenu = NSMenu()
        if recentDocs.isEmpty {
            let emptyItem = NSMenuItem(title: "暂无最近文档", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            recentMenu.addItem(emptyItem)
        } else {
            for doc in recentDocs {
                let item = NSMenuItem(title: doc.title, action: #selector(onOpenRecent(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = MenuRecentRef(path: doc.path)
                item.toolTip = doc.path
                recentMenu.addItem(item)
            }
        }
        let recentRoot = NSMenuItem(title: "最近打开的文档", action: nil, keyEquivalent: "")
        recentRoot.submenu = recentMenu
        menu.addItem(recentRoot)

        // Sessions submenu
        let sessionMenu = NSMenu()
        let saveSessionItem = NSMenuItem(title: "保存当前标签为工作区…", action: #selector(onSaveSession), keyEquivalent: "")
        saveSessionItem.target = self
        sessionMenu.addItem(saveSessionItem)
        if !sessions.isEmpty {
            sessionMenu.addItem(.separator())
            for sess in sessions {
                let item = NSMenuItem(title: "\(sess.name) (\(sess.docs.count))", action: #selector(onRestoreSession(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = MenuSessionRef(session: sess)
                sessionMenu.addItem(item)
            }
        }
        let sessionRoot = NSMenuItem(title: "工作区会话", action: nil, keyEquivalent: "")
        sessionRoot.submenu = sessionMenu
        menu.addItem(sessionRoot)

        menu.addItem(.separator())

        let insetItem = NSMenuItem(title: "样式：标题栏嵌入", action: #selector(onSelectOverlayStyle), keyEquivalent: "")
        insetItem.target = self
        insetItem.state = (currentStyle == .titlebarOverlay) ? .on : .off
        menu.addItem(insetItem)

        let pillItem = NSMenuItem(title: "样式：悬浮胶囊", action: #selector(onSelectPillStyle), keyEquivalent: "")
        pillItem.target = self
        pillItem.state = (currentStyle == .floatingPill) ? .on : .off
        menu.addItem(pillItem)

        let settingsItem = NSMenuItem(title: "偏好设置…", action: #selector(onOpenSettings), keyEquivalent: "")
        settingsItem.target = self
        menu.addItem(settingsItem)
    }

    private func showAllTabsMenu(at point: CGPoint) {
        let menu = NSMenu()
        for tab in tabs {
            var prefix = ""
            if tab.isPinned { prefix += "[固定] " }
            if tab.isMinimized { prefix += "[最小化] " }
            if tab.isEdited { prefix += "● " }
            let item = NSMenuItem(title: prefix + tab.displayTitle, action: #selector(onSelectMenuTab(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = MenuTabRef(stableKey: tab.stableKey)
            item.state = tab.isActive ? .on : .off
            menu.addItem(item)
        }
        appendStyleAndAppItems(to: menu)
        menu.popUp(positioning: nil, at: point, in: self)
    }

    private func showContextMenu(for idx: Int, at point: CGPoint) {
        let tab = tabs[idx]
        let key = tab.stableKey
        let menu = NSMenu()

        let pinItem = NSMenuItem(title: tab.isPinned ? "取消固定" : "固定标签", action: #selector(onCtxPin(_:)), keyEquivalent: "")
        pinItem.target = self
        pinItem.representedObject = MenuTabRef(stableKey: key)
        menu.addItem(pinItem)

        let aliasItem = NSMenuItem(title: "设置显示别名…", action: #selector(onCtxAlias(_:)), keyEquivalent: "")
        aliasItem.target = self
        aliasItem.representedObject = MenuTabRef(stableKey: key)
        menu.addItem(aliasItem)

        let colorMenu = NSMenu()
        for tag in TabColorTag.allCases {
            let cItem = NSMenuItem(title: tag.displayName, action: #selector(onCtxColor(_:)), keyEquivalent: "")
            cItem.target = self
            cItem.representedObject = MenuTabRef(stableKey: key, colorHex: tag.rawValue.isEmpty ? nil : tag.rawValue)
            cItem.state = (tab.customColorHex ?? "") == tag.rawValue ? .on : .off
            colorMenu.addItem(cItem)
        }
        let colorRoot = NSMenuItem(title: "标签颜色", action: nil, keyEquivalent: "")
        colorRoot.submenu = colorMenu
        menu.addItem(colorRoot)

        menu.addItem(.separator())

        let closeItem = NSMenuItem(title: "关闭此标签", action: #selector(onCtxClose(_:)), keyEquivalent: "")
        closeItem.target = self
        closeItem.representedObject = MenuTabRef(stableKey: key)
        menu.addItem(closeItem)

        let hasOthers = tabs.contains { $0.stableKey != key && !$0.isPinned }
        let closeOthers = NSMenuItem(title: "关闭其他标签", action: #selector(onCtxCloseOthers(_:)), keyEquivalent: "")
        closeOthers.target = self
        closeOthers.representedObject = MenuTabRef(stableKey: key)
        closeOthers.isEnabled = hasOthers
        menu.addItem(closeOthers)

        let hasRight = tabs.enumerated().contains { $0.offset > idx && !$0.element.isPinned }
        let closeRight = NSMenuItem(title: "关闭右侧标签", action: #selector(onCtxCloseRight(_:)), keyEquivalent: "")
        closeRight.target = self
        closeRight.representedObject = MenuTabRef(stableKey: key)
        closeRight.isEnabled = hasRight
        menu.addItem(closeRight)

        menu.addItem(.separator())

        let copyTitle = NSMenuItem(title: "复制文档标题", action: #selector(onCtxCopyTitle(_:)), keyEquivalent: "")
        copyTitle.target = self
        copyTitle.representedObject = MenuTabRef(stableKey: key)
        menu.addItem(copyTitle)

        let copyPath = NSMenuItem(title: "复制文件路径", action: #selector(onCtxCopyPath(_:)), keyEquivalent: "")
        copyPath.target = self
        copyPath.representedObject = MenuTabRef(stableKey: key)
        copyPath.isEnabled = (tab.documentPath != nil)
        menu.addItem(copyPath)

        let revealItem = NSMenuItem(title: "在访达中显示", action: #selector(onCtxReveal(_:)), keyEquivalent: "")
        revealItem.target = self
        revealItem.representedObject = MenuTabRef(stableKey: key)
        revealItem.isEnabled = (tab.documentPath != nil)
        menu.addItem(revealItem)

        appendStyleAndAppItems(to: menu)

        menu.popUp(positioning: nil, at: point, in: self)
    }

    @objc private func onSelectMenuTab(_ sender: NSMenuItem) {
        if let tab = resolveTab(from: sender) { delegate?.tabBarDidSelectTab(tab) }
    }

    @objc private func onCtxPin(_ sender: NSMenuItem) {
        if let tab = resolveTab(from: sender) { delegate?.tabBarDidTogglePin(tab) }
    }

    @objc private func onCtxAlias(_ sender: NSMenuItem) {
        if let tab = resolveTab(from: sender) { delegate?.tabBarDidRequestAlias(tab) }
    }

    @objc private func onCtxColor(_ sender: NSMenuItem) {
        guard let ref = sender.representedObject as? MenuTabRef,
              let tab = tabs.first(where: { $0.stableKey == ref.stableKey }) else { return }
        delegate?.tabBarDidSetColor(tab, colorHex: ref.colorHex)
    }

    @objc private func onCtxClose(_ sender: NSMenuItem) {
        if let tab = resolveTab(from: sender) { delegate?.tabBarDidCloseTab(tab) }
    }

    @objc private func onCtxCloseOthers(_ sender: NSMenuItem) {
        guard let ref = sender.representedObject as? MenuTabRef else { return }
        let targets = tabs.filter { $0.stableKey != ref.stableKey && !$0.isPinned }
        if !targets.isEmpty { delegate?.tabBarDidCloseTabs(targets) }
    }

    @objc private func onCtxCloseRight(_ sender: NSMenuItem) {
        guard let ref = sender.representedObject as? MenuTabRef,
              let idx = tabs.firstIndex(where: { $0.stableKey == ref.stableKey }) else { return }
        let targets = tabs.enumerated().compactMap { ($0.offset > idx && !$0.element.isPinned) ? $0.element : nil }
        if !targets.isEmpty { delegate?.tabBarDidCloseTabs(targets) }
    }

    @objc private func onCloseAll() {
        let targets = tabs.filter { !$0.isPinned }
        if !targets.isEmpty { delegate?.tabBarDidCloseTabs(targets) }
    }

    @objc private func onSaveAll() {
        delegate?.tabBarDidSaveAllTabs()
    }

    @objc private func onCtxCopyTitle(_ sender: NSMenuItem) {
        if let tab = resolveTab(from: sender) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(tab.title, forType: .string)
        }
    }

    @objc private func onCtxCopyPath(_ sender: NSMenuItem) {
        if let tab = resolveTab(from: sender), let path = tab.documentPath {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(path, forType: .string)
        }
    }

    @objc private func onCtxReveal(_ sender: NSMenuItem) {
        if let tab = resolveTab(from: sender), let path = tab.documentPath {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        }
    }

    @objc private func onOpenRecent(_ sender: NSMenuItem) {
        if let ref = sender.representedObject as? MenuRecentRef {
            delegate?.tabBarDidOpenRecent(ref.path)
        }
    }

    @objc private func onSaveSession() {
        delegate?.tabBarDidRequestSaveSession()
    }

    @objc private func onRestoreSession(_ sender: NSMenuItem) {
        if let ref = sender.representedObject as? MenuSessionRef {
            delegate?.tabBarDidRequestRestoreSession(ref.session)
        }
    }

    @objc private func onSelectOverlayStyle() {
        delegate?.tabBarDidChangeStyle(.titlebarOverlay)
    }

    @objc private func onSelectPillStyle() {
        delegate?.tabBarDidChangeStyle(.floatingPill)
    }

    @objc private func onOpenSettings() {
        delegate?.tabBarDidRequestOpenSettings()
    }
}
