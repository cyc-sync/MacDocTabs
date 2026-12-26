import Cocoa
import ApplicationServices

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let file = folder.appendingPathComponent("state.json")
let store = TabPersistenceStore(fileURL: file)
let ax = AXWindowManager()
let id = "test.office"
let old = "title:Book1"
let path = "/test/Budget.xlsx"
let handle = AXUIElementCreateApplication(getpid())
let second = AXUIElementCreateSystemWide()
var count = 0
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    precondition(condition(), message)
    count += 1
}

// Opaque handles are only compared. No AX reads, events, real Office files or user defaults.
func window(_ wid: CGWindowID, _ element: AXUIElement, _ key: String, minimized: Bool = false) -> AXWindowManager.PrelimWin {
    .init(wid: wid, element: element, title: "Book1", docPath: key.hasPrefix("/") ? key : nil,
          baseKey: key, frame: .zero, isMinimized: minimized, isFullScreen: false, isEdited: false)
}
func collect(_ rows: [AXWindowManager.PrelimWin]) -> [OfficeTabItem] {
    let scan = AXWindowManager.Scan(windows: rows, focusedID: 1, blocked: false, insetKey: "", insets: nil)
    return ax.collectTabs(scan, bundleID: id, persistence: store)
}
let untitled = window(1, handle, old)
let other = window(2, second, old)
let initial = collect([untitled, other])
check(initial.map(\.stableKey) == [old, old + "#2"], "duplicate titles")
check(collect([other, untitled]).map(\.id) == [1, 2], "z-order stability")
store.togglePin(bundleID: id, key: old)
store.setAlias(bundleID: id, key: old, alias: " Budget ")
store.setColorHex(bundleID: id, key: old, hex: "#112233")
let interim = collect([window(1, handle, "title:Budget"), other])
check(interim.first?.isPinned == true, "transient rename")
let saved = collect([other, window(1, handle, path)])
check(saved.first?.stableKey == path, "migrated order")
check(saved.first?.isPinned == true, "migrated pin")
check(saved.first?.customColorHex == "#112233", "migrated color")
check(saved.first?.displayTitle == "Budget", "migrated alias")
check(saved.last?.stableKey == old + "#2", "duplicate retains identity")
check(store.getAlias(bundleID: id, key: old) == nil, "removed stale alias")
check(!store.getOrder(bundleID: id).contains(old), "removed stale order")
check(store.getRecent(bundleID: id).count == 1, "recent deduplication")
store.saveNow()
let restored = TabPersistenceStore(fileURL: file)
check(restored.isPinned(bundleID: id, key: path), "pin persisted")
check(restored.getAlias(bundleID: id, key: path) == "Budget", "alias persisted")
check(restored.getOrder(bundleID: id) == [path, old + "#2"], "order persisted")
check(!ax.reorderTab(bundleID: id, fromKey: path, toKey: old + "#2", persistence: store), "pin boundary")
let minimized = collect([window(1, handle, path, minimized: true)])[0]
check(BatchOperation.skipReason(.save, tab: minimized) != nil, "minimized")
check(BatchOperation.skipReason(.save, tab: initial[0]) != nil, "untitled")
check(BatchOperation.skipReason(.close, tab: saved[0]) != nil, "pinned close")
check(BatchOperation.skipReason(.save, tab: saved[0]) == nil, "pinned save")
let verify = BatchOperation.verify
check(verify(.save, true, true, false) == .wait, "still edited")
check(verify(.save, true, false, false) == .confirmed, "clean")
check(verify(.save, true, nil, false) == .unavailable, "unknown edited state")
check(verify(.save, nil, false, false) == .wait, "failed AX read")
check(verify(.close, nil, nil, false) == .wait, "unknown presence")
check(verify(.close, false, nil, false) == .confirmed, "confirmed close")
check(verify(.close, true, nil, true) == .timeout, "cancelled close")
check(verify(.save, true, true, true) == .timeout, "timeout")
check(!TabModifier.controlOption.matches(ctrl: false, alt: false, cmd: true), "native hide")
check(TabModifier.controlOption.matches(ctrl: true, alt: true, cmd: false), "new hide")
check(!TabModifier.disabled.matches(ctrl: true, alt: false, cmd: false), "disabled")
let excel = "com.microsoft.Excel"
let accepts = AXWindowManager.isDocumentWindow
check(accepts("AXDialog", true, path, excel), "Excel minimized document")
check(!accepts("AXDialog", false, path, excel), "ordinary Excel dialog")
check(!accepts("AXDialog", true, nil, excel), "dialog without document")
check(!accepts("AXDialog", true, path, "com.microsoft.Word"), "other Office dialog")
check(!accepts("AXSystemDialog", true, path, excel), "system dialog")
let single = OfficeShortcuts.bindings(visible: true, hidden: false, count: 1, selected: 0, hide: .controlOption, search: .control, cycle: .control, numbers: .control)
check(single.count == 2 && single[.hide] != nil && single[.search] != nil, "single tab shortcuts")
let many = OfficeShortcuts.bindings(visible: true, hidden: false, count: 6, selected: 1, hide: .controlOption, search: .control, cycle: .control, numbers: .control)
check(many[.next] != nil && many[.previous] != nil && many[.two] == nil && many[.six] != nil && many[.seven] == nil, "usable targets")
let hidden = OfficeShortcuts.bindings(visible: false, hidden: true, count: 6, selected: 1, hide: .controlOption, search: .control, cycle: .control, numbers: .control)
check(hidden.count == 1 && hidden[.hide] != nil, "restore only")

// v2.3 / v2.4
func fixture(_ id: UInt32, _ path: String, active: Bool = false, pinned: Bool = false, group: String? = nil) -> OfficeTabItem {
    let name = URL(fileURLWithPath: path).lastPathComponent
    return OfficeTabItem(id: id, stableKey: path, element: handle, title: name, displayTitle: name,
                         customGroup: group, isActive: active, isMinimized: false, isFullScreen: false,
                         isPinned: pinned, isEdited: false, customColorHex: nil, frame: .zero, documentPath: path)
}
let a = fixture(11, "/team/A/2026/报告.xlsx", active: true, group: "费用")
let b = fixture(12, "/team/B/2026/报告.xlsx", group: "审计")
let c = fixture(13, "/team/A/2026/年度预算执行明细表.xlsx", group: "费用")
let d = fixture(14, "/team/A/2026/固定.xlsx", pinned: true)
let displayed = TabPresentation.arrange([d,a,b,c], grouping: .folder)
check(displayed.map(\.id) == [14,11,13,12], "pin then folder order")
check(displayed[1].displayTitle == "报告.xlsx · A/2026", "shortest disambiguating suffix")
check(displayed[3].displayTitle == "报告.xlsx · B/2026", "other suffix")
check(TabPresentation.arrange([a,b,c], grouping: .custom).map(\.id) == [11,13,12], "custom grouping")
check(TabPresentation.arrange([a,b,c], grouping: .none).map(\.id) == [11,12,13], "manual order restored")
let duplicate = fixture(15,a.stableKey)
let repeated = TabPresentation.arrange([duplicate,a], grouping: .none)
check(repeated[0].displayTitle != repeated[1].displayTitle, "same document in two windows")
let lengths = TabPresentation.widths(displayed, space: 540, mode: .smart, fontSize: 12)
check(lengths[0] < lengths[1] && lengths[2] > lengths[0], "compact pins and measured widths")
for space in stride(from: CGFloat(304), through: 1100, by: 64) {
    let widths = TabPresentation.widths(displayed, space: space, mode: .smart, fontSize: 13)
    check(widths.allSatisfy { $0 >= 58 && $0 <= 250 } && widths.reduce(0,+) <= space, "width budget")
}
check(TabPresentation.widths([], space: 600, mode: .smart, fontSize: 12).isEmpty, "empty layout")
let index = SearchIndex(["年度预算", "财务", "Excel"], path: "/team/Area1/年度预算.xlsx")
for term in ["ndys","nianDuYuSuan","ndys EXCEL","CW area1","年度 预算",""] {
    check(index.matches(term), "search \(term)")
}
check(!index.matches("ndys Word"), "all keywords required")
check(PathPart.name.value(a.stableKey) == "报告.xlsx", "filename with extension")
check(PathPart.parent.value(a.stableKey) == "/team/A/2026", "parent directory")
check(PathPart.path.value(a.stableKey) == a.stableKey, "full path")
var history = TabHistory()
history.observe([a,b,c], present: [11,12,13], recordFocus: true)
let activeC = fixture(13,c.stableKey,active:true)
let inactiveA = fixture(11,a.stableKey)
history.observe([inactiveA,b,activeC], present:[11,12,13],recordFocus:true)
check(history.previous(in: [inactiveA,b,activeC])?.id == 11, "MRU not adjacent")
history.observe([b,c],present:[11,12,13],recordFocus:false)
check(history.closed.isEmpty,"filtered window not closed")
history.observe([b,c],present:[12,13],recordFocus:true)
history.observe([b],present:[12],recordFocus:true)
check(history.closed == [c.stableKey,a.stableKey],"closed LIFO")
history.observe([b,activeC],present:[12,13],recordFocus:true)
check(history.closed == [a.stableKey],"manual reopening removes stale path")
history.observe([a,duplicate],present:[11,15],recordFocus:true)
history.observe([a],present:[11],recordFocus:true)
check(!history.closed.contains(a.stableKey),"ignore duplicate live document")
let reopen = OfficeShortcuts.bindings(visible:false,hidden:false,count:0,selected:nil,hide:.disabled,search:.disabled,cycle:.disabled,numbers:.disabled,canReopen:true)
check(reopen.count == 1 && reopen[.reopen] != nil,"reopen last document")
check(restored.group(id,path) == nil,"load v2.2 store without groups")
restored.setGroup(id,old,"  财务  ")
restored.migrateKey(bundleID:id,from:old,to:path)
restored.saveNow()
let grouped = TabPersistenceStore(fileURL:file)
check(grouped.group(id,path) == "财务" && grouped.group(id,old) == nil,"group migration and persistence")
grouped.setGroup(id,path," ")
check(grouped.group(id,path) == nil,"remove group")
check(index.matches("n d y s"), "spaced pinyin initials")
check(!index.matches("n d s y"), "initials order")
let beforeSwitch = TabPresentation.widths([a,b,c], space: 480, mode: .smart, fontSize: 12)
let afterSwitch = TabPresentation.widths([inactiveA,b,activeC], space: 480, mode: .smart, fontSize: 12)
check(beforeSwitch == afterSwitch, "stable hit targets")
var multiple = TabHistory()
multiple.observe([a,b,c],present:[11,12,13],recordFocus:true)
multiple.observe([],present:[],recordFocus:false)
check(multiple.closed == [c.stableKey,b.stableKey,a.stableKey], "deterministic batch close")
if CommandLine.arguments.contains("--pasteboard") {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    for part in PathPart.allCases {
        check(part.copy(a.stableKey, to: board) && board.string(forType:.string) == part.value(a.stableKey), "isolated pasteboard")
    }
}
print("Passed \(count) checks")
