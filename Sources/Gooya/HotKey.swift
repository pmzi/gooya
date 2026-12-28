import Carbon

/// A system-wide key. Needs no permission. It reaches Gooya instead of the app in front, and doesn't repeat.
@MainActor
final class HotKey {
    private static var keys: [UInt32: HotKey] = [:]
    private static var isListening = false

    private let code, modifiers, id: UInt32
    private let onPress, onRelease: () -> Void
    private var reference: EventHotKeyRef?

    init(_ code: Int, modifiers: Int = 0, onPress: @escaping () -> Void, onRelease: @escaping () -> Void = {}) {
        (self.code, self.modifiers, id) = (UInt32(code), UInt32(modifiers), UInt32(Self.keys.count + 1))
        (self.onPress, self.onRelease) = (onPress, onRelease)
        Self.keys[id] = self
        Self.listen()
    }

    var isEnabled = false {
        didSet {
            guard isEnabled != oldValue else { return }
            if isEnabled {
                RegisterEventHotKey(code, modifiers, EventHotKeyID(signature: 0x474F_4F59, id: id),
                                    GetApplicationEventTarget(), 0, &reference)
            } else if let reference {
                UnregisterEventHotKey(reference)
                self.reference = nil
            }
        }
    }

    private static func listen() {
        guard !isListening else { return }
        isListening = true
        let types = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let isPress = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            MainActor.assumeIsolated {
                guard let key = HotKey.keys[id.id] else { return }
                isPress ? key.onPress() : key.onRelease()
            }
            return noErr
        }, types.count, types, nil, nil)
    }
}
