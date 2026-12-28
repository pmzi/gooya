import AVFoundation
import SwiftUI

struct Entry: Identifiable, Codable {
    var id = UUID()
    let date: Date
    let text: String
}

struct Mic: Identifiable, Equatable {
    let id: String
    let name: String
}

/// `copied` shows for a moment after text went to the clipboard.
enum Phase { case ready, listening, working, copied }

@MainActor
final class AppModel: ObservableObject {
    static let auto = "auto"

    @Published var phase = Phase.ready
    @Published var message: String?
    @Published private(set) var trusted = Accessibility.isTrusted
    @Published private(set) var micAllowed = Microphone.isAllowed
    @Published private(set) var mics: [Mic] = []
    @Published private(set) var defaultMic: String?
    @Published var history: [Entry] = AppModel.loadHistory()
    @Published var liveText = ""
    @Published var liveLanguage: String?
    /// The shortcut is held, and words go into the text field as they are spoken.
    @Published private(set) var isTyping = false
    @Published var installed = Catalog.shared.installedLanguages
    @Published var installing: Set<String> = []

    @AppStorage("language") var languageID = "en"
    @AppStorage("removeFillers") var removeFillers = true
    @AppStorage("tone") var tone = Tone.spoken
    @AppStorage("customTone") var customTone = ""
    @AppStorage("customWords") var customWords = ""
    @AppStorage("talkKey") var talkKey = TalkKey.rightCommand
    @AppStorage("tapToTalk") var tapToTalk = false
    /// Talk with a single key such as Right ⌘. Needs permission to control other apps.
    @AppStorage("singleKey") var singleKey = true
    /// A device UID, or empty for the system default.
    @AppStorage("microphone") var micID = ""

    var onPhase: (Phase) -> Void = { _ in }
    var onLevel: (Float) -> Void = { _ in }
    /// Dictation could not start because a permission is missing.
    var onBlocked: () -> Void = {}

    private let recorder = Recorder()
    private let transcriber = Transcriber()
    private var chunks: AsyncStream<[Float]>.Continuation?
    private var live: Task<LiveWords, Never>?
    private var typer: LiveTyper?
    private var untyped = ""
    private var replyExpired = false
    private var startedByKey = false

    var languageName: String {
        languageID == Self.auto ? "Auto" : Catalog.shared.language(languageID)?.name ?? "English"
    }

    private var words: [String] {
        customWords.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    // MARK: Dictation

    func talkKeyChanged(down: Bool) {
        guard singleKey else { return }
        if phase == .listening {
            // Leave a dictation that the service shortcut started alone.
            if startedByKey, down == tapToTalk { finish() }
        } else if down {
            begin()
            startedByKey = phase == .listening
            if startedByKey, !NSApp.isActive { startTyping() }
        }
    }

    /// Escape cancels. When holding, any other key means the talk key was part of a shortcut.
    func keyPressed(_ keyCode: UInt16) {
        guard startedByKey, phase == .listening, keyCode == 53 || !tapToTalk else { return }
        cancel()
    }

    func begin() {
        guard phase == .ready || phase == .copied else { return }
        refreshSystemState()
        guard !micAllowed else { return startDictation() }
        message = "Can't record: Microphone access is off. Click Allow on Home, then try again."
        onBlocked()
    }

    /// The single key works only with its permission. The service shortcut always does.
    var usesSingleKey: Bool { singleKey && trusted }

    var micName: String? { mics.first { $0.id == micID }?.name ?? defaultMic }

    /// Permissions and the default input change outside the app. Assigns only real changes, to avoid needless redraws.
    func refreshSystemState() {
        if trusted != Accessibility.isTrusted { trusted.toggle() }
        if micAllowed != Microphone.isAllowed {
            micAllowed.toggle()
            if micAllowed { message = nil }
        }
        let found = Microphone.all.map { Mic(id: $0.uniqueID, name: $0.localizedName) }
        if mics != found { mics = found }
        if defaultMic != Microphone.defaultName { defaultMic = Microphone.defaultName }
    }

    private func startDictation() {
        let (stream, continuation) = AsyncStream<[Float]>.makeStream()
        do {
            try recorder.start(device: micID.isEmpty ? nil : micID) { continuation.yield($0) } onLevel: { [weak self] level in
                guard let self, self.phase == .listening else { return }
                self.onLevel(level)
            }
        } catch {
            message = error.localizedDescription
            return
        }
        chunks = continuation
        startedByKey = false
        isTyping = false
        typer = nil
        untyped = ""
        message = nil
        liveText = ""
        liveLanguage = languageID == Self.auto ? nil : languageID
        live = Task { await self.runLive(stream) }
        if removeFillers || tone != .spoken { Cleanup.prewarm() }
        set(.listening)
    }

    /// Shows words while the user talks. Returns the live transcript.
    private func runLive(_ stream: AsyncStream<[Float]>) async -> LiveWords {
        var waiting: [Float] = []
        var started = false
        for await chunk in stream {
            waiting += chunk
            do {
                if !started {
                    if liveLanguage == nil {
                        // The detector needs some speech to judge.
                        guard waiting.count >= 32_000 else { continue }
                        liveLanguage = try await transcriber.detect(waiting, candidates: installed.map(\.id))
                        guard liveLanguage != nil else { continue }
                    }
                    try await transcriber.beginLive(liveLanguage!, words: words)
                    started = true
                }
                let words = await transcriber.pushLive(waiting)
                waiting = []
                let now = text(words.words)
                if now != liveText { liveText = now }
                if isTyping {
                    if typer == nil { typer = LiveTyper(language: liveLanguage!, removeFillers: removeFillers) }
                    untyped += typer!.next(words)
                    if startedByKey, hasTyped { Inserter.type(takeTyped()) }
                }
            } catch {
                message = error.localizedDescription
                return LiveWords()
            }
        }
        return started ? await transcriber.finishLive() : LiveWords()
    }

    /// Words become available from `takeTyped` while the user talks. A rewritten tone needs the whole text first.
    func startTyping() {
        if tone == .spoken { isTyping = true }
    }

    var hasTyped: Bool { !untyped.isEmpty }

    func takeTyped() -> String {
        defer { untyped = "" }
        return untyped
    }

    /// `reply` gets the text, or nil when there is none. Without `reply`, the text is pasted or copied.
    func finish(reply: ((String?) -> Void)? = nil) {
        guard phase == .listening else {
            reply?(nil)
            return
        }
        let samples = recorder.stop()
        chunks?.finish()
        let live = live
        // Under 0.3 s is an accidental tap.
        guard samples.count > 4_800 else {
            set(.ready)
            reply?(nil)
            Task { await transcriber.unloadWhenIdle(after: 60) }
            return
        }
        // A muted device, such as the built-in microphone with the lid closed, delivers exact zeros.
        guard samples.contains(where: { $0 != 0 }) else {
            message = "\(micName ?? "The microphone") sent only silence. Choose another microphone on Home. The built-in one is off while the lid is closed."
            set(.ready)
            reply?(nil)
            onBlocked()
            return
        }
        set(.working)
        let words = words
        let options = CleanupOptions(removeFillers: removeFillers, tone: tone, customTone: customTone, words: words)
        replyExpired = false
        Task {
            var result: String?
            let liveWords = await live?.value ?? LiveWords()
            let liveResult = text(liveWords.words)
            if typer?.inserted.isEmpty == false {
                // Part of the text is in the field already, so add only what is missing.
                let rest = untyped + typer!.next(liveWords, final: true)
                remember(typer!.inserted)
                untyped = ""
                if startedByKey {
                    Inserter.type(rest)
                    set(.ready)
                } else {
                    deliver(rest.isEmpty ? nil : rest, reply: replyExpired ? nil : reply)
                }
                await transcriber.unloadWhenIdle(after: 60)
                return
            }
            do {
                var language = liveLanguage
                if language == nil { language = try await transcriber.detect(samples, candidates: installed.map(\.id)) }
                if let language {
                    let full = try await transcriber.transcribe(samples, language: language, words: words)
                    let raw = Transcriber.best(full: full, live: liveResult)
                    liveText = raw
                    let text = await Cleanup.apply(raw, language: language, options: options)
                    if !text.isEmpty {
                        result = text
                        remember(text)
                    }
                }
            } catch {
                message = error.localizedDescription
            }
            deliver(result, reply: replyExpired ? nil : reply)
            await transcriber.unloadWhenIdle(after: 60)
        }
    }

    private func deliver(_ text: String?, reply: ((String?) -> Void)?) {
        if let reply {
            reply(text)
            set(.ready)
        } else if let text, usesSingleKey, !NSApp.isActive {
            Inserter.paste(text)
            set(.ready)
        } else if let text {
            Inserter.copy(text)
            set(.copied)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { if self.phase == .copied { self.set(.ready) } }
        } else {
            set(.ready)
        }
    }

    /// The app that asked for the text stopped waiting, so copy it when it is ready.
    func copyInstead() { replyExpired = true }

    func cancel() {
        guard phase == .listening else { return }
        _ = recorder.stop()
        chunks?.finish()
        set(.ready)
        Task { await transcriber.unloadWhenIdle(after: 60) }
    }

    private func set(_ new: Phase) {
        phase = new
        onPhase(new)
    }

    // MARK: Languages

    func install(_ pack: Pack) {
        guard installing.insert(pack.id).inserted else { return }
        message = nil
        Task {
            do { try await Catalog.shared.install(pack) } catch { message = error.localizedDescription }
            installing.remove(pack.id)
            installed = Catalog.shared.installedLanguages
        }
    }

    func remove(_ pack: Pack) {
        try? FileManager.default.removeItem(at: pack.downloadedFile)
        installed = Catalog.shared.installedLanguages
        if pack.languages.contains(where: { $0.id == languageID }) { languageID = "en" }
    }

    // MARK: History

    private func remember(_ text: String) {
        history = Array(([Entry(date: .now, text: text)] + history).prefix(50))
        UserDefaults.standard.set(try? JSONEncoder().encode(history), forKey: "history")
    }

    private static func loadHistory() -> [Entry] {
        guard let data = UserDefaults.standard.data(forKey: "history") else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }

    func clearHistory() {
        history = []
        UserDefaults.standard.removeObject(forKey: "history")
    }
}
