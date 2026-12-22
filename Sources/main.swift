import Cocoa
import ServiceManagement

if CommandLine.arguments.contains("--setup-office-watcher") {
    if #available(macOS 13.0, *) {
        try? SMAppService.mainApp.unregister()
    }
    SettingsStore.shared.launchOnOfficeOpen = true
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
