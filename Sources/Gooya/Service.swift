import AppKit
import Carbon

/// The macOS service "Dictate with Gooya". The app being typed in handles the shortcut, asks for text
/// and inserts the answer itself, so Gooya needs no permission to control other apps.
///
/// Hold the shortcut and words go in as they are spoken: the key repeats, each repeat is a new request, and
/// each request takes the words that are ready.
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
        switch model.phase {
        case .working: return nil
        case .listening: if !isHeld { return nil }
        case .ready, .notice:
            model.begin()
            guard model.phase == .listening else { return nil }
            usesSingleKey = SingleKey.isDown
            wait(upTo: 0.5) { !self.isKeyDown }
            if !isKeyDown {
                // An accidental tap.
                model.cancel()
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
        // The input method handles the keys once it is set up.
        guard !isAnswering, model.input != .ready else { return }
        if isHeld {
            guard model.phase == .listening else { return isHeld = false }
            guard !isKeyDown, Date.now.timeIntervalSince(lastRequest) > 0.4 else { return }
            isHeld = false
            // Nothing asks for the last words any more, so they are copied.
            model.finish()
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
