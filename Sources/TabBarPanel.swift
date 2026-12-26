import Cocoa

protocol TabBarPanelDelegate: AnyObject {
    var previousTab: OfficeTabItem? { get }
    var lastClosedPath: String? { get }
    func tabBarDidSelectPrevious()
    func tabBarDidReopen()
    func tabBarDidRequestGroup(_ tab: OfficeTabItem)
    func tabBarDidSelectTab(_ tab: OfficeTabItem)
    func tabBarDidCloseTab(_ tab: OfficeTabItem)
    func tabBarDidCloseTabs(_ tabs: [OfficeTabItem])
    func tabBarDidSaveAllTabs()
    func tabBarDidTogglePin(_ tab: OfficeTabItem)
    func tabBarDidRequestAlias(_ tab: OfficeTabItem)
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
        case resizeLeft, resizeRight, close, tab, newButton, searchButton, dropdown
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
    private let flatBackdropView = NSView()
    private var effectView: NSVisualEffectView?
    private let borderLayer = CAShapeLayer()
    private let contentViewImpl = TabBarContentView()
    private var currentBackdropStyle: BarStyle?
    private var lastBorderKey: (CGSize, CGFloat, Bool) = (.zero, 0, false)

    weak var tabDelegate: TabBarPanelDelegate? {
        didSet { contentViewImpl.delegate = tabDelegate }
    }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 28),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .ignoresCycle, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        acceptsMouseMovedEvents = true

        flatBackdropView.wantsLayer = true
        flatBackdropView.layer?.masksToBounds = true
        contentViewImpl.wantsLayer = true
        contentViewImpl.autoresizingMask = [.width, .height]

        borderLayer.fillColor = NSColor.clear.cgColor
        borderLayer.lineWidth = 1.0

        installBackdrop(for: .titlebarOverlay)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private func installBackdrop(for style: BarStyle) {
        guard currentBackdropStyle != style else { return }
        currentBackdropStyle = style
        contentViewImpl.removeFromSuperview()
        borderLayer.removeFromSuperlayer()

        let host: NSView
        if style == .floatingPill {
            let ev = effectView ?? {
                let v = NSVisualEffectView()
                v.wantsLayer = true
                v.blendingMode = .behindWindow
                v.state = .active
                v.material = .popover
                v.layer?.masksToBounds = true
                effectView = v
                return v
            }()
            host = ev
        } else {
            // Release NSVisualEffectView when in titlebarOverlay to avoid behind-window blur backdrop memory
            effectView = nil
            host = flatBackdropView
        }

        host.addSubview(contentViewImpl)
        host.layer?.addSublayer(borderLayer)
        contentView = host
    }

    func clearSnapshot() { contentViewImpl.clearSnapshot() }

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

        installBackdrop(for: style)

        let isFloating = (style == .floatingPill)
        hasShadow = isFloating
        let radius: CGFloat = isFloating ? 10.0 : 6.0

        let bounds = CGRect(origin: .zero, size: cocoaFrame.size)
        if let host = contentView {
            host.frame = bounds
            host.layer?.cornerRadius = radius
            host.layer?.maskedCorners = [
                .layerMinXMinYCorner, .layerMaxXMinYCorner,
                .layerMinXMaxYCorner, .layerMaxXMaxYCorner
            ]
            if !isFloating {
                effectiveAppearance.performAsCurrentDrawingAppearance {
                    host.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(1).cgColor
                }
            }
        }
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
        let key = (bounds.size, radius, isFloating)
        if key.0 != lastBorderKey.0 || key.1 != lastBorderKey.1 {
            borderLayer.frame = bounds
            borderLayer.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
        lastBorderKey = key
        effectiveAppearance.performAsCurrentDrawingAppearance {
            borderLayer.strokeColor = NSColor.separatorColor.withAlphaComponent(isFloating ? 0.55 : 0.25).cgColor
        }
    }
}

final class TabBarContentView: NSView, NSViewToolTipOwner {
    static let cursorStart: CGFloat = 10 + 20 + 6

    private static let truncatingParagraph: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingMiddle
        p.alignment = .left
        return p
    }()

    private static let plusAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 14, weight: .regular),
        .foregroundColor: NSColor.secondaryLabelColor,
    ]
    private static let dropAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 11, weight: .medium),
        .foregroundColor: NSColor.secondaryLabelColor,
    ]
    private static let closeFont = NSFont.systemFont(ofSize: 12, weight: .medium)

    weak var delegate: TabBarPanelDelegate?

    private var theme: OfficeAppTheme = OfficeAppTheme.all["com.microsoft.Excel"]!
    private var tabs: [OfficeTabItem] = []
    private var recentDocs: [RecentDoc] = []
    private var sessions: [TabSession] = []
    private var scrollOffset: Int = 0
    private var maxVisible: Int = 1
    private var currentStyle: BarStyle = .titlebarOverlay
    private var settings: SettingsStore = .shared

    private var badgeImageCache: [String: NSImage] = [:]
    private lazy var searchIcon: NSImage? = {
        guard let sym = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "搜索标签") else { return nil }
        let img = sym.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)) ?? sym
        img.isTemplate = true
        return img
    }()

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

    func clearSnapshot() {
        tabs = []
        recentDocs = []
        sessions = []
        cachedLayout = nil
        hitRegions = []
        tabRectsCache = []
        removeAllToolTips()
        dragKey = nil
        dragActive = false
        hoverIndex = -1
        hoverKind = nil
        scrollAccumulator = 0
    }

    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let ta = trackingArea { removeTrackingArea(ta) }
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
        let layout = computeLayout()
        cachedLayout = layout
        hitRegions = layout.regions
        tabRectsCache = layout.tabRects
        rebuildTooltips(tabRects: layout.tabRects)
        needsDisplay = true
    }

    private func cachedBadgeImage(for theme: OfficeAppTheme) -> NSImage? {
        if let cached = badgeImageCache[theme.bundleID] { return cached }
        guard let sym = NSImage(systemSymbolName: theme.symbolName, accessibilityDescription: theme.name) else { return nil }
        let img = sym.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)) ?? sym
        img.isTemplate = true
        let tint = NSImage(size: img.size, flipped: false) { r in
            NSColor.white.set()
            img.draw(in: r)
            r.fill(using: .sourceAtop)
            return true
        }
        badgeImageCache[theme.bundleID] = tint
        return tint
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
        var lines = [tab.displayTitle != tab.title ? "\(tab.displayTitle) (\(tab.title))" : tab.title]
        if let path = tab.documentPath { lines.append(path) }
        var badges: [String] = []
        if let group = tab.customGroup ?? tab.group { lines.append("分组 · " + group) }
        if tab.isPinned { badges.append("已固定") }
        if tab.isEdited { badges.append("未保存") }
        if tab.isMinimized { badges.append("已最小化") }
        if !badges.isEmpty { lines.append(badges.joined(separator: " · ")) }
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
        let availW = max(1, w - cursorStart - newBtnW - searchBtnW - dropdownW - 8 - rightPadding)

        let startIdx = max(0, min(scrollOffset, max(0, tabs.count - 1)))
        let endIdx = min(tabs.count - 1, startIdx + max(1, maxVisible) - 1)
        let visible = Array(tabs.dropFirst(startIdx).prefix(max(1, maxVisible)))
        let widths = TabPresentation.widths(visible, space: availW, mode: settings.tabWidthMode, fontSize: settings.tabFontSize)

        var regions: [HitRegion] = [
            HitRegion(kind: .resizeLeft, tabIndex: -1, rect: CGRect(x: 0, y: 0, width: 6, height: h)),
            HitRegion(kind: .resizeRight, tabIndex: -1, rect: CGRect(x: w - 6, y: 0, width: 6, height: h)),
        ]
        var tabRects: [(Int, CGRect)] = []
        var cursorX = cursorStart

        if !tabs.isEmpty && startIdx <= endIdx {
            for i in startIdx...endIdx {
                let tabW = widths[i - startIdx]
                let tabRect = CGRect(x: cursorX, y: 0, width: tabW, height: h)
                tabRects.append((i, tabRect))
                if !tabs[i].isPinned {
                    let closeSize: CGFloat = 15
                    let cx = tabRect.maxX - closeSize - 5
                    regions.append(HitRegion(kind: .close, tabIndex: i, rect: CGRect(x: cx - 2, y: 0, width: closeSize + 4, height: h)))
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
        theme.accentColor.setFill()
        NSBezierPath(roundedRect: layout.badgeRect, xRadius: 5, yRadius: 5).fill()
        if let badgeImg = cachedBadgeImage(for: theme) {
            let iconSize: CGFloat = 12
            let iconRect = CGRect(
                x: layout.badgeRect.midX - iconSize / 2,
                y: layout.badgeRect.midY - iconSize / 2,
                width: iconSize,
                height: iconSize
            )
            badgeImg.draw(in: iconRect)
        }

        let fontSize = settings.tabFontSize
        let regularFont = NSFont.systemFont(ofSize: fontSize, weight: .regular)
        let activeFont = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let lineH = fontSize + 3

        // Tabs
        for (idx, tabRect) in layout.tabRects {
            guard idx >= 0 && idx < tabs.count else { continue }
            let tab = tabs[idx]
            let isHoverTab = (hoverKind == .tab && hoverIndex == idx)
            let isHoverClose = (hoverKind == .close && hoverIndex == idx)
            let isDragged = (dragActive && dragKey == tab.stableKey)

            let customCol = tab.customColorHex.flatMap { NSColor(hex: $0) }
            let tabAccent = customCol ?? theme.accentColor

            var drawRect = tabRect
            if isDragged {
                drawRect.origin.x += max(-24, min(24, dragCurrentX - dragStartX))
            }

            let cardRect = CGRect(x: drawRect.minX + 1.5, y: 2.5, width: drawRect.width - 3, height: h - 5)
            if isDragged {
                tabAccent.withAlphaComponent(0.22).setFill()
                NSBezierPath(roundedRect: cardRect, xRadius: 5.5, yRadius: 5.5).fill()
            } else if tab.isActive {
                tabAccent.withAlphaComponent(0.15).setFill()
                NSBezierPath(roundedRect: cardRect, xRadius: 5.5, yRadius: 5.5).fill()
                tabAccent.setFill()
                NSBezierPath(roundedRect: CGRect(x: drawRect.minX + 6, y: h - 2.5, width: drawRect.width - 12, height: 2), xRadius: 1, yRadius: 1).fill()
            } else if let customCol = customCol {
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

            if let group = tab.group, idx == scrollOffset || tabs[idx-1].group != group {
                tabAccent.withAlphaComponent(0.8).setFill()
                NSBezierPath(roundedRect: CGRect(x: drawRect.minX, y: 6, width: 2, height: h-12), xRadius: 1, yRadius: 1).fill()
            }
            if isDragged {
                tabAccent.setFill()
                let edge = dragCurrentX >= dragStartX ? tabRect.maxX - 2 : tabRect.minX
                NSRect(x: edge, y: 2, width: 2, height: h-4).fill()
            }
            var textPadL: CGFloat = 8
            if tab.isPinned {
                tabAccent.setFill()
                NSBezierPath(ovalIn: CGRect(x: drawRect.minX + 7, y: floor(h / 2) - 3, width: 6, height: 6)).fill()
                textPadL = 17
            } else if tab.customColorHex != nil {
                tabAccent.setFill()
                NSBezierPath(ovalIn: CGRect(x: drawRect.minX + 7, y: floor(h / 2) - 2.5, width: 5, height: 5)).fill()
                textPadL = 16
            }

            if settings.showUnsavedDot && tab.isEdited {
                NSColor.windowBackgroundColor.setFill()
                NSBezierPath(ovalIn: CGRect(x: drawRect.minX + textPadL - 1, y: floor(h / 2) - 3.5, width: 7, height: 7)).fill()
                NSColor.systemOrange.setFill()
                NSBezierPath(ovalIn: CGRect(x: drawRect.minX + textPadL, y: floor(h / 2) - 2.5, width: 5, height: 5)).fill()
                textPadL += 8
            }

            let closeSize: CGFloat = 15
            let rightReserved: CGFloat = tab.isPinned ? 7 : (closeSize + 9)
            let textMaxW = max(18, drawRect.width - textPadL - rightReserved)

            var font = tab.isActive ? activeFont : regularFont
            if tab.isMinimized {
                font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
            }
            let textColor: NSColor = tab.isMinimized ? .tertiaryLabelColor : (tab.isActive ? .labelColor : .secondaryLabelColor)

            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: textColor,
                .paragraphStyle: Self.truncatingParagraph,
            ]
            let textRect = CGRect(x: drawRect.minX + textPadL, y: floor((h - lineH) / 2), width: textMaxW, height: lineH)
            (tab.displayTitle as NSString).draw(in: textRect, withAttributes: attrs)

            if !tab.isPinned {
                let closeRect = CGRect(x: drawRect.maxX - closeSize - 5, y: floor((h - closeSize) / 2), width: closeSize, height: closeSize)
                if isHoverClose {
                    NSColor.systemRed.withAlphaComponent(0.16).setFill()
                    NSBezierPath(roundedRect: closeRect, xRadius: 4, yRadius: 4).fill()
                }
                let closeAttrs: [NSAttributedString.Key: Any] = [
                    .font: Self.closeFont,
                    .foregroundColor: isHoverClose ? NSColor.systemRed : NSColor.tertiaryLabelColor,
                ]
                let xStr = "×" as NSString
                let xSize = xStr.size(withAttributes: closeAttrs)
                xStr.draw(at: CGPoint(x: closeRect.midX - xSize.width / 2, y: closeRect.midY - xSize.height / 2 - 0.5), withAttributes: closeAttrs)
            }
        }

        if let first = layout.tabRects.first, let last = layout.tabRects.last {
            let fade = NSGradient(starting: NSColor.windowBackgroundColor.withAlphaComponent(0.9), ending: .clear)
            if first.index > 0 {
                fade?.draw(in: CGRect(x: first.rect.minX, y: 2, width: 10, height: h-4), angle: 0)
            }
            if last.index < tabs.count - 1 {
                fade?.draw(in: CGRect(x: last.rect.maxX-9, y: 2, width: 9, height: h-4), angle: 180)
            }
        }
        // "+" new document button
        if hoverKind == .newButton {
            NSColor.labelColor.withAlphaComponent(0.08).setFill()
            NSBezierPath(roundedRect: layout.newBtnRect, xRadius: 4.5, yRadius: 4.5).fill()
        }
        let plusStr = "+" as NSString
        let plusSize = plusStr.size(withAttributes: Self.plusAttrs)
        plusStr.draw(at: CGPoint(x: layout.newBtnRect.midX - plusSize.width / 2, y: layout.newBtnRect.midY - plusSize.height / 2 - 0.5), withAttributes: Self.plusAttrs)

        // Quick search button
        if hoverKind == .searchButton {
            NSColor.labelColor.withAlphaComponent(0.08).setFill()
            NSBezierPath(roundedRect: layout.searchBtnRect, xRadius: 4.5, yRadius: 4.5).fill()
        }
        if let img = searchIcon {
            let sRect = CGRect(x: layout.searchBtnRect.midX - 6, y: layout.searchBtnRect.midY - 6, width: 12, height: 12)
            NSColor.secondaryLabelColor.set()
            img.draw(in: sRect, from: .zero, operation: .sourceOver, fraction: 0.85)
        }

        // "▾" dropdown button
        if hoverKind == .dropdown {
            NSColor.labelColor.withAlphaComponent(0.08).setFill()
            NSBezierPath(roundedRect: layout.dropdownRect, xRadius: 4.5, yRadius: 4.5).fill()
        }
        let dropStr = ((tabs.count > maxVisible) ? "\(tabs.count)▾" : "▾") as NSString
        let dropSize = dropStr.size(withAttributes: Self.dropAttrs)
        dropStr.draw(at: CGPoint(x: layout.dropdownRect.midX - dropSize.width / 2, y: layout.dropdownRect.midY - dropSize.height / 2), withAttributes: Self.dropAttrs)

        // Left & right edge resize grip indicators
        let leftGripAlpha: CGFloat = ((resizeActive && resizeIsLeft) || hoverKind == .resizeLeft) ? 0.65 : 0.20
        NSColor.secondaryLabelColor.withAlphaComponent(leftGripAlpha).setFill()
        NSBezierPath(roundedRect: CGRect(x: 2.0, y: floor((h - 12) / 2), width: 1.5, height: 12), xRadius: 0.75, yRadius: 0.75).fill()

        let rightGripAlpha: CGFloat = ((resizeActive && !resizeIsLeft) || hoverKind == .resizeRight) ? 0.65 : 0.20
        NSColor.secondaryLabelColor.withAlphaComponent(rightGripAlpha).setFill()
        NSBezierPath(roundedRect: CGRect(x: bounds.width - 3.5, y: floor((h - 12) / 2), width: 1.5, height: 12), xRadius: 0.75, yRadius: 0.75).fill()
    }

    // MARK: - Mouse & Menu Events

    private func hitTestRegion(at point: CGPoint) -> HitRegion? {
        hitRegions.first(where: { $0.rect.contains(point) })
    }

    override func mouseMoved(with event: NSEvent) {
        let hit = hitTestRegion(at: convert(event.locationInWindow, from: nil))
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
            if targetTab.stableKey != key && targetTab.isPinned == dragIsPinned,
               delegate?.tabBarDidReorder(fromKey: key, toKey: targetTab.stableKey) == true {
                dragStartX = p.x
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
            if shouldCommit { delegate?.tabBarDidResizeEdge(isLeft: resizeIsLeft, deltaX: 0, commit: true) }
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
        case .resizeLeft, .resizeRight: break
        case .close where hit.tabIndex >= 0 && hit.tabIndex < tabs.count:
            delegate?.tabBarDidCloseTab(tabs[hit.tabIndex])
        case .tab where hit.tabIndex >= 0 && hit.tabIndex < tabs.count:
            delegate?.tabBarDidSelectTab(tabs[hit.tabIndex])
        case .newButton:
            delegate?.tabBarDidRequestNewDocument()
        case .searchButton:
            delegate?.tabBarDidRequestQuickSearch()
        case .dropdown:
            showAllTabsMenu(at: CGPoint(x: hit.rect.minX, y: bounds.height + 2))
        default: break
        }
    }

    override func otherMouseUp(with event: NSEvent) {
        guard event.buttonNumber == 2 else { return }
        let p = convert(event.locationInWindow, from: nil)
        if let hit = hitTestRegion(at: p), (hit.kind == .tab || hit.kind == .close), hit.tabIndex < tabs.count,
           !tabs[hit.tabIndex].isPinned {
            delegate?.tabBarDidCloseTab(tabs[hit.tabIndex])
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
            delegate?.tabBarDidScroll(delta: -steps)
        }
    }

    // MARK: - Native NSMenu (stableKey payloads avoid TOCTOU index drift)

    @discardableResult
    private func addMenuItem(
        to menu: NSMenu,
        title: String,
        action: Selector? = nil,
        represented: Any? = nil,
        state: NSControl.StateValue = .off,
        enabled: Bool = true,
        toolTip: String? = nil,
        submenu: NSMenu? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        if action != nil { item.target = self }
        item.representedObject = represented
        item.state = state
        item.isEnabled = enabled
        item.toolTip = toolTip
        item.submenu = submenu
        menu.addItem(item)
        return item
    }

    private func resolveTab(from sender: NSMenuItem) -> OfficeTabItem? {
        guard let ref = sender.representedObject as? MenuTabRef else { return nil }
        return tabs.first(where: { $0.stableKey == ref.stableKey })
    }

    private func appendStyleAndAppItems(to menu: NSMenu) {
        menu.addItem(.separator())
        if let prev = delegate?.previousTab {
            addMenuItem(to: menu, title: "返回上次使用的标签", action: #selector(onPrevious), toolTip: prev.displayTitle)
        }
        if let path = delegate?.lastClosedPath {
            let hint = settings.reopenShortcut ? "  ⇧⌘T" : ""
            addMenuItem(to: menu, title: "重新打开关闭的标签" + hint, action: #selector(onReopen), toolTip: path)
        }
        let groups = NSMenu()
        for mode in TabGrouping.allCases {
            addMenuItem(to: groups, title: mode.rawValue, action: #selector(onGrouping(_:)), represented: mode.rawValue,
                        state: settings.grouping == mode ? .on : .off)
        }
        addMenuItem(to: groups, title: "优先切换到上次使用的标签", action: #selector(onToggleRecent),
                    state: settings.recentSwitch ? .on : .off)
        addMenuItem(to: menu, title: "分组与切换", submenu: groups)
        addMenuItem(to: menu, title: "保存全部文档", action: #selector(onSaveAll))
        addMenuItem(to: menu, title: "关闭全部非固定标签", action: #selector(onCloseAll), enabled: tabs.contains { !$0.isPinned })
        menu.addItem(.separator())

        let recentMenu = NSMenu()
        if recentDocs.isEmpty {
            addMenuItem(to: recentMenu, title: "暂无最近文档", enabled: false)
        } else {
            for doc in recentDocs {
                addMenuItem(to: recentMenu, title: doc.title, action: #selector(onOpenRecent(_:)), represented: MenuRecentRef(path: doc.path), toolTip: doc.path)
            }
        }
        addMenuItem(to: menu, title: "最近打开的文档", submenu: recentMenu)

        let sessionMenu = NSMenu()
        addMenuItem(to: sessionMenu, title: "保存当前标签为工作区…", action: #selector(onSaveSession))
        if !sessions.isEmpty {
            sessionMenu.addItem(.separator())
            for sess in sessions {
                addMenuItem(to: sessionMenu, title: "\(sess.name) (\(sess.docs.count))", action: #selector(onRestoreSession(_:)), represented: MenuSessionRef(session: sess))
            }
        }
        addMenuItem(to: menu, title: "工作区会话", submenu: sessionMenu)

        menu.addItem(.separator())
        addMenuItem(to: menu, title: "样式：标题栏嵌入", action: #selector(onSelectOverlayStyle), state: currentStyle == .titlebarOverlay ? .on : .off)
        addMenuItem(to: menu, title: "样式：悬浮胶囊", action: #selector(onSelectPillStyle), state: currentStyle == .floatingPill ? .on : .off)
        addMenuItem(to: menu, title: "偏好设置…", action: #selector(onOpenSettings))
    }

    private func showAllTabsMenu(at point: CGPoint) {
        let menu = NSMenu()
        var lastGroup: String?
        for tab in tabs {
            if let group = tab.group, group != lastGroup {
                addMenuItem(to: menu, title: "▾ " + group, enabled: false)
                lastGroup = group
            }
            var prefix = ""
            if tab.isPinned { prefix += "[固定] " }
            if tab.isMinimized { prefix += "[最小化] " }
            if tab.isEdited { prefix += "● " }
            addMenuItem(to: menu, title: prefix + tab.displayTitle, action: #selector(onSelectMenuTab(_:)), represented: MenuTabRef(stableKey: tab.stableKey), state: tab.isActive ? .on : .off)
        }
        appendStyleAndAppItems(to: menu)
        menu.popUp(positioning: nil, at: point, in: self)
    }

    private func showContextMenu(for idx: Int, at point: CGPoint) {
        let tab = tabs[idx]
        let key = tab.stableKey
        let ref = MenuTabRef(stableKey: key)
        let menu = NSMenu()

        addMenuItem(to: menu, title: tab.isPinned ? "取消固定" : "固定标签", action: #selector(onCtxPin(_:)), represented: ref)
        addMenuItem(to: menu, title: "设置显示别名…", action: #selector(onCtxAlias(_:)), represented: ref)

        addMenuItem(to: menu, title: "设置分组…", action: #selector(onGroup(_:)), represented: ref)
        let colorMenu = NSMenu()
        for tag in TabColorTag.allCases {
            let colorRef = MenuTabRef(stableKey: key, colorHex: tag.rawValue.isEmpty ? nil : tag.rawValue)
            addMenuItem(to: colorMenu, title: tag.displayName, action: #selector(onCtxColor(_:)), represented: colorRef, state: (tab.customColorHex ?? "") == tag.rawValue ? .on : .off)
        }
        addMenuItem(to: menu, title: "标签颜色", submenu: colorMenu)

        menu.addItem(.separator())
        addMenuItem(to: menu, title: "关闭此标签", action: #selector(onCtxClose(_:)), represented: ref)
        addMenuItem(to: menu, title: "关闭其他标签", action: #selector(onCtxCloseOthers(_:)), represented: ref, enabled: tabs.contains { $0.stableKey != key && !$0.isPinned })
        addMenuItem(to: menu, title: "关闭右侧标签", action: #selector(onCtxCloseRight(_:)), represented: ref, enabled: tabs.enumerated().contains { $0.offset > idx && !$0.element.isPinned })

        menu.addItem(.separator())
        addMenuItem(to: menu, title: "复制文档标题", action: #selector(onCtxCopyTitle(_:)), represented: ref)
        for part in PathPart.allCases {
            addMenuItem(to: menu, title: part.rawValue, action: #selector(onCtxCopyPath(_:)), represented: ref, enabled: tab.documentPath != nil)
        }
        addMenuItem(to: menu, title: "在访达中显示", action: #selector(onCtxReveal(_:)), represented: ref, enabled: tab.documentPath != nil)

        appendStyleAndAppItems(to: menu)
        menu.popUp(positioning: nil, at: point, in: self)
    }

    @objc private func onSelectMenuTab(_ sender: NSMenuItem) {
        if let tab = resolveTab(from: sender) { delegate?.tabBarDidSelectTab(tab) }
    }

    @objc private func onPrevious() { delegate?.tabBarDidSelectPrevious() }
    @objc private func onReopen() { delegate?.tabBarDidReopen() }
    @objc private func onToggleRecent() { settings.recentSwitch.toggle() }
    @objc private func onGrouping(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let mode = TabGrouping(rawValue: raw) { settings.grouping = mode }
    }
    @objc private func onGroup(_ sender: NSMenuItem) {
        if let tab = resolveTab(from: sender) { delegate?.tabBarDidRequestGroup(tab) }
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

    @objc private func onSaveAll() { delegate?.tabBarDidSaveAllTabs() }

    @objc private func onCtxCopyTitle(_ sender: NSMenuItem) {
        if let tab = resolveTab(from: sender) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(tab.title, forType: .string)
        }
    }

    @objc private func onCtxCopyPath(_ sender: NSMenuItem) {
        if let tab = resolveTab(from: sender), let path = tab.documentPath, let part = PathPart(rawValue: sender.title) {
            if !part.copy(path, to: .general) { NSSound.beep() }
        }
    }

    @objc private func onCtxReveal(_ sender: NSMenuItem) {
        if let tab = resolveTab(from: sender), let path = tab.documentPath {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        }
    }

    @objc private func onOpenRecent(_ sender: NSMenuItem) {
        if let ref = sender.representedObject as? MenuRecentRef { delegate?.tabBarDidOpenRecent(ref.path) }
    }

    @objc private func onSaveSession() { delegate?.tabBarDidRequestSaveSession() }

    @objc private func onRestoreSession(_ sender: NSMenuItem) {
        if let ref = sender.representedObject as? MenuSessionRef { delegate?.tabBarDidRequestRestoreSession(ref.session) }
    }

    @objc private func onSelectOverlayStyle() { delegate?.tabBarDidChangeStyle(.titlebarOverlay) }
    @objc private func onSelectPillStyle() { delegate?.tabBarDidChangeStyle(.floatingPill) }
    @objc private func onOpenSettings() { delegate?.tabBarDidRequestOpenSettings() }
}
