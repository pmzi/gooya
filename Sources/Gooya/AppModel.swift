import AVFoundation
import SwiftUI

struct Entry: Identifiable, Codable {
    var id = UUID()
    let date: Date
    let text: String
}

enum Phase { case ready, listening, working }

@MainActor
final class AppModel: ObservableObject {
    static let auto = "auto"

    @Published var phase = Phase.ready
    @Published var message: String?
    @Published private(set) var trusted = Accessibility.isTrusted
    @Published private(set) var micAllowed = Microphone.isAllowed
    @Published private(set) var micName = Microphone.name
    @Published var history: [Entry] = AppModel.loadHistory()
    @Published var liveText = ""
    @Published var liveLanguage: String?
    @Published var installed = Catalog.shared.installedLanguages
    @Published var installing: Set<String> = []

    @AppStorage("language") var languageID = "en"
    @AppStorage("removeFillers") var removeFillers = true
    @AppStorage("tone") var tone = Tone.spoken
    @AppStorage("customTone") var customTone = ""
    @AppStorage("customWords") var customWords = ""
    @AppStorage("talkKey") var talkKey = TalkKey.fn
    @AppStorage("tapToTalk") var tapToTalk = false

    var onPhase: (Phase, Float) -> Void = { _, _ in }
    /// Dictation could not start because a permission is missing.
    var onBlocked: () -> Void = {}

    private let recorder = Recorder()
    private let transcriber = Transcriber()
    private var chunks: AsyncStream<[Float]>.Continuation?
    private var live: Task<String, Never>?

    var languageName: String {
        languageID == Self.auto ? "Auto" : Catalog.shared.language(languageID)?.name ?? "English"
    }

    private var words: [String] {
        customWords.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    // MARK: Dictation

    func talkKeyChanged(down: Bool) {
        if tapToTalk {
            if down { phase == .listening ? finish() : begin() }
        } else {
            down ? begin() : finish()
        }
    }

    /// Escape cancels. When holding, any other key means the talk key was part of a shortcut.
    func keyPressed(_ keyCode: UInt16) {
        guard phase == .listening, keyCode == 53 || !tapToTalk else { return }
        cancel()
    }

    func begin() {
        guard phase == .ready else { return }
        refreshSystemState()
        guard let blocked = missingPermission else { return startDictation() }
        message = "Can't record: \(blocked) access is off. Click Allow on Home, then try again."
        onBlocked()
    }

    private var missingPermission: String? {
        if !micAllowed { return "Microphone" }
        return trusted ? nil : Accessibility.settingName
    }

    var isAllowed: Bool { missingPermission == nil }

    /// Permissions and the default input change outside the app. Assigns only real changes, to avoid needless redraws.
    func refreshSystemState() {
        let wasAllowed = isAllowed
        if trusted != Accessibility.isTrusted { trusted.toggle() }
        if micAllowed != Microphone.isAllowed { micAllowed.toggle() }
        let name = Microphone.name
        if micName != name { micName = name }
        if !wasAllowed, isAllowed { message = nil }
    }

    private func startDictation() {
        let (stream, continuation) = AsyncStream<[Float]>.makeStream()
        do {
            try recorder.start { continuation.yield($0) } onLevel: { [weak self] level in
                guard let self, self.phase == .listening else { return }
                self.onPhase(.listening, level)
            }
        } catch {
            message = error.localizedDescription
            return
        }
        chunks = continuation
        message = nil
        liveText = ""
        liveLanguage = languageID == Self.auto ? nil : languageID
        live = Task { await self.runLive(stream) }
        if removeFillers || tone != .spoken { Cleanup.prewarm() }
        set(.listening)
    }

    /// Shows words while the user talks. Returns the live transcript.
    private func runLive(_ stream: AsyncStream<[Float]>) async -> String {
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
                liveText = await transcriber.pushLive(waiting)
                waiting = []
            } catch {
                message = error.localizedDescription
                return ""
            }
        }
        return started ? await transcriber.finishLive() : ""
    }

    func finish() {
        guard phase == .listening else { return }
        let samples = recorder.stop()
        chunks?.finish()
        let live = live
        // Under 0.3 s is an accidental tap.
        guard samples.count > 4_800 else {
            set(.ready)
            Task { await transcriber.unloadWhenIdle(after: 60) }
            return
        }
        set(.working)
        let words = words
        let options = CleanupOptions(removeFillers: removeFillers, tone: tone, customTone: customTone, words: words)
        Task {
            let liveResult = await live?.value ?? ""
            do {
                var language = liveLanguage
                if language == nil { language = try await transcriber.detect(samples, candidates: installed.map(\.id)) }
                if let language {
                    let full = try await transcriber.transcribe(samples, language: language, words: words)
                    let raw = Transcriber.best(full: full, live: liveResult)
                    liveText = raw
                    let text = await Cleanup.apply(raw, language: language, options: options)
                    if !text.isEmpty {
                        Inserter.insert(text)
                        remember(text)
                    }
                }
            } catch {
                message = error.localizedDescription
            }
            set(.ready)
            await transcriber.unloadWhenIdle(after: 60)
        }
    }

    func cancel() {
        guard phase == .listening else { return }
        _ = recorder.stop()
        chunks?.finish()
        set(.ready)
        Task { await transcriber.unloadWhenIdle(after: 60) }
    }

    private func set(_ new: Phase) {
        phase = new
        onPhase(new, 0)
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
