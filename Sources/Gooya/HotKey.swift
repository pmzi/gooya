import AppKit
import Carbon

/// A system-wide key. Needs no permission. It reaches Gooya instead of the app in front, and doesn't repeat.
@MainActor
final class HotKey {
    private static var keys: [UInt32: HotKey] = [:]
    private static var isListening = false

    private let id: UInt32
    /// Change these while the key is disabled.
    var code, modifiers: UInt32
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

/// A key with modifiers that the user chose, stored as "code,modifiers,name".
struct Shortcut: RawRepresentable, Equatable {
    static let standard = Shortcut(code: UInt32(kVK_Space), modifiers: UInt32(cmdKey | optionKey), name: "⌥⌘Space")

    let code, modifiers: UInt32
    let name: String

    init(code: UInt32, modifiers: UInt32, name: String) { (self.code, self.modifiers, self.name) = (code, modifiers, name) }

    init?(rawValue: String) {
        let parts = rawValue.split(separator: ",", maxSplits: 2)
        guard parts.count == 3, let code = UInt32(parts[0]), let modifiers = UInt32(parts[1]) else { return nil }
        self.init(code: code, modifiers: modifiers, name: String(parts[2]))
    }

    var rawValue: String { "\(code),\(modifiers),\(name)" }

    /// Nil when the key would get in the way of typing: it needs ⌘, ⌥ or ⌃, unless it is a function key.
    init?(_ event: NSEvent) {
        let code = Int(event.keyCode)
        let key: String
        var isFunction = false
        if let special = Self.special[code] {
            key = special
        } else if let scalar = event.charactersIgnoringModifiers?.unicodeScalars.first,
                  (NSF1FunctionKey...NSF35FunctionKey).contains(Int(scalar.value)) {
            key = "F\(Int(scalar.value) - NSF1FunctionKey + 1)"
            isFunction = true
        } else if let characters = event.characters(byApplyingModifiers: []), !characters.isEmpty {
            key = characters.uppercased()
        } else {
            return nil
        }
        var modifiers = 0, name = ""
        for (flag, carbon, symbol) in [(NSEvent.ModifierFlags.control, controlKey, "⌃"), (.option, optionKey, "⌥"),
                                       (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")]
        where event.modifierFlags.contains(flag) {
            modifiers |= carbon
            name += symbol
        }
        // F18 is the single key.
        guard modifiers & ~shiftKey != 0 || isFunction, code != kVK_F18 else { return nil }
        self.init(code: UInt32(code), modifiers: UInt32(modifiers), name: name + key)
    }

    private static let special = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
    ]
}
