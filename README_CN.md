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
  - `⌃⌥H`：隐藏 / 恢复标签栏（可改回 `⌘H` 或禁用）
  - `⌃Tab` / `⌃⇧Tab`：切换上/下一个标签
  - `⌃1` ~ `⌃9`（可在设置中改为 `⌃⌥`、`⌘⌥` 或禁用）：直达指定标签
- **按应用独立控制**：可在菜单栏或偏好设置中单独启用/禁用 Excel、Word 或 PowerPoint。
- **状态持久化**：标签顺序、固定状态、别名、颜色、会话与最近文档保存在 `~/Library/Application Support/MacDocTabs/persistence.json`。

## v2.3 与 v2.4

- **最近切换**。默认按标签顺序切换。在标签右键菜单的「分组与切换」中开启「优先切换到上次使用的标签」，即可按 `⌃Tab` 在最近两个文档间往返。反向键仍按标签顺序切换，也可直接选择「返回上次使用的标签」。
- **重新打开**。按 `⇧⌘T` 或在菜单选择「重新打开关闭的标签」。每个应用在当前会话内最多保留 20 条本地关闭记录，按最近关闭优先。它打开磁盘文件，无法找回未保存的修改。可在快捷键设置中禁用。
- **文件路径**。右键可复制完整路径、带扩展名的文件名、所在目录，或在访达中定位文件。同名标签自动追加可区分的上级目录，完整路径见悬停提示。
- **分组**。从「分组与切换」选择按目录或自定义分组。右键「设置分组…」输入名称，留空移出。分组名见标签列表和悬停提示。固定标签保持在左侧，拖动只在组内生效。选择「不分组」恢复原有顺序。
- **智能宽度**。未指定宽度时根据标题和可用空间分配宽度。固定标签更紧凑，长标题从中间截断，滚动边缘有渐隐提示。原有紧凑、标准、宽敞设置继续有效。
- **跨应用搜索**。按 `⌃K` 搜索已启用的 Office 应用中的窗口及最近文档。支持应用名、别名、自定义组、路径、拼音全拼和首字母，例如 `Excel ndys` 可查找“年度预算”。用空格组合关键词，回车跳转。其他应用窗口在打开搜索时按需采集。

运行 `bash Tests/run.sh` 执行离线检查。登录桌面会话后可用 `bash Tests/run.sh --pasteboard` 额外验证独立剪贴板。参见[验收记录](docs/v2.4-test.md)。

## 运行说明

- Excel 最小化后若将带本地路径的文档窗口标识为 `AXDialog`，标签会保留。点击可还原窗口，批量保存会把它计入跳过数。没有本地路径的对话框仍然会被过滤。
- 通过 macOS 的 `RegisterEventHotKey` 注册当前可用的组合键，离开 Office 后注销。若组合键已被系统或其他程序占用，请在快捷键设置中更换修饰键。
- 后台监听助手通过 `NSWorkspace` 与主运行循环接收事件，不创建 `NSApplication`。离开 Office 或没有文档时，标签栏释放缓存的文档快照。

- 在「偏好设置 → 快捷键」里分别选择搜索、切换、隐藏和数字直达的修饰键，或单独禁用。只有一个标签时，`⌃Tab` 会交给 Office 处理。
- 「保存全部文档」逐个核对焦点并发送保存请求。最小化或没有本地路径的文档会跳过。结果按 Office 的编辑标记统计，无法据此确认文件已写入磁盘或同步到云端。将鼠标悬停在结果上可查看跳过及未确认的文档。
- 批量关闭会等待当前窗口消失。遇到 Office 提示时，请在 Office 中决定是否保存。取消关闭后若窗口仍在，队列会停止。批量面板上的「取消」会停止后续请求，不能撤回已发送的操作。
- 同一窗口首次获得本地路径时，标签顺序、固定状态、别名和颜色会随之迁移。新会话只收录有本地路径的文档，恢复时报告缺失或打不开的文档。
- 标签滚动、排序和着色复用已采集的窗口信息。前台空闲时，兜底检查间隔按 2、4、8、10 秒递增，窗口变化通知仍会触发更新。

运行 `bash Tests/run.sh` 可用模拟窗口和临时目录检查状态迁移、批量操作判断及快捷键规则。测试不会打开 Office。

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
├── TabFeatures.swift               # 最近切换、恢复关闭、分组、宽度、拼音与路径操作
├── OfficeShortcuts.swift           # 前台 Office 快捷键的注册与注销
├── BatchOperation.swift            # 批量保存、关闭与结果反馈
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
