import Cocoa
import ApplicationServices

enum BarStyle: String, Codable, CaseIterable {
    case titlebarOverlay = "titlebarOverlay"
    case floatingPill = "floatingPill"

    var displayName: String {
        switch self {
        case .titlebarOverlay: return "标题栏嵌入"
        case .floatingPill: return "悬浮胶囊"
        }
    }
}

enum MenuBarIconMode: String, Codable, CaseIterable {
    case hidden = "hidden"
    case whenOfficeRunning = "whenOfficeRunning"
    case always = "always"

    var displayName: String {
        switch self {
        case .hidden: return "隐藏菜单栏图标"
        case .whenOfficeRunning: return "仅在运行 Office 时显示"
        case .always: return "始终显示"
        }
    }
}

enum TabWidthMode: String, Codable, CaseIterable {
    case smart
    case compact = "compact"
    case normal = "normal"
    case wide = "wide"

    var minWidth: CGFloat {
        switch self {
        case .smart: return 76
        case .compact: return 68
        case .normal: return 90
        case .wide: return 120
        }
    }

    var maxWidth: CGFloat {
        switch self {
        case .smart: return 250
        case .compact: return 140
        case .normal: return 200
        case .wide: return 260
        }
    }

    var displayName: String {
        switch self {
        case .smart: return "智能"
        case .compact: return "紧凑"
        case .normal: return "标准"
        case .wide: return "宽敞"
        }
    }
}

enum ShortcutModifier: String, Codable, CaseIterable {
    case control = "control"
    case controlOption = "controlOption"
    case commandOption = "commandOption"
    case disabled = "disabled"

    var displayName: String {
        switch self {
        case .control: return "⌃ Control + 1~9"
        case .controlOption: return "⌃⌥ Control+Option + 1~9"
        case .commandOption: return "⌘⌥ Command+Option + 1~9"
        case .disabled: return "禁用数字快捷键"
        }
    }
}

enum TabColorTag: String, CaseIterable {
    case none = ""
    case red = "#E04F5F"
    case orange = "#E67E22"
    case yellow = "#D4AC0D"
    case green = "#27AE60"
    case blue = "#2E86C1"
    case purple = "#8E44AD"

    var displayName: String {
        switch self {
        case .none: return "默认"
        case .red: return "红色"
        case .orange: return "橙色"
        case .yellow: return "黄色"
        case .green: return "绿色"
        case .blue: return "蓝色"
        case .purple: return "紫色"
        }
    }

    var nsColor: NSColor? {
        guard !rawValue.isEmpty else { return nil }
        return NSColor(hex: rawValue)
    }
}

extension NSColor {
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let val = UInt64(s, radix: 16) else { return nil }
        let r = CGFloat((val >> 16) & 0xFF) / 255.0
        let g = CGFloat((val >> 8) & 0xFF) / 255.0
        let b = CGFloat(val & 0xFF) / 255.0
        self.init(calibratedRed: r, green: g, blue: b, alpha: 1.0)
    }
}

struct OfficeAppTheme: Equatable {
    let bundleID: String
    let name: String
    let symbolName: String
    let accentColor: NSColor

    static let all: [String: OfficeAppTheme] = [
        "com.microsoft.Excel": OfficeAppTheme(
            bundleID: "com.microsoft.Excel",
            name: "Excel",
            symbolName: "tablecells.fill",
            accentColor: NSColor(calibratedRed: 0.129, green: 0.451, blue: 0.275, alpha: 1.0)
        ),
        "com.microsoft.Word": OfficeAppTheme(
            bundleID: "com.microsoft.Word",
            name: "Word",
            symbolName: "doc.text.fill",
            accentColor: NSColor(calibratedRed: 0.169, green: 0.341, blue: 0.604, alpha: 1.0)
        ),
        "com.microsoft.Powerpoint": OfficeAppTheme(
            bundleID: "com.microsoft.Powerpoint",
            name: "PowerPoint",
            symbolName: "play.rectangle.fill",
            accentColor: NSColor(calibratedRed: 0.824, green: 0.278, blue: 0.149, alpha: 1.0)
        ),
    ]
}

struct OfficeTabItem {
    let id: CGWindowID
    let stableKey: String
    let element: AXUIElement
    let title: String
    var displayTitle: String
    var group: String? = nil
    var customGroup: String? = nil
    let isActive: Bool
    let isMinimized: Bool
    let isFullScreen: Bool
    let isPinned: Bool
    let isEdited: Bool
    let customColorHex: String?
    let frame: CGRect
    let documentPath: String?

    var snapshotSignature: String {
        "\(id)|\(stableKey)|\(displayTitle)|\(group ?? "")|\(isActive)|\(isMinimized)|\(isPinned)|\(isEdited)|\(customColorHex ?? "")"
    }
}

struct RecentDoc: Codable, Equatable {
    let path: String
    let title: String
    let lastOpened: Date
}

struct SessionDoc: Codable, Equatable {
    let bundleID: String
    let path: String?
    let title: String
}

struct TabSession: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var createdAt: Date
    var docs: [SessionDoc]
}

enum TabModifier: String, CaseIterable {
    case control = "⌃", controlOption = "⌃⌥", commandOption = "⌘⌥", command = "⌘", disabled = "禁用"

    func matches(ctrl: Bool, alt: Bool, cmd: Bool) -> Bool {
        switch self {
        case .control: return ctrl && !alt && !cmd
        case .controlOption: return ctrl && alt && !cmd
        case .commandOption: return !ctrl && alt && cmd
        case .command: return !ctrl && !alt && cmd
        case .disabled: return false
        }
    }

    static let standard: [Self] = [.control, .controlOption, .commandOption, .disabled]
    static let hide: [Self] = [.controlOption, .command, .disabled]
}
