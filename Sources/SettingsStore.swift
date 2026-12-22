import Cocoa
import ServiceManagement

final class SettingsStore {
    static let shared = SettingsStore()

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let isEnabled = "isEnabled"
        static let barStyle = "barStyle"
        static let syncWindowFrame = "syncWindowFrame"
        static let doubleClickToClose = "doubleClickToClose"
        static let doubleClickBlankToNew = "doubleClickBlankToNew"
        static let showUnsavedDot = "showUnsavedDot"
        static let showFilePathTooltip = "showFilePathTooltip"
        static let tabWidthMode = "tabWidthMode"
        static let tabFontSize = "tabFontSize"
        static let numberShortcutModifier = "numberShortcutModifier"
        static let enableQuickSearchShortcut = "enableQuickSearchShortcut"
        static let titlebarLeftInset = "titlebarLeftInset"
        static let titlebarRightInset = "titlebarRightInset"
        static let titlebarLeftInsetsByApp = "titlebarLeftInsetsByApp"
        static let titlebarRightInsetsByApp = "titlebarRightInsetsByApp"
        static let autoAvoidTitlebarButtons = "autoAvoidTitlebarButtons"
        static let disabledBundleIDs = "disabledBundleIDs"
        static let enableHideShortcut = "enableHideShortcut"
        static let menuBarIconMode = "menuBarIconMode"
        static let autoQuitWhenOfficeExits = "autoQuitWhenOfficeExits"
    }

    var onChange: (() -> Void)?

    var isEnabled: Bool {
        get { defaults.object(forKey: Keys.isEnabled) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Keys.isEnabled); onChange?() }
    }

    var barStyle: BarStyle {
        get {
            guard let raw = defaults.string(forKey: Keys.barStyle),
                  let val = BarStyle(rawValue: raw) else { return .titlebarOverlay }
            return val
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.barStyle); onChange?() }
    }

    var syncWindowFrame: Bool {
        get { defaults.object(forKey: Keys.syncWindowFrame) as? Bool ?? false }
        set { defaults.set(newValue, forKey: Keys.syncWindowFrame); onChange?() }
    }

    var doubleClickToClose: Bool {
        get { defaults.object(forKey: Keys.doubleClickToClose) as? Bool ?? false }
        set { defaults.set(newValue, forKey: Keys.doubleClickToClose); onChange?() }
    }

    var doubleClickBlankToNew: Bool {
        get { defaults.object(forKey: Keys.doubleClickBlankToNew) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Keys.doubleClickBlankToNew); onChange?() }
    }

    var showUnsavedDot: Bool {
        get { defaults.object(forKey: Keys.showUnsavedDot) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Keys.showUnsavedDot); onChange?() }
    }

    var showFilePathTooltip: Bool {
        get { defaults.object(forKey: Keys.showFilePathTooltip) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Keys.showFilePathTooltip); onChange?() }
    }

    var tabWidthMode: TabWidthMode {
        get {
            guard let raw = defaults.string(forKey: Keys.tabWidthMode),
                  let val = TabWidthMode(rawValue: raw) else { return .normal }
            return val
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.tabWidthMode); onChange?() }
    }

    var tabFontSize: CGFloat {
        get {
            let v = defaults.double(forKey: Keys.tabFontSize)
            return v >= 10 ? CGFloat(v) : 12.0
        }
        set { defaults.set(Double(newValue), forKey: Keys.tabFontSize); onChange?() }
    }

    var numberShortcutModifier: ShortcutModifier {
        get {
            guard let raw = defaults.string(forKey: Keys.numberShortcutModifier),
                  let val = ShortcutModifier(rawValue: raw) else { return .control }
            return val
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.numberShortcutModifier); onChange?() }
    }

    var enableQuickSearchShortcut: Bool {
        get { defaults.object(forKey: Keys.enableQuickSearchShortcut) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Keys.enableQuickSearchShortcut); onChange?() }
    }

    var enableHideShortcut: Bool {
        get { defaults.object(forKey: Keys.enableHideShortcut) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Keys.enableHideShortcut); onChange?() }
    }

    var menuBarIconMode: MenuBarIconMode {
        get {
            guard let raw = defaults.string(forKey: Keys.menuBarIconMode),
                  let val = MenuBarIconMode(rawValue: raw) else { return .hidden }
            return val
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.menuBarIconMode); onChange?() }
    }

    var autoQuitWhenOfficeExits: Bool {
        get { defaults.object(forKey: Keys.autoQuitWhenOfficeExits) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Keys.autoQuitWhenOfficeExits); onChange?() }
    }

    func isAppEnabled(bundleID: String) -> Bool {
        let disabled = defaults.stringArray(forKey: Keys.disabledBundleIDs) ?? []
        return !disabled.contains(bundleID)
    }

    func setAppEnabled(_ enabled: Bool, bundleID: String) {
        var disabled = defaults.stringArray(forKey: Keys.disabledBundleIDs) ?? []
        if enabled {
            disabled.removeAll { $0 == bundleID }
        } else if !disabled.contains(bundleID) {
            disabled.append(bundleID)
        }
        defaults.set(disabled, forKey: Keys.disabledBundleIDs)
        onChange?()
    }

    var autoAvoidTitlebarButtons: Bool {
        get { defaults.object(forKey: Keys.autoAvoidTitlebarButtons) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Keys.autoAvoidTitlebarButtons); onChange?() }
    }

    var titlebarLeftInset: CGFloat {
        get {
            guard defaults.object(forKey: Keys.titlebarLeftInset) != nil else { return 280 }
            return CGFloat(defaults.double(forKey: Keys.titlebarLeftInset))
        }
        set { defaults.set(Double(newValue), forKey: Keys.titlebarLeftInset); onChange?() }
    }

    var titlebarRightInset: CGFloat {
        get {
            guard defaults.object(forKey: Keys.titlebarRightInset) != nil else { return 260 }
            return CGFloat(defaults.double(forKey: Keys.titlebarRightInset))
        }
        set { defaults.set(Double(newValue), forKey: Keys.titlebarRightInset); onChange?() }
    }

    func hasCustomLeftInset(for bundleID: String?) -> Bool {
        guard let bid = bundleID,
              let map = defaults.dictionary(forKey: Keys.titlebarLeftInsetsByApp) as? [String: Double] else { return false }
        return map[bid] != nil
    }

    func leftInset(for bundleID: String?) -> CGFloat {
        guard let bid = bundleID,
              let map = defaults.dictionary(forKey: Keys.titlebarLeftInsetsByApp) as? [String: Double],
              let val = map[bid] else {
            return titlebarLeftInset
        }
        return CGFloat(val)
    }

    func setLeftInset(_ value: CGFloat, for bundleID: String, notify: Bool = true) {
        var map = (defaults.dictionary(forKey: Keys.titlebarLeftInsetsByApp) as? [String: Double]) ?? [:]
        map[bundleID] = Double(max(76, min(700, value)))
        defaults.set(map, forKey: Keys.titlebarLeftInsetsByApp)
        if notify {
            onChange?()
        }
    }

    func hasCustomRightInset(for bundleID: String?) -> Bool {
        guard let bid = bundleID,
              let map = defaults.dictionary(forKey: Keys.titlebarRightInsetsByApp) as? [String: Double] else { return false }
        return map[bid] != nil
    }

    func rightInset(for bundleID: String?) -> CGFloat {
        guard let bid = bundleID,
              let map = defaults.dictionary(forKey: Keys.titlebarRightInsetsByApp) as? [String: Double],
              let val = map[bid] else {
            return titlebarRightInset
        }
        return CGFloat(val)
    }

    func setRightInset(_ value: CGFloat, for bundleID: String, notify: Bool = true) {
        var map = (defaults.dictionary(forKey: Keys.titlebarRightInsetsByApp) as? [String: Double]) ?? [:]
        map[bundleID] = Double(max(14, min(700, value)))
        defaults.set(map, forKey: Keys.titlebarRightInsetsByApp)
        if notify {
            onChange?()
        }
    }

    func resetPerAppInsets() {
        defaults.removeObject(forKey: Keys.titlebarLeftInsetsByApp)
        defaults.removeObject(forKey: Keys.titlebarRightInsetsByApp)
        onChange?()
    }

    private static let watcherLabel = "com.local.MacDocTabs.watcher"

    private var watcherPlistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(Self.watcherLabel).plist")
    }

    @discardableResult
    private func runLaunchctl(_ args: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = args
        let errPipe = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errPipe
        do {
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus != 0 {
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                let errMsg = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                NSLog("launchctl failed (\(args.joined(separator: " ")), exit=\(process.terminationStatus)): \(errMsg)")
            }
            return process.terminationStatus
        } catch {
            NSLog("launchctl error (\(args.joined(separator: " "))): \(error)")
            return -1
        }
    }

    var launchOnOfficeOpen: Bool {
        get {
            FileManager.default.fileExists(atPath: watcherPlistURL.path)
        }
        set {
            let uid = getuid()
            let domainTarget = "gui/\(uid)/\(Self.watcherLabel)"
            if newValue {
                let installedPath = "/Applications/MacDocTabs.app/Contents/Helpers/MacDocTabsWatcher"
                let bundledPath = Bundle.main.bundleURL
                    .appendingPathComponent("Contents/Helpers/MacDocTabsWatcher").path
                let watcherPath = FileManager.default.fileExists(atPath: installedPath) ? installedPath : bundledPath

                let launchAgentsDir = watcherPlistURL.deletingLastPathComponent()
                try? FileManager.default.createDirectory(at: launchAgentsDir, withIntermediateDirectories: true)

                let plist: [String: Any] = [
                    "Label": Self.watcherLabel,
                    "ProgramArguments": [watcherPath],
                    "RunAtLoad": true,
                    "KeepAlive": true,
                    "ProcessType": "Background",
                    "LimitLoadToSessionType": "Aqua"
                ]
                do {
                    let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                    try data.write(to: watcherPlistURL, options: .atomic)
                } catch {
                    NSLog("Failed to write watcher plist: \(error)")
                    return
                }

                runLaunchctl(["bootout", domainTarget])
                var bootStatus: Int32 = -1
                for attempt in 0..<5 {
                    bootStatus = runLaunchctl(["bootstrap", "gui/\(uid)", watcherPlistURL.path])
                    if bootStatus == 0 { break }
                    if attempt < 4 {
                        Thread.sleep(forTimeInterval: 0.1)
                    }
                }
                if bootStatus != 0 {
                    try? FileManager.default.removeItem(at: watcherPlistURL)
                    return
                }
                if #available(macOS 13.0, *) {
                    try? SMAppService.mainApp.unregister()
                }
            } else {
                runLaunchctl(["bootout", domainTarget])
                try? FileManager.default.removeItem(at: watcherPlistURL)
            }
        }
    }

    var launchAtLogin: Bool {
        get {
            if #available(macOS 13.0, *) {
                return SMAppService.mainApp.status == .enabled
            }
            return false
        }
        set {
            if #available(macOS 13.0, *) {
                do {
                    if newValue {
                        try SMAppService.mainApp.register()
                        if launchOnOfficeOpen {
                            launchOnOfficeOpen = false
                        }
                    } else {
                        try SMAppService.mainApp.unregister()
                    }
                } catch {
                    NSLog("SMAppService error: \(error)")
                }
            }
        }
    }
}

final class TabPersistenceStore {
    static let shared = TabPersistenceStore()

    private struct PersistedData: Codable {
        var tabOrder: [String: [String]] = [:]
        var pinnedKeys: [String: [String]] = [:]
        var aliases: [String: [String: String]] = [:]
        var colors: [String: [String: String]] = [:]
        var recentFiles: [String: [RecentDoc]] = [:]
        var sessions: [TabSession] = []
    }

    private var data = PersistedData()
    private let fileURL: URL
    private var saveWorkItem: DispatchWorkItem?

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("MacDocTabs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("persistence.json")
        let legacyURL = appSupport.appendingPathComponent("OfficeTabBar/persistence.json")
        if !FileManager.default.fileExists(atPath: self.fileURL.path),
           FileManager.default.fileExists(atPath: legacyURL.path) {
            try? FileManager.default.copyItem(at: legacyURL, to: self.fileURL)
        }
        load()
    }

    private func load() {
        guard let raw = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(PersistedData.self, from: raw) else {
            return
        }
        data = decoded
        // Clean up any previously persisted non-document start-screen keys
        let ignoredKeys: Set<String> = [
            "title:打开新的和最近使用的文件",
            "title:Start",
            "title:New from Template",
            "title:Excel Workbook Gallery",
            "title:Word Document Gallery",
            "title:PowerPoint Presentation Gallery"
        ]
        var cleaned = false
        for (bid, keys) in data.tabOrder {
            let filtered = keys.filter { !ignoredKeys.contains($0) }
            if filtered.count != keys.count {
                data.tabOrder[bid] = filtered
                cleaned = true
            }
        }
        if cleaned {
            scheduleSave()
        }
    }

    private func scheduleSave() {
        saveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.saveNow()
        }
        saveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: item)
    }

    func saveNow() {
        guard let encoded = try? JSONEncoder().encode(data) else { return }
        try? encoded.write(to: fileURL, options: .atomic)
    }

    // MARK: - Order & Pins

    func getOrder(bundleID: String) -> [String] {
        return data.tabOrder[bundleID] ?? []
    }

    func setOrder(bundleID: String, keys: [String]) {
        if data.tabOrder[bundleID] != keys {
            data.tabOrder[bundleID] = keys
            scheduleSave()
        }
    }

    /// Merges currently open tab keys with previously saved order so closed tabs
    /// retain their relative position when reopened.
    func mergeOrder(bundleID: String, openKeys: [String]) -> [String] {
        let existing = data.tabOrder[bundleID] ?? []
        let openSet = Set(openKeys)
        var merged: [String] = []
        var seen = Set<String>()

        for k in existing where !seen.contains(k) {
            merged.append(k)
            seen.insert(k)
        }
        for k in openKeys where !seen.contains(k) {
            merged.append(k)
            seen.insert(k)
        }

        let pinnedSet = Set(data.pinnedKeys[bundleID] ?? [])
        let pinnedMerged = merged.filter { pinnedSet.contains($0) }
        let unpinnedMerged = merged.filter { !pinnedSet.contains($0) }
        var finalOrder = pinnedMerged + unpinnedMerged

        // Cap closed history to avoid unbounded growth while keeping all open keys
        if finalOrder.count > 200 {
            var kept: [String] = []
            var closedCount = 0
            for k in finalOrder {
                if openSet.contains(k) || pinnedSet.contains(k) {
                    kept.append(k)
                } else if closedCount < 150 {
                    kept.append(k)
                    closedCount += 1
                }
            }
            finalOrder = kept
        }

        if data.tabOrder[bundleID] != finalOrder {
            data.tabOrder[bundleID] = finalOrder
            scheduleSave()
        }
        return finalOrder.filter { openSet.contains($0) }
    }

    func isPinned(bundleID: String, key: String) -> Bool {
        return data.pinnedKeys[bundleID]?.contains(key) ?? false
    }

    func togglePin(bundleID: String, key: String) {
        var list = data.pinnedKeys[bundleID] ?? []
        if let idx = list.firstIndex(of: key) {
            list.remove(at: idx)
        } else {
            list.append(key)
        }
        data.pinnedKeys[bundleID] = list
        scheduleSave()
    }

    // MARK: - Aliases & Colors

    func getAlias(bundleID: String, key: String) -> String? {
        return data.aliases[bundleID]?[key]
    }

    func setAlias(bundleID: String, key: String, alias: String?) {
        var map = data.aliases[bundleID] ?? [:]
        let trimmed = alias?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            map.removeValue(forKey: key)
        } else {
            map[key] = trimmed
        }
        data.aliases[bundleID] = map
        scheduleSave()
    }

    func getColorHex(bundleID: String, key: String) -> String? {
        return data.colors[bundleID]?[key]
    }

    func setColorHex(bundleID: String, key: String, hex: String?) {
        var map = data.colors[bundleID] ?? [:]
        if let h = hex, !h.isEmpty {
            map[key] = h
        } else {
            map.removeValue(forKey: key)
        }
        data.colors[bundleID] = map
        scheduleSave()
    }

    // MARK: - Recent Files

    func recordRecent(bundleID: String, path: String, title: String) {
        var list = data.recentFiles[bundleID] ?? []
        if let first = list.first, first.path == path && first.title == title {
            return
        }
        if let idx = list.firstIndex(where: { $0.path == path }) {
            list.remove(at: idx)
        }
        list.insert(RecentDoc(path: path, title: title, lastOpened: Date()), at: 0)
        if list.count > 15 {
            list = Array(list.prefix(15))
        }
        data.recentFiles[bundleID] = list
        scheduleSave()
    }

    func getRecent(bundleID: String) -> [RecentDoc] {
        return data.recentFiles[bundleID] ?? []
    }

    func clearRecent(bundleID: String? = nil) {
        if let bid = bundleID {
            data.recentFiles[bid] = []
        } else {
            data.recentFiles.removeAll()
        }
        scheduleSave()
    }

    // MARK: - Sessions

    func getSessions() -> [TabSession] {
        return data.sessions
    }

    func addSession(_ session: TabSession) {
        data.sessions.insert(session, at: 0)
        scheduleSave()
    }

    func removeSession(id: UUID) {
        data.sessions.removeAll { $0.id == id }
        scheduleSave()
    }
}
