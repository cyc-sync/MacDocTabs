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
| `⌘H` | Temporarily hide / restore the tab bar (can be disabled in Preferences) |
| `⌃Tab` / `⌃⇧Tab` | Switch to next / previous tab |
| `⌃1` ~ `⌃9` | Jump to tab 1–9 (configurable to `⌃⌥`, `⌘⌥`, or disabled) |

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
