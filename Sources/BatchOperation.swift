import Cocoa
import ApplicationServices

// One operation owns its delayed callbacks. A cancelled run cannot advance a later run.
final class BatchOperation: NSObject {
    enum Action: String { case save = "保存", close = "关闭" }
    enum Verification: Equatable { case wait, confirmed, unavailable, timeout }

    static func verify(_ action: Action, present: Bool?, edited: Bool?, expired: Bool) -> Verification {
        if action == .close && present == false { return .confirmed }
        if action == .save && present == true && edited == false { return .confirmed }
        if expired { return .timeout }
        if action == .save && present == true && edited == nil { return .unavailable }
        return .wait
    }

    static func skipReason(_ action: Action, tab: OfficeTabItem) -> String? {
        if action == .save && tab.documentPath == nil { return "无本地路径" }
        if action == .save && tab.isMinimized { return "最小化" }
        if action == .close && tab.isPinned { return "固定标签" }
        return nil
    }

    private enum Phase { case start, focus, verify, dialog }
    private let action: Action
    private let tabs: [OfficeTabItem]
    private let app: NSRunningApplication
    private let application: AXUIElement
    private let ax: AXWindowManager
    private let completion: () -> Void
    private var phase = Phase.start
    private var deadline: TimeInterval = 0
    private var index = 0
    private var confirmed = 0
    private var skipped = 0
    private var failed = 0
    private var details: [String] = []
    private var ended = false
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 430, height: 88),
                                styleMask: [.nonactivatingPanel, .titled], backing: .buffered, defer: false)
    private let label = NSTextField(wrappingLabelWithString: "")
    private let button = NSButton(title: "取消", target: nil, action: nil)

    init(action: Action, tabs: [OfficeTabItem], app: NSRunningApplication, ax: AXWindowManager,
         completion: @escaping () -> Void) {
        self.action = action
        self.tabs = tabs
        self.app = app
        self.ax = ax
        self.completion = completion
        application = AXUIElementCreateApplication(app.processIdentifier)
        super.init()
        AXUIElementSetMessagingTimeout(application, 0.35)
        panel.title = "MacDocTabs · 批量" + action.rawValue
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        label.frame = NSRect(x: 14, y: 6, width: 314, height: 72)
        button.frame = NSRect(x: 333, y: 26, width: 86, height: 32)
        button.target = self
        button.action = #selector(stop)
        panel.contentView?.addSubview(label)
        panel.contentView?.addSubview(button)
    }

    func start() {
        panel.center()
        if let frame = NSScreen.main?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x: frame.maxX - 450, y: frame.maxY - 20))
        }
        panel.orderFrontRegardless()
        step()
    }

    @objc private func stop() { finish("已停止") }

    private func wait(_ delay: TimeInterval = 0.16) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.step() }
    }

    private func advance(skip reason: String? = nil) {
        if let reason = reason {
            skipped += 1
            details.append(tabs[index].title + " · " + reason)
        } else {
            confirmed += 1
        }
        index += 1
        phase = .start
        wait(0.05)
    }

    private func fail(_ reason: String) {
        failed += 1
        details.append(tabs[index].title + " · " + reason)
        index += 1
        finish(reason)
    }

    private func step() {
        guard !ended else { return }
        guard index < tabs.count else { finish("已完成"); return }
        guard app.isActive, !app.isTerminated, AXIsProcessTrusted() else { stop(); return }
        let tab = tabs[index]
        let window = tab.element
        label.stringValue = "\(action.rawValue)中  \(index + 1) / \(tabs.count)\n\(tab.title)"
        if phase == .start {
            if let reason = Self.skipReason(action, tab: tab) { advance(skip: reason); return }
            deadline = now + 3
            phase = .focus
            guard ax.containsWindow(window, in: application) == true,
                  !ax.hasModalSheetOrDialog(app: app, anchorWindow: window) else {
                fail("窗口不可用或存在弹窗")
                return
            }
            if action == .save {
                AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
                AXUIElementPerformAction(window, kAXRaiseAction as CFString)
                wait(0.08)
                return
            }
        }
        let present = ax.containsWindow(window, in: application)
        if ax.hasModalSheetOrDialog(app: app, anchorWindow: window) {
            guard phase != .focus else { fail("存在弹窗"); return }
            phase = .dialog
            label.stringValue = "已暂停，请处理 Office 对话框\n\(tab.title)"
            wait(0.4)
            return
        }
        if phase == .dialog {
            // A dismissed prompt may mean Cancel. Never press Close a second time.
            phase = .verify
            deadline = now + (action == .close ? 2 : 15)
        }
        if phase == .focus {
            guard now < deadline else { fail("无法确认目标窗口"); return }
            guard present == true else { wait(); return }
            if action == .close {
                guard app.isActive, ax.closeWindow(window) else { fail("关闭请求失败"); return }
            } else {
                guard ax.getDocumentPath(window) == tab.documentPath, !ax.isMinimized(window) else {
                    fail("文档状态变化"); return
                }
                guard let focused = ax.focusedWindow(application), CFEqual(focused, window), app.isActive else {
                    wait(); return
                }
                guard let src = CGEventSource(stateID: .hidSystemState),
                      let down = CGEvent(keyboardEventSource: src, virtualKey: 0x01, keyDown: true),
                      let up = CGEvent(keyboardEventSource: src, virtualKey: 0x01, keyDown: false) else {
                    fail("无法发送保存请求"); return
                }
                down.flags = .maskCommand
                up.flags = .maskCommand
                down.postToPid(app.processIdentifier)
                up.postToPid(app.processIdentifier)
            }
            phase = .verify
            deadline = now + 20
            wait(0.35)
            return
        }
        var edited: Bool?
        if action == .save && present == true {
            guard ax.getDocumentPath(window) == tab.documentPath else { fail("文档路径变化"); return }
            edited = ax.editedState(window)
        }
        switch Self.verify(action, present: present, edited: edited, expired: now >= deadline) {
        case .confirmed: advance()
        case .wait: wait()
        case .timeout: fail("超时，结果未确认")
        case .unavailable:
            failed += 1
            details.append(tab.title + " · Office 未提供编辑状态")
            index += 1
            phase = .start
            wait()
        }
    }

    func finish(_ reason: String) {
        guard !ended else { return }
        ended = true
        if action == .save, index == tabs.count, reason == "已完成", app.isActive,
           let original = tabs.first(where: { $0.isActive && !$0.isMinimized }),
           !ax.hasModalSheetOrDialog(app: app, anchorWindow: original.element) {
            AXUIElementSetAttributeValue(original.element, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(original.element, kAXRaiseAction as CFString)
        }
        let result = action == .save ? "无修改标记" : "已关闭"
        label.stringValue = "\(reason) · \(result) \(confirmed) · 跳过 \(skipped)\n失败或未确认 \(failed) · 未完成 \(tabs.count - index)" +
            (details.first.map { "\n" + $0 } ?? "")
        label.toolTip = details.joined(separator: "\n")
        button.title = "知道了"
        button.target = panel
        button.action = #selector(NSWindow.orderOut(_:))
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [panel] in panel.orderOut(nil) }
        completion()
    }
}
