import Cocoa

private let officeBundleIDs: Set<String> = [
    "com.microsoft.Word",
    "com.microsoft.Excel",
    "com.microsoft.Powerpoint",
]
private let mainAppBundleID = "com.local.MacDocTabs"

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

private var isLaunching = false

private func launchMainAppIfNeeded() {
    guard !isLaunching,
          NSRunningApplication.runningApplications(withBundleIdentifier: mainAppBundleID).isEmpty else {
        return
    }
    isLaunching = true
    let appURL = resolveMainAppURL()
    let config = NSWorkspace.OpenConfiguration()
    config.activates = false
    NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, error in
        if let error = error {
            NSLog("MacDocTabsWatcher failed to launch app: \(error)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            isLaunching = false
        }
    }
}

private func isOfficeRunning() -> Bool {
    return NSWorkspace.shared.runningApplications.contains { app in
        guard let bid = app.bundleIdentifier else { return false }
        return officeBundleIDs.contains(bid) && !app.isTerminated
    }
}

if isOfficeRunning() {
    launchMainAppIfNeeded()
}

let wsNC = NSWorkspace.shared.notificationCenter
_ = wsNC.addObserver(
    forName: NSWorkspace.didLaunchApplicationNotification,
    object: nil,
    queue: .main
) { note in
    guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
          let bid = app.bundleIdentifier,
          officeBundleIDs.contains(bid) else {
        return
    }
    launchMainAppIfNeeded()
}

RunLoop.main.run()
