import AppKit
import ApplicationServices

/// Push-to-talk on the fn key. Watching keys in other apps needs Accessibility permission.
final class FnKey {
    private var monitors: [Any] = []
    private var isDown = false
    private static let keyCode: UInt16 = 63

    func start(onChange: @escaping (Bool) -> Void) {
        stop()
        let handle: (NSEvent) -> Void = { [weak self] event in
            guard let self, event.keyCode == Self.keyCode else { return }
            let down = event.modifierFlags.contains(.function)
            guard down != self.isDown else { return }
            self.isDown = down
            onChange(down)
        }
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: handle) as Any,
            NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { handle($0); return $0 } as Any,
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
        guard Accessibility.isTrusted else {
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
