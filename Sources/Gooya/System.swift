import AppKit
import ApplicationServices
import AVFoundation

enum TalkKey: String, CaseIterable, Identifiable {
    case fn = "fn", rightOption = "Right ⌥", rightCommand = "Right ⌘", rightControl = "Right ⌃"
    var id: String { rawValue }

    var keyCode: UInt16 {
        switch self {
        case .fn: 63
        case .rightOption: 61
        case .rightCommand: 54
        case .rightControl: 62
        }
    }

    var flag: NSEvent.ModifierFlags {
        switch self {
        case .fn: .function
        case .rightOption: .option
        case .rightCommand: .command
        case .rightControl: .control
        }
    }
}

/// Watches the talk key and ordinary key presses in every app. Needs Accessibility permission.
final class KeyWatcher {
    private var monitors: [Any] = []
    private var isDown = false

    func start(key: @escaping () -> TalkKey, onTalk: @escaping (Bool) -> Void, onKeyDown: @escaping (UInt16) -> Void) {
        stop()
        let handle: (NSEvent) -> Void = { [weak self] event in
            guard let self else { return }
            if event.type == .keyDown {
                // Gooya's own typing arrives here too.
                let sender = event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID)
                return sender == Int64(getpid()) ? () : onKeyDown(event.keyCode)
            }
            let key = key()
            guard event.keyCode == key.keyCode else { return }
            let down = event.modifierFlags.contains(key.flag)
            guard down != self.isDown else { return }
            self.isDown = down
            onTalk(down)
        }
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown]
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: mask, handler: handle) as Any,
            NSEvent.addLocalMonitorForEvents(matching: mask) { handle($0); return $0 } as Any,
        ]
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }
}

enum Accessibility {
    /// From macOS 27.3, apps like Gooya belong in a separate list that they cannot add themselves to.
    static let isOverride: Bool = {
        if #available(macOS 27.3, *) { return true }
        return false
    }()

    static var settingName: String { isOverride ? "System & App Protection Override" : "Accessibility" }

    static var steps: String {
        isOverride ? """
            1. Click Open Settings.
            2. Click + under the list and choose Gooya.
            3. Click Override System Protections, not Choose Apps.
            4. Click OK on each warning. Scroll down for the last ones.
            5. Click Allow System & App Protection Override and enter your Mac password.
            """ : "Click Open Settings, then switch Gooya on in the list."
    }

    /// AXIsProcessTrusted can be true while macOS 27.3 silently drops the ⌘V that Gooya posts, so check both.
    static var isTrusted: Bool { AXIsProcessTrusted() && (!isOverride || CGPreflightPostEventAccess()) }

    /// Both requests make macOS list Gooya as recently requested. Then open the page itself.
    static func request() {
        _ = CGRequestPostEventAccess()
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        openPrivacySettings("Privacy_Accessibility")
    }
}

enum Microphone {
    static var isAllowed: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }

    static var all: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
    }

    static var defaultName: String? { AVCaptureDevice.default(for: .audio)?.localizedName }

    /// macOS asks only the first time. After a refusal, only Settings can change it.
    static func request() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        } else {
            openPrivacySettings("Privacy_Microphone")
        }
    }
}

private func openPrivacySettings(_ pane: String) {
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
}

enum Inserter {
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Types into the focused app and leaves the clipboard alone. Needs Accessibility permission.
    static func type(_ text: String) {
        let source = CGEventSource(stateID: .privateState)
        var units: [UniChar] = []
        func flush() {
            guard !units.isEmpty else { return }
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                // The talk key is still held, and must not turn the text into shortcuts.
                event?.flags = []
                event?.post(tap: .cghidEventTap)
            }
            units = []
        }
        // One event carries at most 20 UTF-16 units. Never split a character.
        for character in text {
            let next = Array(String(character).utf16)
            if units.count + next.count > 20 { flush() }
            units += next
        }
        flush()
    }

    /// Pastes into the focused app, then puts the old clipboard back. Needs Accessibility permission.
    static func paste(_ text: String) {
        let pasteboard = NSPasteboard.general
        let saved: [NSPasteboardItem] = (pasteboard.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        let ours = pasteboard.changeCount

        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: down)  // V
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            // Leave the clipboard alone if something else wrote to it meanwhile.
            guard pasteboard.changeCount == ours else { return }
            pasteboard.clearContents()
            pasteboard.writeObjects(saved)
        }
    }
}
