import Carbon.HIToolbox
import Foundation

/// System-wide keyboard shortcut (Carbon). Needs no Accessibility permission.
final class HotKey {
    nonisolated(unsafe) private static var handlers: [UInt32: () -> Void] = [:]
    nonisolated(unsafe) private static var installed = false
    private var ref: EventHotKeyRef?

    /// Default modifiers: ⌃⌥⌘
    init(key: Int, modifiers: Int = controlKey | optionKey | cmdKey, id: UInt32, handler: @escaping () -> Void) {
        Self.installHandler()
        Self.handlers[id] = handler
        let hk = EventHotKeyID(signature: OSType(0x5043_414D), id: id)  // 'PCAM'
        RegisterEventHotKey(UInt32(key), UInt32(modifiers), hk, GetApplicationEventTarget(), 0, &ref)
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
    }

    private static func installHandler() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let id = hk.id
            DispatchQueue.main.async { HotKey.handlers[id]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
