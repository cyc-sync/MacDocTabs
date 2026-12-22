import Cocoa
import ApplicationServices
import SwiftUI

final class SettingsWindowController: NSWindowController {
    private let viewModel = SettingsViewModel()

    init() {
        let view = SettingsView(vm: viewModel)
        let hosting = NSHostingController(rootView: view)
        let win = NSWindow(contentViewController: hosting)
        win.title = "MacDocTabs 偏好设置"
        win.styleMask = [.titled, .closable]
        win.setContentSize(NSSize(width: 480, height: 470))
        win.center()
        win.isReleasedWhenClosed = false
        super.init(window: win)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        viewModel.reload()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func refreshAccessibilityStatus() {
        viewModel.refreshAccessibilityStatus()
    }
}

private final class SettingsViewModel: ObservableObject {
    private let store = SettingsStore.shared
    private let persistence = TabPersistenceStore.shared
    private var isReloading = false

    @Published var isEnabled = true { didSet { if !isReloading { store.isEnabled = isEnabled } } }
    @Published var excelEnabled = true { didSet { if !isReloading { store.setAppEnabled(excelEnabled, bundleID: "com.microsoft.Excel") } } }
    @Published var wordEnabled = true { didSet { if !isReloading { store.setAppEnabled(wordEnabled, bundleID: "com.microsoft.Word") } } }
    @Published var pptEnabled = true { didSet { if !isReloading { store.setAppEnabled(pptEnabled, bundleID: "com.microsoft.Powerpoint") } } }
    @Published var launchOnOfficeOpen = false {
        didSet {
            if !isReloading {
                store.launchOnOfficeOpen = launchOnOfficeOpen
                isReloading = true
                launchOnOfficeOpen = store.launchOnOfficeOpen
                launchAtLogin = store.launchAtLogin
                isReloading = false
            }
        }
    }
    @Published var autoQuitWhenOfficeExits = true { didSet { if !isReloading { store.autoQuitWhenOfficeExits = autoQuitWhenOfficeExits } } }
    @Published var launchAtLogin = false {
        didSet {
            if !isReloading {
                store.launchAtLogin = launchAtLogin
                isReloading = true
                launchAtLogin = store.launchAtLogin
                launchOnOfficeOpen = store.launchOnOfficeOpen
                isReloading = false
            }
        }
    }
    @Published var isAccessibilityTrusted = AXIsProcessTrusted()
    @Published var menuBarIconMode: MenuBarIconMode = .hidden { didSet { if !isReloading { store.menuBarIconMode = menuBarIconMode } } }
    @Published var barStyle: BarStyle = .titlebarOverlay { didSet { if !isReloading { store.barStyle = barStyle } } }
    @Published var syncWindowFrame = false { didSet { if !isReloading { store.syncWindowFrame = syncWindowFrame } } }
    @Published var showUnsavedDot = true { didSet { if !isReloading { store.showUnsavedDot = showUnsavedDot } } }
    @Published var showFilePathTooltip = true { didSet { if !isReloading { store.showFilePathTooltip = showFilePathTooltip } } }
    @Published var doubleClickToClose = false { didSet { if !isReloading { store.doubleClickToClose = doubleClickToClose } } }
    @Published var doubleClickBlankToNew = true { didSet { if !isReloading { store.doubleClickBlankToNew = doubleClickBlankToNew } } }
    @Published var tabWidthMode: TabWidthMode = .normal { didSet { if !isReloading { store.tabWidthMode = tabWidthMode } } }
    @Published var tabFontSize: Double = 12.0 { didSet { if !isReloading { store.tabFontSize = CGFloat(tabFontSize) } } }
    @Published var shortcutModifier: ShortcutModifier = .control { didSet { if !isReloading { store.numberShortcutModifier = shortcutModifier } } }
    @Published var enableQuickSearchShortcut = true { didSet { if !isReloading { store.enableQuickSearchShortcut = enableQuickSearchShortcut } } }
    @Published var enableHideShortcut = true { didSet { if !isReloading { store.enableHideShortcut = enableHideShortcut } } }
    @Published var autoAvoidTitlebarButtons = true { didSet { if !isReloading { store.autoAvoidTitlebarButtons = autoAvoidTitlebarButtons } } }
    @Published var titlebarLeftInset: Double = 280 { didSet { if !isReloading { store.titlebarLeftInset = CGFloat(titlebarLeftInset) } } }
    @Published var titlebarRightInset: Double = 260 { didSet { if !isReloading { store.titlebarRightInset = CGFloat(titlebarRightInset) } } }
    @Published var sessions: [TabSession] = []

    func refreshAccessibilityStatus() {
        isAccessibilityTrusted = AXIsProcessTrusted()
    }

    func reload() {
        isReloading = true
        defer { isReloading = false }
        isAccessibilityTrusted = AXIsProcessTrusted()
        isEnabled = store.isEnabled
        excelEnabled = store.isAppEnabled(bundleID: "com.microsoft.Excel")
        wordEnabled = store.isAppEnabled(bundleID: "com.microsoft.Word")
        pptEnabled = store.isAppEnabled(bundleID: "com.microsoft.Powerpoint")
        launchOnOfficeOpen = store.launchOnOfficeOpen
        autoQuitWhenOfficeExits = store.autoQuitWhenOfficeExits
        launchAtLogin = store.launchAtLogin
        menuBarIconMode = store.menuBarIconMode
        barStyle = store.barStyle
        syncWindowFrame = store.syncWindowFrame
        showUnsavedDot = store.showUnsavedDot
        showFilePathTooltip = store.showFilePathTooltip
        doubleClickToClose = store.doubleClickToClose
        doubleClickBlankToNew = store.doubleClickBlankToNew
        tabWidthMode = store.tabWidthMode
        tabFontSize = Double(store.tabFontSize)
        shortcutModifier = store.numberShortcutModifier
        enableQuickSearchShortcut = store.enableQuickSearchShortcut
        enableHideShortcut = store.enableHideShortcut
        autoAvoidTitlebarButtons = store.autoAvoidTitlebarButtons
        titlebarLeftInset = Double(store.titlebarLeftInset)
        titlebarRightInset = Double(store.titlebarRightInset)
        sessions = persistence.getSessions()
    }

    func deleteSession(_ id: UUID) {
        persistence.removeSession(id: id)
        sessions = persistence.getSessions()
    }

    func clearRecent() {
        persistence.clearRecent()
    }

    func resetPerAppInsets() {
        store.resetPerAppInsets()
    }
}

private struct SettingsView: View {
    @ObservedObject var vm: SettingsViewModel

    var body: some View {
        TabView {
            generalTab
                .tabItem { Label("常规", systemImage: "gearshape") }
            appearanceTab
                .tabItem { Label("外观与交互", systemImage: "macwindow") }
            shortcutsTab
                .tabItem { Label("快捷键", systemImage: "keyboard") }
            sessionsTab
                .tabItem { Label("会话与记录", systemImage: "tray.full") }
        }
        .padding(16)
        .frame(width: 480, height: 450)
    }

    private var generalTab: some View {
        Form {
            if !vm.isAccessibilityTrusted {
                HStack {
                    Text("尚未授予辅助功能权限，标签栏暂时无法显示。")
                        .font(.caption)
                        .foregroundColor(.orange)
                    Spacer()
                    Button("打开辅助功能设置…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .controlSize(.small)
                }
            }
            Toggle("启用 Office 标签栏", isOn: $vm.isEnabled)
            HStack(spacing: 16) {
                Toggle("Excel", isOn: $vm.excelEnabled)
                Toggle("Word", isOn: $vm.wordEnabled)
                Toggle("PowerPoint", isOn: $vm.pptEnabled)
            }
            Toggle("随 Word / Excel / PowerPoint 自动启动（后台轻量监听）", isOn: $vm.launchOnOfficeOpen)
            Toggle("所有 Office 退出后自动退出 MacDocTabs", isOn: $vm.autoQuitWhenOfficeExits)
            Toggle("登录时直接启动主程序", isOn: $vm.launchAtLogin)

            Picker("菜单栏图标", selection: $vm.menuBarIconMode) {
                ForEach(MenuBarIconMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }

            Toggle("切换标签时同步窗口大小与位置", isOn: $vm.syncWindowFrame)

            Picker("标签栏样式", selection: $vm.barStyle) {
                ForEach(BarStyle.allCases, id: \.self) { style in
                    Text(style.displayName).tag(style)
                }
            }

            Text("标签栏直接覆盖在 Office 原生标题栏上方（避开左上角红绿灯），不会强制移动或缩放窗口。")
                .font(.caption)
                .foregroundColor(.secondary)

            HStack {
                Text("提示：隐藏菜单栏图标后，可通过标签栏右侧下拉菜单或再次打开 MacDocTabs.app 进入偏好设置。")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                Button("退出 MacDocTabs") {
                    NSApp.terminate(nil)
                }
                .controlSize(.small)
            }
        }
        .padding(12)
    }

    private var appearanceTab: some View {
        Form {
            Picker("标签宽度", selection: $vm.tabWidthMode) {
                ForEach(TabWidthMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }

            Picker("字体大小", selection: $vm.tabFontSize) {
                Text("11 pt").tag(11.0)
                Text("12 pt").tag(12.0)
                Text("13 pt").tag(13.0)
            }

            Toggle("显示未保存橙色圆点", isOn: $vm.showUnsavedDot)
            Toggle("悬停显示完整文件路径", isOn: $vm.showFilePathTooltip)
            Toggle("双击标签关闭文档", isOn: $vm.doubleClickToClose)
            Toggle("双击空白处新建文档", isOn: $vm.doubleClickBlankToNew)

            Toggle("自动检测并避开 Office 标题栏按钮", isOn: $vm.autoAvoidTitlebarButtons)
            HStack {
                Text("默认左侧留白 (\(Int(vm.titlebarLeftInset)) pt)")
                Slider(value: $vm.titlebarLeftInset, in: 76...460, step: 10)
            }
            HStack {
                Text("默认右侧留白 (\(Int(vm.titlebarRightInset)) pt)")
                Slider(value: $vm.titlebarRightInset, in: 14...460, step: 10)
            }
            HStack {
                Text("提示：直接拖动标签栏左/右边缘可为当前应用单独微调。")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                Button("重置各应用微调") {
                    vm.resetPerAppInsets()
                }
                .controlSize(.small)
            }
        }
        .padding(12)
    }

    private var shortcutsTab: some View {
        Form {
            Picker("数字直达快捷键", selection: $vm.shortcutModifier) {
                ForEach(ShortcutModifier.allCases, id: \.self) { mod in
                    Text(mod.displayName).tag(mod)
                }
            }

            Toggle("启用快速搜索快捷键 (⌃K)", isOn: $vm.enableQuickSearchShortcut)
            Toggle("启用隐藏 / 恢复标签栏快捷键 (⌘H)", isOn: $vm.enableHideShortcut)

            VStack(alignment: .leading, spacing: 6) {
                Text("固定快捷键：")
                    .font(.caption.bold())
                Text("• ⌃Tab / ⌃⇧Tab：切换下一个 / 上一个标签")
                Text("• 鼠标中键点击标签：关闭标签")
                Text("• 滚轮 / 触控板左右滑：滚动标签栏")
            }
            .font(.caption)
            .foregroundColor(.secondary)
            .padding(.top, 8)
        }
        .padding(12)
    }

    private var sessionsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("已保存的工作区会话")
                    .font(.headline)
                Spacer()
                Button("清空最近文档记录") {
                    vm.clearRecent()
                }
            }
            if vm.sessions.isEmpty {
                Spacer()
                Text("暂无保存的会话。可在标签栏右键菜单或下拉菜单中保存当前标签为工作区。")
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            } else {
                List {
                    ForEach(vm.sessions) { sess in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(sess.name).font(.body.weight(.medium))
                                Text("\(sess.docs.count) 个文档").font(.caption).foregroundColor(.secondary)
                            }
                            Spacer()
                            Button("删除") {
                                vm.deleteSession(sess.id)
                            }
                        }
                    }
                }
            }
        }
        .padding(12)
    }
}
