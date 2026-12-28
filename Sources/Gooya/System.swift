import AppKit
import ApplicationServices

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
    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func request() {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
    }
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
