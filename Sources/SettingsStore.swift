import Cocoa
import ServiceManagement

final class SettingsStore {
    static let shared = SettingsStore()
    static let didChangeNotification = Notification.Name("MacDocTabs.SettingsStoreDidChange")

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

    private func notifyChange() {
        onChange?()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    private func bool(_ key: String, default fallback: Bool) -> Bool {
        defaults.object(forKey: key) as? Bool ?? fallback
    }

    private func set(_ value: Any, forKey key: String) {
        defaults.set(value, forKey: key)
        notifyChange()
    }

    private func rawEnum<T: RawRepresentable>(_ key: String, default fallback: T) -> T where T.RawValue == String {
        defaults.string(forKey: key).flatMap(T.init(rawValue:)) ?? fallback
    }

    private func cgFloat(_ key: String, default fallback: CGFloat) -> CGFloat {
        defaults.object(forKey: key) != nil ? CGFloat(defaults.double(forKey: key)) : fallback
    }

    var isEnabled: Bool {
        get { bool(Keys.isEnabled, default: true) }
        set { set(newValue, forKey: Keys.isEnabled) }
    }

    var barStyle: BarStyle {
        get { rawEnum(Keys.barStyle, default: .titlebarOverlay) }
        set { set(newValue.rawValue, forKey: Keys.barStyle) }
    }

    var syncWindowFrame: Bool {
        get { bool(Keys.syncWindowFrame, default: false) }
        set { set(newValue, forKey: Keys.syncWindowFrame) }
    }

    var doubleClickToClose: Bool {
        get { bool(Keys.doubleClickToClose, default: false) }
        set { set(newValue, forKey: Keys.doubleClickToClose) }
    }

    var doubleClickBlankToNew: Bool {
        get { bool(Keys.doubleClickBlankToNew, default: true) }
        set { set(newValue, forKey: Keys.doubleClickBlankToNew) }
    }

    var showUnsavedDot: Bool {
        get { bool(Keys.showUnsavedDot, default: true) }
        set { set(newValue, forKey: Keys.showUnsavedDot) }
    }

    var showFilePathTooltip: Bool {
        get { bool(Keys.showFilePathTooltip, default: true) }
        set { set(newValue, forKey: Keys.showFilePathTooltip) }
    }

    var recentSwitch: Bool {
        get { bool("recentSwitch", default: false) }
        set { set(newValue, forKey: "recentSwitch") }
    }

    var reopenShortcut: Bool {
        get { bool("reopenShortcut", default: true) }
        set { set(newValue, forKey: "reopenShortcut") }
    }

    var grouping: TabGrouping {
        get { rawEnum("tabGrouping", default: .none) }
        set { set(newValue.rawValue, forKey: "tabGrouping") }
    }

    var tabWidthMode: TabWidthMode {
        get { rawEnum(Keys.tabWidthMode, default: .smart) }
        set { set(newValue.rawValue, forKey: Keys.tabWidthMode) }
    }

    var tabFontSize: CGFloat {
        get {
            let v = defaults.double(forKey: Keys.tabFontSize)
            return v >= 10 ? CGFloat(v) : 12.0
        }
        set { set(Double(newValue), forKey: Keys.tabFontSize) }
    }

    var numberShortcutModifier: ShortcutModifier {
        get { rawEnum(Keys.numberShortcutModifier, default: .control) }
        set { set(newValue.rawValue, forKey: Keys.numberShortcutModifier) }
    }

    var searchModifier: TabModifier {
        get { rawEnum("searchModifier", default: bool(Keys.enableQuickSearchShortcut, default: true) ? .control : .disabled) }
        set { set(newValue.rawValue, forKey: "searchModifier") }
    }

    var hideModifier: TabModifier {
        get { rawEnum("hideModifier", default: bool(Keys.enableHideShortcut, default: true) ? .controlOption : .disabled) }
        set { set(newValue.rawValue, forKey: "hideModifier") }
    }

    var cycleModifier: TabModifier {
        get { rawEnum("cycleModifier", default: .control) }
        set { set(newValue.rawValue, forKey: "cycleModifier") }
    }

    var menuBarIconMode: MenuBarIconMode {
        get { rawEnum(Keys.menuBarIconMode, default: .hidden) }
        set { set(newValue.rawValue, forKey: Keys.menuBarIconMode) }
    }

    var autoQuitWhenOfficeExits: Bool {
        get { bool(Keys.autoQuitWhenOfficeExits, default: true) }
        set { set(newValue, forKey: Keys.autoQuitWhenOfficeExits) }
    }

    var autoAvoidTitlebarButtons: Bool {
        get { bool(Keys.autoAvoidTitlebarButtons, default: true) }
        set { set(newValue, forKey: Keys.autoAvoidTitlebarButtons) }
    }

    var titlebarLeftInset: CGFloat {
        get { cgFloat(Keys.titlebarLeftInset, default: 280) }
        set { set(Double(newValue), forKey: Keys.titlebarLeftInset) }
    }

    var titlebarRightInset: CGFloat {
        get { cgFloat(Keys.titlebarRightInset, default: 260) }
        set { set(Double(newValue), forKey: Keys.titlebarRightInset) }
    }

    func isAppEnabled(bundleID: String) -> Bool {
        !(defaults.stringArray(forKey: Keys.disabledBundleIDs) ?? []).contains(bundleID)
    }

    func setAppEnabled(_ enabled: Bool, bundleID: String) {
        var disabled = defaults.stringArray(forKey: Keys.disabledBundleIDs) ?? []
        if enabled {
            disabled.removeAll { $0 == bundleID }
        } else if !disabled.contains(bundleID) {
            disabled.append(bundleID)
        }
        set(disabled, forKey: Keys.disabledBundleIDs)
    }

    private func perAppInsetMap(forKey key: String) -> [String: Double] {
        defaults.dictionary(forKey: key) as? [String: Double] ?? [:]
    }

    private func setPerAppInset(_ value: CGFloat, minVal: CGFloat, for bundleID: String, key: String, notify: Bool) {
        var map = perAppInsetMap(forKey: key)
        map[bundleID] = Double(max(minVal, min(700, value)))
        defaults.set(map, forKey: key)
        if notify { notifyChange() }
    }

    func hasCustomLeftInset(for bundleID: String?) -> Bool {
        bundleID.flatMap { perAppInsetMap(forKey: Keys.titlebarLeftInsetsByApp)[$0] } != nil
    }

    func leftInset(for bundleID: String?) -> CGFloat {
        bundleID.flatMap { perAppInsetMap(forKey: Keys.titlebarLeftInsetsByApp)[$0] }.map { CGFloat($0) } ?? titlebarLeftInset
    }

    func setLeftInset(_ value: CGFloat, for bundleID: String, notify: Bool = true) {
        setPerAppInset(value, minVal: 76, for: bundleID, key: Keys.titlebarLeftInsetsByApp, notify: notify)
    }

    func hasCustomRightInset(for bundleID: String?) -> Bool {
        bundleID.flatMap { perAppInsetMap(forKey: Keys.titlebarRightInsetsByApp)[$0] } != nil
    }

    func rightInset(for bundleID: String?) -> CGFloat {
        bundleID.flatMap { perAppInsetMap(forKey: Keys.titlebarRightInsetsByApp)[$0] }.map { CGFloat($0) } ?? titlebarRightInset
    }

    func setRightInset(_ value: CGFloat, for bundleID: String, notify: Bool = true) {
        setPerAppInset(value, minVal: 14, for: bundleID, key: Keys.titlebarRightInsetsByApp, notify: notify)
    }

    func resetPerAppInsets() {
        defaults.removeObject(forKey: Keys.titlebarLeftInsetsByApp)
        defaults.removeObject(forKey: Keys.titlebarRightInsetsByApp)
        notifyChange()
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
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            let done = DispatchSemaphore(value: 0)
            process.terminationHandler = { _ in done.signal() }
            try process.run()
            if done.wait(timeout: .now() + 5) == .timedOut {
                if process.isRunning { process.terminate() }
                return -1
            }
            return process.terminationStatus
        } catch {
            NSLog("launchctl error (\(args.joined(separator: " "))): \(error)")
            return -1
        }
    }

    var launchOnOfficeOpen: Bool {
        get { FileManager.default.fileExists(atPath: watcherPlistURL.path) }
        set {
            let uid = getuid()
            let domainTarget = "gui/\(uid)/\(Self.watcherLabel)"
            if newValue {
                let bundledPath = Bundle.main.bundleURL
                    .appendingPathComponent("Contents/Helpers/MacDocTabsWatcher").path
                let fallbackPath = "/Applications/MacDocTabs.app/Contents/Helpers/MacDocTabsWatcher"
                let watcherPath = FileManager.default.fileExists(atPath: bundledPath) ? bundledPath : fallbackPath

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
                    if attempt < 4 { Thread.sleep(forTimeInterval: 0.1) }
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
            if newValue && launchOnOfficeOpen {
                launchOnOfficeOpen = false
            }
            if #available(macOS 13.0, *) {
                do {
                    if newValue {
                        try SMAppService.mainApp.register()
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
        var groups: [String: [String: String]]?
        var aliases: [String: [String: String]] = [:]
        var colors: [String: [String: String]] = [:]
        var recentFiles: [String: [RecentDoc]] = [:]
        var sessions: [TabSession] = []
    }

    private var data = PersistedData()
    private let fileURL: URL
    private var saveWorkItem: DispatchWorkItem?

    private let writer = DispatchQueue(label: "MacDocTabs.persistence", qos: .utility)

    init(fileURL: URL) {
        self.fileURL = fileURL
        load()
    }

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("MacDocTabs", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            NSLog("MacDocTabs: failed to create app support dir: \(error)")
        }
        self.fileURL = dir.appendingPathComponent("persistence.json")
        let legacyURL = appSupport.appendingPathComponent("OfficeTabBar/persistence.json")
        if !FileManager.default.fileExists(atPath: self.fileURL.path),
           FileManager.default.fileExists(atPath: legacyURL.path) {
            do {
                try FileManager.default.copyItem(at: legacyURL, to: self.fileURL)
            } catch {
                NSLog("MacDocTabs: failed to migrate legacy persistence: \(error)")
            }
        }
        load()
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            data = try JSONDecoder().decode(PersistedData.self, from: Data(contentsOf: fileURL))
        } catch {
            let stamp = Int(Date().timeIntervalSince1970)
            let backupURL = fileURL.deletingLastPathComponent().appendingPathComponent("persistence.corrupt.\(stamp).json")
            do {
                try FileManager.default.copyItem(at: fileURL, to: backupURL)
                NSLog("MacDocTabs: corrupt persistence.json backed up to %@: \(error)", backupURL.lastPathComponent)
            } catch {
                NSLog("MacDocTabs: failed to decode persistence.json and failed to back it up: \(error)")
            }
            return
        }

        let ignoredKeys = Set(AXWindowManager.ignoredBackstageTitles.map { "title:\($0)" })
        var cleaned = false
        for (bid, keys) in data.tabOrder {
            let filtered = keys.filter { !ignoredKeys.contains($0) }
            if filtered.count != keys.count {
                data.tabOrder[bid] = filtered
                cleaned = true
            }
        }
        if cleaned { scheduleSave() }
    }

    private func scheduleSave() {
        saveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.enqueueWrite() }
        saveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: item)
    }

    private func enqueueWrite() {
        writer.async { [data, fileURL] in
            do {
                try JSONEncoder().encode(data).write(to: fileURL, options: .atomic)
            } catch {
                NSLog("MacDocTabs: failed to write persistence.json: \(error)")
            }
        }
    }

    func saveNow() {
        saveWorkItem?.cancel()
        enqueueWrite()
        writer.sync {}
    }

    func group(_ id: String, _ key: String) -> String? { data.groups?[id]?[key] }

    func setGroup(_ id: String, _ key: String, _ name: String) {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if data.groups == nil { data.groups = [:] }
        data.groups?[id, default: [:]][key] = value.isEmpty ? nil : value
        scheduleSave()
    }

    func migrateKey(bundleID id: String, from old: String, to new: String) {
        guard old != new else { return }
        func replacing(_ list: [String]) -> [String] {
            guard list.contains(old) else { return list }
            return list.filter { $0 != new }.map { $0 == old ? new : $0 }
        }
        data.tabOrder[id] = replacing(data.tabOrder[id] ?? [])
        data.pinnedKeys[id] = replacing(data.pinnedKeys[id] ?? [])
        if let group = data.groups?[id]?.removeValue(forKey: old) {
            data.groups?[id, default: [:]][new] = group
        }
        if let alias = data.aliases[id]?.removeValue(forKey: old) {
            data.aliases[id, default: [:]][new] = alias
        }
        if let color = data.colors[id]?.removeValue(forKey: old) {
            data.colors[id, default: [:]][new] = color
        }
        scheduleSave()
    }

    // MARK: - Order & Pins

    func getOrder(bundleID: String) -> [String] { data.tabOrder[bundleID] ?? [] }

    func setOrder(bundleID: String, keys: [String]) {
        guard data.tabOrder[bundleID] != keys else { return }
        data.tabOrder[bundleID] = keys
        scheduleSave()
    }

    func mergeOrder(bundleID: String, openKeys: [String]) -> [String] {
        let existing = data.tabOrder[bundleID] ?? []
        let openSet = Set(openKeys)
        var merged: [String] = []
        var seen = Set<String>()

        for k in existing + openKeys where seen.insert(k).inserted {
            merged.append(k)
        }

        let pinnedSet = Set(data.pinnedKeys[bundleID] ?? [])
        var finalOrder = merged.filter { pinnedSet.contains($0) } + merged.filter { !pinnedSet.contains($0) }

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

    func pinnedSet(bundleID: String) -> Set<String> { Set(data.pinnedKeys[bundleID] ?? []) }
    func isPinned(bundleID: String, key: String) -> Bool { data.pinnedKeys[bundleID]?.contains(key) ?? false }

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

    func getAlias(bundleID: String, key: String) -> String? { data.aliases[bundleID]?[key] }

    func setAlias(bundleID: String, key: String, alias: String?) {
        var map = data.aliases[bundleID] ?? [:]
        let trimmed = alias?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        map[key] = trimmed.isEmpty ? nil : trimmed
        data.aliases[bundleID] = map
        scheduleSave()
    }

    func getColorHex(bundleID: String, key: String) -> String? { data.colors[bundleID]?[key] }

    func setColorHex(bundleID: String, key: String, hex: String?) {
        var map = data.colors[bundleID] ?? [:]
        map[key] = (hex?.isEmpty == false) ? hex : nil
        data.colors[bundleID] = map
        scheduleSave()
    }

    // MARK: - Recent Files

    func recordRecent(bundleID: String, path: String, title: String) {
        var list = data.recentFiles[bundleID] ?? []
        if let first = list.first, first.path == path && first.title == title { return }
        list.removeAll { $0.path == path }
        list.insert(RecentDoc(path: path, title: title, lastOpened: Date()), at: 0)
        if list.count > 15 { list = Array(list.prefix(15)) }
        data.recentFiles[bundleID] = list
        scheduleSave()
    }

    func getRecent(bundleID: String) -> [RecentDoc] { data.recentFiles[bundleID] ?? [] }

    func clearRecent(bundleID: String? = nil) {
        if let bid = bundleID {
            data.recentFiles[bid] = []
        } else {
            data.recentFiles.removeAll()
        }
        scheduleSave()
    }

    // MARK: - Sessions

    func getSessions() -> [TabSession] { data.sessions }

    func addSession(_ session: TabSession) {
        data.sessions.insert(session, at: 0)
        scheduleSave()
    }

    func removeSession(id: UUID) {
        data.sessions.removeAll { $0.id == id }
        scheduleSave()
    }
}
