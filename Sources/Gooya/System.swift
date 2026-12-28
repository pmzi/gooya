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
            if event.type == .keyDown { return onKeyDown(event.keyCode) }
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
            macOS needs you to add Gooya by hand, once:
            1. Click Allow. System & App Protection Override opens.
            2. Click + under the list and choose Gooya. If it isn't there, click Choose App… and find it.
            3. Click Override System Protections, not Choose Apps.
            4. Accept the warnings and enter your Mac password.
            """ : "Click Allow, then switch Gooya on in the list."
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

    /// The system's default input, which is the one the recorder uses.
    static var name: String? { AVCaptureDevice.default(for: .audio)?.localizedName }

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

/// Inserts text into the focused app by pasting it, then puts the old clipboard back.
enum Inserter {
    static func insert(_ text: String) {
        let pasteboard = NSPasteboard.general
        // With no permission to paste, or with Gooya itself in front, leave the text on the clipboard.
        guard Accessibility.isTrusted, !NSApp.isActive else {
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            return
        }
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
