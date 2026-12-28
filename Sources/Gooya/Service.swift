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
    private var usesSingleKey = false
    private var isAnswering = false
    private var lastRequest = Date.distantPast
    /// Key repeats that the app had queued still arrive after the key is released.
    private var ignoreUntil = Date.distantPast
    /// The last words, when the key was released before the app asked for them.
    private var leftover: (text: String, until: Date)?
    private var singleKeyDownSince: Date?

    init(model: AppModel) {
        self.model = model
        super.init()
        Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkKeys() }
        }
    }

    /// AppKit builds this selector from NSMessage in Info.plist. The calling app is blocked until it returns.
    @objc func dictate(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        lastRequest = .now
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
        if let leftover {
            self.leftover = nil
            if Date.now < leftover.until {
                wait(upTo: 1) { !SingleKey.isDown && !Self.isModifierDown }
                ignoreUntil = .now + 0.3
                return leftover.text
            }
        }
        switch model.phase {
        case .working: return nil
        case .listening: if !isHeld { return finish() }
        case .ready, .notice:
            model.begin()
            guard model.phase == .listening else { return nil }
            usesSingleKey = SingleKey.isDown
            wait(upTo: 0.5) { !self.isKeyDown }
            if !isKeyDown {
                // A tap: answer with nothing, so the app is usable while the user talks.
                ignoreUntil = .now + 0.3
                return nil
            }
            isHeld = true
            model.startTyping()
        }
        wait(upTo: 100) { !self.isKeyDown || self.model.phase != .listening || self.canHandOver }
        guard model.phase == .listening else { return nil }
        return isKeyDown ? model.takeTyped() : finish()
    }

    /// After each answer it takes the app a moment to ask again, and a release in that moment goes unanswered.
    /// People stop talking before they let go, so hand words over while they talk or once they clearly paused.
    private var canHandOver: Bool {
        let silence = Date.now.timeIntervalSince(model.lastVoice)
        return model.hasTyped && (silence < 0.2 || silence > 1.5)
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

    private func checkKeys() {
        guard !isAnswering else { return }
        if isHeld {
            guard model.phase == .listening else { return isHeld = false }
            guard !isKeyDown, Date.now.timeIntervalSince(lastRequest) > 0.4 else { return }
            isHeld = false
            model.finish { [weak self] text in
                guard let self, let text else { return }
                self.leftover = (text, .now + 15)
                // The model goes back to ready after this returns.
                DispatchQueue.main.async {
                    self.model.show(Notice(title: "Almost done", detail: "Tap \(self.model.keyName) to insert the last words"), seconds: 6)
                }
            }
        } else if model.phase == .ready, SingleKey.isDown {
            let since = singleKeyDownSince ?? .now
            singleKeyDownSince = since
            guard Date.now.timeIntervalSince(since) > 0.4, lastRequest < since - 0.3 else { return }
            model.show(Notice(title: "No text field", detail: "Click into one first. If you did, quit and reopen that app once."), seconds: 4)
        } else if !SingleKey.isDown {
            singleKeyDownSince = nil
        }
    }

    private var isKeyDown: Bool { usesSingleKey ? SingleKey.isDown : Self.isModifierDown }

    /// macOS reports modifiers and function keys to every app, but hides Space and letters.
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
