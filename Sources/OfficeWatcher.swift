import Cocoa

private let officeBundleIDs: Set<String> = [
    "com.microsoft.Word",
    "com.microsoft.Excel",
    "com.microsoft.Powerpoint",
]
private let mainAppBundleID = "com.local.MacDocTabs"

final class OfficeWatcherDelegate: NSObject {
    private var lastLaunchAttempt: TimeInterval = 0

    func start() {
        let wsNC = NSWorkspace.shared.notificationCenter
        wsNC.addObserver(
            self,
            selector: #selector(handleOfficeEvent(_:)),
            name: NSWorkspace.didLaunchApplicationNotification,
            object: nil
        )
        wsNC.addObserver(
            self,
            selector: #selector(handleOfficeEvent(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )

        if isOfficeRunning() {
            launchMainAppIfNeeded()
        }
    }

    @objc private func handleOfficeEvent(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let bid = app.bundleIdentifier,
              officeBundleIDs.contains(bid) else {
            return
        }
        launchMainAppIfNeeded()
    }

    private func resolveMainAppURL() -> URL {
        let execURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        let appURL = execURL
            .deletingLastPathComponent() // Helpers
            .deletingLastPathComponent() // Contents
            .deletingLastPathComponent() // MacDocTabs.app
        if appURL.pathExtension == "app" && FileManager.default.fileExists(atPath: appURL.path) {
            return appURL
        }
        return URL(fileURLWithPath: "/Applications/MacDocTabs.app")
    }

    private func isOfficeRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            guard let bid = app.bundleIdentifier else { return false }
            return officeBundleIDs.contains(bid) && !app.isTerminated
        }
    }

    private func launchMainAppIfNeeded() {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: mainAppBundleID).isEmpty else {
            return
        }
        let now = Date().timeIntervalSinceReferenceDate
        guard now - lastLaunchAttempt >= 2.0 else { return }
        lastLaunchAttempt = now

        let appURL = resolveMainAppURL()
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, error in
            if let error = error {
                NSLog("MacDocTabsWatcher failed to launch app: \(error)")
            }
        }
    }
}

// NSWorkspace delivers launch and activation notifications on the main run loop.
// No application menus, windows or NSApplication event loop are needed.
let watcherDelegate = OfficeWatcherDelegate()
watcherDelegate.start()
RunLoop.main.run()
