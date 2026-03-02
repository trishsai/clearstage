import Carbon.HIToolbox

/// System-wide shortcuts through Carbon, which needs no permission.
@MainActor
public final class HotKeys {
    private static var instances: OSType = 0
    private let signature: OSType
    private var handlers: [UInt32: () -> Void] = [:]
    private var keys: [UInt32: EventHotKeyRef] = [:]
    private var eventHandler: EventHandlerRef?

    public init() {
        Self.instances += 1
        signature = 0x434C_5300 + Self.instances   // "CLS" and a counter
    }

    /// `keyCode` is a virtual key code and `modifiers` are Carbon flags such as `cmdKey | optionKey`.
    public func register(id: UInt32, keyCode: UInt32, modifiers: UInt32, handler: @escaping () -> Void) -> Bool {
        installHandler()
        if let old = keys.removeValue(forKey: id) { UnregisterEventHotKey(old) }
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(keyCode, modifiers, EventHotKeyID(signature: signature, id: id),
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            handlers[id] = nil
            return false
        }
        keys[id] = ref
        handlers[id] = handler
        return true
    }

    public func unregisterAll() {
        keys.values.forEach { UnregisterEventHotKey($0) }
        keys = [:]
        handlers = [:]
    }

    private func installHandler() {
        guard eventHandler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            var pressed = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &pressed)
            guard let context else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue()
            let (signature, id) = (pressed.signature, pressed.id)
            return MainActor.assumeIsolated {
                guard signature == owner.signature, let handler = owner.handlers[id] else {
                    return OSStatus(eventNotHandledErr)
                }
                handler()
                return noErr
            }
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
    }

    deinit {
        keys.values.forEach { UnregisterEventHotKey($0) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }
}
