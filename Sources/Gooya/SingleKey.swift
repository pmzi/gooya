import AppKit
import Carbon
import IOKit.hidsystem

enum TalkKey: String, CaseIterable, Identifiable {
    case rightCommand = "Right ⌘", rightOption = "Right ⌥", rightControl = "Right ⌃", capsLock = "Caps Lock"
    var id: String { rawValue }

    /// HID usage on the keyboard page.
    fileprivate var usage: Int {
        switch self {
        case .capsLock: 0x7_0000_0039
        case .rightControl: 0x7_0000_00E4
        case .rightOption: 0x7_0000_00E6
        case .rightCommand: 0x7_0000_00E7
        }
    }
}

/// Dictation with one key and no extra permission. The key is remapped to F18, which is the shortcut of the
/// second service in Info.plist. macOS hides letter keys and Space from other apps, but not function keys,
/// so Gooya can also see when F18 is released.
enum SingleKey {
    static var isDown: Bool { CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_F18)) }

    private static let f18 = 0x7_0000_006D
    private static let mapping = "UserKeyMapping" as CFString
    private static let source = "HIDKeyboardModifierMappingSrc", target = "HIDKeyboardModifierMappingDst"

    /// Remaps `key`, or restores every key when nil. Mappings that other tools made are kept.
    /// macOS drops the remap at restart, and Gooya sets it again when it opens.
    static func use(_ key: TalkKey?) {
        let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        let current = IOHIDEventSystemClientCopyProperty(client, mapping) as? [[String: Int]] ?? []
        let ours = Set(TalkKey.allCases.map(\.usage))
        var new = current.filter { !($0[target] == f18 && ours.contains($0[source] ?? 0)) && $0[source] != key?.usage }
        if let key { new.append([source: key.usage, target: f18]) }
        if new != current { IOHIDEventSystemClientSetProperty(client, mapping, new as CFArray) }
        if key != nil { registerShortcut() }
    }

    /// Info.plist can't name a shortcut without a modifier, so store it where System Settings does.
    private static func registerShortcut() {
        let id = "com.pmzi.gooya - Dictate with Gooya (single key) - dictate"
        let services = UserDefaults(suiteName: "pbs")
        var status = services?.dictionary(forKey: "NSServicesStatus") ?? [:]
        guard (status[id] as? [String: Any])?["key_equivalent"] as? String != "\u{F715}" else { return }
        status[id] = ["key_equivalent": "\u{F715}", "enabled_context_menu": false, "enabled_services_menu": true]
        services?.set(status, forKey: "NSServicesStatus")
        services?.synchronize()
        NSUpdateDynamicServices()
    }
}
