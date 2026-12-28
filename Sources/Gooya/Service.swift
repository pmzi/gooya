import AppKit
import Carbon

/// The macOS service "Dictate with Gooya". The app being typed in handles the shortcut, asks for text
/// and inserts the answer itself, so Gooya needs no permission to control other apps.
///
/// Hold the shortcut and words go in as they are spoken: the key repeats, each repeat is a new request, and
/// each request takes the words that are ready. Or tap it to start, and again to insert everything at once.
@MainActor
final class DictationService: NSObject {
    static let shortcut = "⌥⌘Space"
    private let model: AppModel
    private var isHeld = false
    private var isAnswering = false
    private var lastRequest = Date.distantPast
    /// Key repeats that the app had queued still arrive after the key is released.
    private var ignoreUntil = Date.distantPast

    init(model: AppModel) { self.model = model }

    /// AppKit builds this selector from NSMessage in Info.plist. The calling app is blocked until it returns.
    @objc func dictate(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        guard !isAnswering, Date.now > ignoreUntil else { return }
        isAnswering = true
        defer {
            isAnswering = false
            lastRequest = .now
        }
        if let text = answer(), !text.isEmpty {
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
        }
    }

    private func answer() -> String? {
        switch model.phase {
        case .working: return nil
        case .listening: if !isHeld { return finish() }
        case .ready, .copied:
            model.begin()
            guard model.phase == .listening else { return nil }
            wait(upTo: 0.5) { !Self.isModifierDown }
            if !Self.isModifierDown {
                // A tap: answer with nothing, so the app is usable while the user talks.
                ignoreUntil = .now + 0.3
                return nil
            }
            isHeld = true
            model.startTyping()
            watchForRelease()
        }
        wait(upTo: 100) { !Self.isModifierDown || self.model.hasTyped || self.model.phase != .listening }
        guard model.phase == .listening else { return nil }
        return Self.isModifierDown ? model.takeTyped() : finish()
    }

    private func finish() -> String? {
        isHeld = false
        var text: String?
        var done = false
        model.finish { text = $0; done = true }
        wait(upTo: 30) { done }
        if !done { model.copyInstead() }
        ignoreUntil = .now + 0.5
        return text
    }

    /// If the key is released between two requests and no other one comes, nothing can be inserted any more.
    private func watchForRelease() {
        Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.isHeld, self.model.phase == .listening else {
                    self?.isHeld = false
                    return timer.invalidate()
                }
                guard !self.isAnswering, !Self.isModifierDown, Date.now.timeIntervalSince(self.lastRequest) > 0.6 else { return }
                self.isHeld = false
                self.model.finish()
                timer.invalidate()
            }
        }
    }

    /// macOS reports the state of modifier keys to every app, but not that of other keys.
    private static var isModifierDown: Bool {
        !CGEventSource.flagsState(.combinedSessionState)
            .intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift]).isEmpty
    }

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
