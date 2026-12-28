import AppKit
import Carbon

/// The macOS service "Dictate with Gooya". The app being typed in handles the shortcut, asks for text
/// and inserts the answer itself, so Gooya needs no permission to control other apps.
///
/// Tap the shortcut to start and again to insert, or hold it while talking.
@MainActor
final class DictationService: NSObject {
    static let shortcut = "⌥⌘Space"
    private static let holdDelay = 0.4
    private let model: AppModel

    init(model: AppModel) { self.model = model }

    /// AppKit builds this selector from NSMessage in Info.plist. The calling app is blocked until it returns.
    @objc func dictate(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        var text: String?
        switch model.phase {
        case .working: return
        case .listening: break
        case .ready, .copied:
            model.begin()
            guard model.phase == .listening else { return }
            let start = Date.now
            wait(upTo: 110) { !Self.isSpaceDown || self.model.phase != .listening }
            // A tap: answer with nothing, so the app is usable while the user talks.
            guard model.phase == .listening, Date.now.timeIntervalSince(start) > Self.holdDelay else { return }
        }
        var done = false
        model.finish { text = $0; done = true }
        wait(upTo: 30) { done }
        guard done else { return model.copyInstead() }
        guard let text else { return }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        // The key may repeat while it is held, and each repeat is a new request.
        wait(upTo: 2) { !Self.isSpaceDown }
    }

    private static var isSpaceDown: Bool { CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_Space)) }

    /// Keeps the app alive while a request is open.
    private func wait(upTo seconds: Double, until condition: () -> Bool) {
        let end = Date.now.addingTimeInterval(seconds)
        while !condition(), Date.now < end {
            RunLoop.current.run(mode: .default, before: Date.now.addingTimeInterval(0.02))
        }
    }
}

/// Escape cancels a dictation. A hot key needs no permission, and it is registered only while recording.
@MainActor
final class EscapeKey {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            let key = Unmanaged<EscapeKey>.fromOpaque(context!).takeUnretainedValue()
            MainActor.assumeIsolated { key.action() }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    var isEnabled = false {
        didSet {
            guard isEnabled != oldValue else { return }
            if isEnabled {
                RegisterEventHotKey(UInt32(kVK_Escape), 0, EventHotKeyID(signature: 0x474F_4F59, id: 1),
                                    GetApplicationEventTarget(), 0, &hotKey)
            } else if let hotKey {
                UnregisterEventHotKey(hotKey)
                self.hotKey = nil
            }
        }
    }
}
