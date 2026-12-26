import Cocoa

// Keep window activity separate from persistent ordering and Office's recent files.
struct TabHistory {
    private var open: [CGWindowID: String] = [:]
    private var order: [CGWindowID] = []
    private var recent: [CGWindowID] = []
    private(set) var closed: [String] = []

    mutating func observe(_ tabs: [OfficeTabItem], present: Set<CGWindowID>, recordFocus: Bool) {
        // A transient AX failure or filtered window must not look like a close.
        let removed = order.filter { !present.contains($0) }
        let ids = tabs.map(\.id)
        let visible = Set(ids)
        order = ids + order.filter { present.contains($0) && !visible.contains($0) }
        let gone = removed.compactMap { open.removeValue(forKey: $0) }
        for tab in tabs {
            if let path = tab.documentPath { open[tab.id] = path }
        }
        let paths = Set(open.values)
        closed.removeAll { paths.contains($0) }
        for path in gone where !paths.contains(path) && !closed.contains(path) {
            closed.insert(path, at: 0)
        }
        closed = Array(closed.prefix(20))
        recent.removeAll { !present.contains($0) }
        if recordFocus, let focused = tabs.first(where: { $0.isActive && !$0.isMinimized }) {
            recent.removeAll { $0 == focused.id }
            recent.insert(focused.id, at: 0)
        }
    }

    func previous(in tabs: [OfficeTabItem]) -> OfficeTabItem? {
        for id in recent {
            if let tab = tabs.first(where: { $0.id == id && !$0.isActive }) { return tab }
        }
        return nil
    }

    mutating func forget(_ path: String) { closed.removeAll { $0 == path } }
}

enum TabGrouping: String, CaseIterable {
    case none = "不分组", folder = "按目录分组", custom = "自定义分组"
}

enum TabPresentation {
    static func arrange(_ source: [OfficeTabItem], grouping: TabGrouping) -> [OfficeTabItem] {
        var tabs = source
        let duplicates = Dictionary(grouping: tabs.indices) { tabs[$0].displayTitle.lowercased() }
        for indices in duplicates.values where indices.count > 1 {
            let parents = indices.map { i in
                tabs[i].documentPath.map { URL(fileURLWithPath: $0).deletingLastPathComponent().pathComponents } ?? []
            }
            for (j, i) in indices.enumerated() {
                let parts = parents[j]
                let repeated = parents.filter { $0 == parts }.count > 1
                var depth = 1
                while !repeated && depth < parts.count && parents.indices.contains(where: {
                    $0 != j && parents[$0].suffix(depth) == parts.suffix(depth)
                }) { depth += 1 }
                let suffix = parts.suffix(depth).joined(separator: "/")
                let number = repeated ? " #\(j + 1)" : ""
                tabs[i].displayTitle += (suffix.isEmpty ? "" : " · " + suffix) + number
            }
        }
        guard grouping != .none else { return tabs }
        let keys = tabs.map { tab -> String in
            if tab.isPinned { return "固定" }
            if grouping == .custom { return tab.customGroup ?? "未分组" }
            return tab.documentPath.map { URL(fileURLWithPath: $0).deletingLastPathComponent().path } ?? "未保存"
        }
        var order: [String] = []
        var buckets: [String: [OfficeTabItem]] = [:]
        for (index, var tab) in tabs.enumerated() {
            let key = keys[index]
            let bucket = (tab.isPinned ? "pin:" : "group:") + key
            if buckets[bucket] == nil { order.append(bucket) }
            tab.group = key
            buckets[bucket, default: []].append(tab)
        }
        return order.flatMap { buckets[$0] ?? [] }
    }

    static func widths(_ tabs: [OfficeTabItem], space: CGFloat, mode: TabWidthMode, fontSize: CGFloat) -> [CGFloat] {
        guard !tabs.isEmpty else { return [] }
        let equal = floor(space / CGFloat(tabs.count))
        guard mode == .smart else { return Array(repeating: min(mode.maxWidth, equal), count: tabs.count) }
        let minimum = tabs.map { min(equal, $0.isPinned ? 58 : mode.minWidth) }
        // Reserve the active font for every tab so switching does not move the hit targets.
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let desired = tabs.enumerated().map { i, tab -> CGFloat in
            let text = ceil((tab.displayTitle as NSString).size(withAttributes: [.font: font]).width)
            return max(minimum[i], min(tab.isPinned ? 112 : mode.maxWidth, text + (tab.isPinned ? 32 : 48)))
        }
        let base = minimum.reduce(0,+)
        let scale = min(1, max(0, space - base) / max(1, desired.reduce(0,+) - base))
        return desired.indices.map { floor(minimum[$0] + scale * (desired[$0] - minimum[$0])) }
    }
}

struct SearchIndex {
    private let text: String
    private let latin: String
    private let initials: String

    init(_ labels: [String], path: String?) {
        let title = labels.joined(separator: " ").lowercased()
        text = title + " " + (path?.lowercased() ?? "")
        let converted = title.applyingTransform(.toLatin, reverse: false)?
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")) ?? title
        let words = converted.split { !$0.isLetter && !$0.isNumber }
        latin = words.joined()
        initials = String(words.compactMap(\.first))
    }

    func matches(_ query: String) -> Bool {
        let tokens = query.lowercased().split(whereSeparator: { $0.isWhitespace })
        if tokens.count > 1 && tokens.allSatisfy({ $0.count == 1 && $0.first?.isASCII == true }) {
            let typed = tokens.joined()
            return text.contains(typed) || latin.contains(typed) || initials.contains(typed)
        }
        return tokens.allSatisfy {
            text.contains($0) || latin.contains($0) || initials.contains($0)
        }
    }
}

enum PathPart: String, CaseIterable {
    case path = "复制文件路径", name = "复制文件名", parent = "复制所在目录"
    func copy(_ path: String, to pasteboard: NSPasteboard) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setString(value(path), forType: .string)
    }

    func value(_ path: String) -> String {
        switch self {
        case .path: return path
        case .name: return URL(fileURLWithPath: path).lastPathComponent
        case .parent: return URL(fileURLWithPath: path).deletingLastPathComponent().path
        }
    }
}
