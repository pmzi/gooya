import AppKit
import Carbon

/// Dictation through the input method: hold the key, and words go in as they are spoken; releasing it always
/// finishes. Works in every text field. `DictationService` is the fallback while the input method is not set up.
@MainActor
final class Dictation {
    private let model: AppModel
    private var keys: [HotKey] = []
    private var isHeld = false
    /// The app the words go to.
    private var app: String?
    /// Text that no field took.
    private var missed = ""
    private var queue: Task<Void, Never>?

    init(model: AppModel) {
        self.model = model
        keys = [(kVK_F18, 0), (kVK_Space, cmdKey | optionKey)].map { code, modifiers in
            HotKey(code, modifiers: modifiers) { [weak self] in self?.press() } onRelease: { [weak self] in self?.release() }
        }
        applyShortcut()
        model.onWords = { [weak self] in
            guard let self, self.isHeld, self.model.hasTyped else { return }
            self.insert(self.model.takeTyped())
        }
    }

    var isEnabled = false {
        didSet {
            keys[0].isEnabled = isEnabled
            applyShortcut()
        }
    }

    /// Uses the chosen shortcut, or none while the user records a new one.
    func applyShortcut() {
        let key = keys[1]
        key.isEnabled = false
        (key.code, key.modifiers) = (model.shortcut.code, model.shortcut.modifiers)
        key.isEnabled = isEnabled && !model.isRecordingShortcut
    }

    private func press() {
        model.begin()
        guard model.phase == .listening else { return }
        isHeld = true
        (app, missed) = (nil, "")
        model.startTyping()
        // An empty name matches no app, so without a text field everything is copied at the end.
        enqueue { $0.app = await InputMethod.focusedApp() ?? "" }
    }

    private func release() {
        guard isHeld else { return }
        isHeld = false
        model.finish { [weak self] text in
            guard let self else { return }
            if let text { self.insert(text) }
            self.enqueue { $0.copyMissed() }
        }
    }

    private func insert(_ text: String) {
        enqueue {
            // Once a piece is lost, the rest would make no sense without it.
            if $0.missed.isEmpty, await InputMethod.insert(text, into: $0.app) { return }
            $0.missed += text
        }
    }

    private func enqueue(_ step: @escaping @MainActor (Dictation) async -> Void) {
        let previous = queue
        queue = Task {
            await previous?.value
            await step(self)
        }
    }

    private func copyMissed() {
        guard !missed.isEmpty else { return }
        Clipboard.copy(missed.trimmingCharacters(in: .whitespaces))
        missed = ""
        // Apps read the list of input methods when they open.
        let front = NSWorkspace.shared.frontmostApplication
        let isOld = (front?.launchDate ?? .now).timeIntervalSince1970 < model.inputSince
        model.show(isOld
            ? Notice(title: "Copied", detail: "Press ⌘V. Reopen \(front?.localizedName ?? "this app") once to type there.")
            : Notice(title: "Copied", detail: "No text field took the words. Press ⌘V to paste."), seconds: 6)
    }
}
