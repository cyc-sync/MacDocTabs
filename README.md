# MacDocTabs

![macOS 13.0+](https://img.shields.io/badge/macOS-13.0%2B-blue) ![Swift 5](https://img.shields.io/badge/Swift-5-orange) ![License: MIT](https://img.shields.io/badge/License-MIT-green)

**English** | [简体中文](README_CN.md)

A lightweight, native multi-document tab bar for **Microsoft Excel, Word, and PowerPoint** on macOS. It embeds seamlessly into the native titlebar without process injection or Electron/WebView overhead. By default it does not resize or reposition windows (an optional **sync window size and position** toggle is available in Preferences).

![MacDocTabs Demo](docs/demo.gif)

## Features

- **Pure Swift + AppKit**: Native performance, zero third-party or SwiftUI dependencies, and low idle CPU usage (UI is currently Simplified Chinese).
- **On-Demand Office Launch & Auto-Quit**: Lightweight `MacDocTabsWatcher` LaunchAgent launches `MacDocTabs` automatically when Word, Excel, or PowerPoint starts, and exits automatically once all Office apps close.
- **Smart Titlebar Avoidance**: Automatically inspects Accessibility elements in the Office titlebar to avoid traffic lights, AutoSave, the Quick Access Toolbar, and right-side Search/Share buttons. You can also drag the left/right edges of the tab bar to fine-tune and remember per-app margins.
- **Full Tab Management**:
  - Click to switch, middle-click to close, configurable double-click to close or create a new document, and trackpad/wheel horizontal scrolling.
  - **Drag-to-reorder**, **Pin tabs**, **Custom aliases**, and **Color tags**.
  - **Unsaved indicator** (orange dot), minimized window listing with one-click restore.
  - **Save All**, Close Others, Close Tabs to the Right, and Close All Unpinned.
  - **Workspace Sessions** (save & restore open document sets) and **Recent Documents** history.
- **Per-App Control**: Independently enable or disable the tab bar for Excel, Word, and PowerPoint from the menu bar or Preferences.
- **Persistent State**: Tab order, pins, aliases, colors, sessions, and recent files are stored in `~/Library/Application Support/MacDocTabs/persistence.json`.

## Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| `⌃K` | Quick keyword search across open tabs and recent files (can be disabled in Preferences) |
| `⌃⌥H` | Hide or restore the tab bar (choose `⌘H` or disable in Preferences) |
| `⌃Tab` / `⌃⇧Tab` | Switch to next / previous tab |
| `⌃1` ~ `⌃9` | Jump to tab 1–9 (configurable to `⌃⌥`, `⌘⌥`, or disabled) |

## v2.3 and v2.4

- **Recent switching**. Use the grouping and switching submenu to make `⌃Tab` toggle between the last two active documents. Sequential switching remains the default and the reverse shortcut still follows tab order.
- **Reopen**. Use `⇧⌘T` or the tab menu to reopen the last closed local file. Each Office app has a session-only history of up to 20 paths. Unsaved edits cannot be recovered.
- **Paths**. Copy the full path, filename with extension or containing directory. Reveal files in Finder. Matching titles include distinguishing parent folders.
- **Grouping**. Group by folder or assign a custom name from the context menu. Clear the name to ungroup. Pins stay first, drag within groups, and turn grouping off to restore manual order.
- **Sizing**. Smart mode measures titles, compacts pins and truncates long labels in the middle. Explicit compact, normal and wide preferences remain in effect.
- **Search**. Use `⌃K` to search open and recent documents across enabled Office apps. Search by app, title, alias, group, path, pinyin or initials. For example, `Excel ndys` matches 年度预算 in Excel. Other apps are queried only when search opens.

Run `bash Tests/run.sh --pasteboard` from a desktop session to include isolated pasteboard tests. See the [acceptance report](docs/v2.4-test.md).

## Usage notes

- Excel can report a minimized workbook as an `AXDialog`. When it has a local file path, the tab remains available for restoration and counts as skipped in Save All. Dialogs without paths remain excluded.
- The app uses macOS `RegisterEventHotKey` for available actions while Office is active. If another app owns a shortcut, choose another modifier in Preferences.
- The watcher receives `NSWorkspace` notifications on the main run loop without creating an `NSApplication`. The tab bar releases cached snapshots when leaving Office or after the last document closes.

- Choose modifiers or disable individual shortcuts in Preferences. With only one tab, Office receives `⌃Tab`.
- Save All verifies focus before each save request and skips minimized windows and documents without a local path. Results reflect the Office edited flag. Disk writes and cloud sync cannot be verified from this flag. Hover over the summary for details.
- Batch close waits for each window to disappear. Respond to any prompts in Office. If the window stays open after dismissing a prompt, the queue stops. Cancel stops future requests and cannot undo an action already sent.
- Pins, aliases, colors and ordering follow a window when it first gains a local file path. New sessions only include documents with paths. Restore reports missing files and open failures.
- Scrolling, sorting and color changes reuse cached window data. Idle foreground checks back off from 2 to 4, 8 and 10 seconds while window notifications still trigger updates.

Run `bash Tests/run.sh` for offline checks using synthetic windows and temporary storage. No Office app is launched.

## Requirements

- macOS 13.0 (Ventura) or later
- Xcode Command Line Tools (`xcode-select --install`, required when building from source)

## Build & Install

```bash
git clone https://github.com/cyc-sync/MacDocTabs.git
cd MacDocTabs
bash build.sh --install
open /Applications/MacDocTabs.app
```

To build locally without killing a running instance or installing to `/Applications`:

```bash
bash build.sh
```

## Accessibility Permission

MacDocTabs uses the macOS Accessibility API to read and switch Office document windows. On first launch, enable `MacDocTabs` in:

**System Settings → Privacy & Security → Accessibility**

> **Tip**: By default, `build.sh` signs the app ad-hoc (`codesign --sign -`). If you rebuild frequently, create a self-signed Code Signing certificate named `MacDocTabs Dev` in Keychain Access—`build.sh` will automatically use it so macOS preserves your Accessibility permission across rebuilds.

## Project Structure

```text
Sources/
├── main.swift                      # App entry point & --setup-office-watcher CLI
├── OfficeWatcher.swift             # Lightweight LaunchAgent helper for on-demand launch
├── AppDelegate.swift               # Menu bar, observers, hotkeys, and layout coordination
├── TabFeatures.swift               # History, presentation, search and path actions
├── OfficeShortcuts.swift           # Foreground hotkey registration and release
├── BatchOperation.swift            # Serial save and close operations with status feedback
├── AXWindowManager.swift           # Batched Accessibility window collection & switching
├── TabBarPanel.swift               # Floating/embedded tab bar rendering & interactions
├── QuickSearchPanel.swift          # ⌃K quick search panel
├── SettingsStore.swift             # Preferences & JSON persistence
├── SettingsWindowController.swift  # Pure AppKit Preferences window
└── Models.swift                    # Data models & Office app themes
Resources/
└── AppIcon.icns                    # Application icon
build.sh                            # Build, codesign, and install script
```

## License

[MIT License](LICENSE)

## Disclaimer

Microsoft, Excel, Word, and PowerPoint are registered trademarks of Microsoft Corporation. This is an independent open-source project and is not affiliated with or endorsed by Microsoft Corporation.
