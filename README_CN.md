# MacDocTabs

[English](README.md) | **简体中文**

为 macOS 版 **Microsoft Excel / Word / PowerPoint** 提供原生轻量级多文档标签栏，直接嵌入到原生标题栏空隙中，无需注入进程；默认不移动或缩放窗口（偏好设置中提供可选的“切换标签时同步窗口大小与位置”）。

![MacDocTabs 效果演示](docs/demo.gif)

## 特性

- **原生 Swift + AppKit**：纯 AppKit 实现，无 SwiftUI / Electron / WebView 依赖，空闲 CPU 与内存占用极低。
- **随 Office 按需启动与自动退出**：内置轻量 `MacDocTabsWatcher` 后台监听助手，仅在启动 Word / Excel / PowerPoint 时静默拉起主程序，全部 Office 退出后自动退出。
- **智能避让标题栏按钮**：自动通过 Accessibility 检测 Office 窗口顶部左右两侧工具栏按钮位置，避开红绿灯、自动保存、快速访问工具栏及右侧搜索/共享按钮；同时支持直接拖动标签栏左右边缘为每个应用单独微调并记忆宽度。
- **丰富的标签管理**：
  - 点击切换文档、中键关闭、双击关闭/新建（可配置）、滚轮/触控板左右滚动。
  - **拖拽排序**、**固定标签**、**自定义别名**、**标签着色**。
  - **未保存橙色圆点**提示、最小化窗口显示与一键还原。
  - **全部保存**、关闭其他/右侧/全部非固定标签。
  - **工作区会话**保存与恢复、**最近打开的文档**记录。
- **高效快捷键**：
  - `⌃K`：快速关键词搜索已打开文档与最近文档（可在设置中关闭）
  - `⌘H`：快速隐藏 / 恢复标签栏（可在设置中关闭）
  - `⌃Tab` / `⌃⇧Tab`：切换上/下一个标签
  - `⌃1` ~ `⌃9`（可在设置中改为 `⌃⌥`、`⌘⌥` 或禁用）：直达指定标签
- **按应用独立控制**：可在菜单栏或偏好设置中单独启用/禁用 Excel、Word 或 PowerPoint。
- **状态持久化**：标签顺序、固定状态、别名、颜色、会话与最近文档保存在 `~/Library/Application Support/MacDocTabs/persistence.json`。

## 系统要求

- macOS 13.0 (Ventura) 或更高版本
- Xcode Command Line Tools（`xcode-select --install`，仅从源码编译时需要）

## 编译与安装

```bash
git clone https://github.com/cyc-sync/MacDocTabs.git
cd MacDocTabs
bash build.sh --install
open /Applications/MacDocTabs.app
```

仅编译到当前目录（不会终止运行中的实例，也不安装到 `/Applications`）：

```bash
bash build.sh
```

## 首次使用权限说明

MacDocTabs 通过 macOS 辅助功能（Accessibility）读取和切换 Office 窗口，首次启动时需要在：

**系统设置 → 隐私与安全性 → 辅助功能** 中勾选启用 `MacDocTabs`。

> **提示**：默认脚本使用临时签名（ad-hoc `codesign --sign -`）。如果你经常自己重新编译，建议在「钥匙串访问」中创建一个名为 `MacDocTabs Dev` 的自签名代码签名证书，`build.sh` 会自动识别并使用它，这样重新编译后无需反复重新授予辅助功能权限。

## 项目结构

```text
Sources/
├── main.swift                      # 应用入口与 --setup-office-watcher 参数
├── OfficeWatcher.swift             # 轻量 LaunchAgent 后台监听助手
├── AppDelegate.swift               # 菜单栏、事件监听、快捷键、布局协调
├── AXWindowManager.swift           # 批量 Accessibility 窗口采集、标题栏检测与切换
├── TabBarPanel.swift               # 悬浮/嵌入标签栏渲染与交互（拖拽、缩放、菜单）
├── QuickSearchPanel.swift          # ⌃K 快速搜索面板
├── SettingsStore.swift             # 偏好设置与持久化存储
├── SettingsWindowController.swift  # 纯 AppKit 偏好设置窗口
└── Models.swift                    # 数据模型与 Office 应用主题色
Resources/
└── AppIcon.icns                    # 应用图标
build.sh                            # 编译、签名与安装脚本
```

## 开源协议

[MIT License](LICENSE)

## 免责声明

Microsoft、Excel、Word、PowerPoint 为 Microsoft Corporation 的注册商标。本项目为独立开源工具，与 Microsoft Corporation 及任何第三方商业软件无隶属或授权关系。
