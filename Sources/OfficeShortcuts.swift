import Cocoa
import Carbon

// Register only usable combinations while an Office window is in front.
// macOS keeps ownership of combinations already claimed by another process.
final class OfficeShortcuts {
    struct Binding: Equatable {
        let key: Int
        let modifiers: Int
    }
    enum Action: UInt32, CaseIterable {
        case hide = 1, reopen, search, next, previous, one, two, three, four, five, six, seven, eight, nine
        var index: Int { Int(rawValue) - Int(Action.one.rawValue) }
    }
    private static let signature: UInt32 = 0x4D445442
    private var handler: EventHandlerRef?
    private var active: [Action: (Binding, EventHotKeyRef)] = [:]
    var onPress: ((Action) -> Void)?

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context = context, let event = event else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                  id.signature == OfficeShortcuts.signature, let action = Action(rawValue: id.id) else {
                return OSStatus(eventNotHandledErr)
            }
            let owner = Unmanaged<OfficeShortcuts>.fromOpaque(context).takeUnretainedValue()
            if owner.active[action] != nil { owner.onPress?(action) }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        if status != noErr { NSLog("MacDocTabs shortcut handler: %d", status) }
    }

    deinit {
        apply([:])
        if let handler = handler { RemoveEventHandler(handler) }
    }

    func apply(_ desired: [Action: Binding]) {
        guard handler != nil else { return }
        for (action, entry) in active where desired[action] != entry.0 {
            UnregisterEventHotKey(entry.1)
            active[action] = nil
        }
        for (action, binding) in desired where active[action] == nil {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: action.rawValue)
            let status = RegisterEventHotKey(UInt32(binding.key), UInt32(binding.modifiers), id,
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref = ref {
                active[action] = (binding, ref)
            } else {
                NSLog("MacDocTabs shortcut %d unavailable: %d", action.rawValue, status)
            }
        }
    }

    static func bindings(visible: Bool, hidden: Bool, count: Int, selected: Int?,
                         hide: TabModifier, search: TabModifier, cycle: TabModifier,
                         numbers: ShortcutModifier, canReopen: Bool = false) -> [Action: Binding] {
        var result: [Action: Binding] = [:]
        if (visible || hidden), let flags = hide.flags {
            result[.hide] = Binding(key: kVK_ANSI_H, modifiers: flags)
        }
        if canReopen { result[.reopen] = Binding(key: kVK_ANSI_T, modifiers: cmdKey | shiftKey) }
        guard visible, count > 0 else { return result }
        if let flags = search.flags { result[.search] = Binding(key: kVK_ANSI_K, modifiers: flags) }
        if count > 1, let flags = cycle.flags {
            result[.next] = Binding(key: kVK_Tab, modifiers: flags)
            result[.previous] = Binding(key: kVK_Tab, modifiers: flags | shiftKey)
        }
        let keys = [kVK_ANSI_1,kVK_ANSI_2,kVK_ANSI_3,kVK_ANSI_4,kVK_ANSI_5,kVK_ANSI_6,kVK_ANSI_7,kVK_ANSI_8,kVK_ANSI_9]
        let flags: Int
        switch numbers {
        case .control: flags = controlKey
        case .controlOption: flags = controlKey | optionKey
        case .commandOption: flags = cmdKey | optionKey
        case .disabled: return result
        }
        for action in Action.allCases where (0..<min(count, keys.count)).contains(action.index) && selected != action.index {
            result[action] = Binding(key: keys[action.index], modifiers: flags)
        }
        return result
    }
}

private extension TabModifier {
    var flags: Int? {
        switch self {
        case .control: return controlKey
        case .controlOption: return controlKey | optionKey
        case .commandOption: return cmdKey | optionKey
        case .command: return cmdKey
        case .disabled: return nil
        }
    }
}
