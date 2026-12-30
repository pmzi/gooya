import AVFoundation
import SwiftUI

struct Mic: Identifiable, Equatable {
    let id: String
    let name: String
}

struct Notice: Equatable {
    let title, detail: String
}

enum Phase { case ready, listening, working, notice }

@MainActor
final class AppModel: ObservableObject {
    static let auto = "auto"

    /// `-page Cleanup` on the command line opens that page.
    @Published var page = Page(rawValue: UserDefaults.standard.string(forKey: "page") ?? "") ?? .home
    @Published private(set) var stats = Stats.load()
    @Published var period = Period.today
    /// Changes to play the recap again.
    @Published var replay = 0
    @Published var phase = Phase.ready
    @Published var message: String?
    @Published private(set) var micAllowed = Microphone.isAllowed
    @Published private(set) var mics: [Mic] = []
    @Published private(set) var defaultMic: String?
    @Published var liveText = ""
    @Published var liveLanguage: String?
    /// The shortcut is held, and words go into the text field as they are spoken.
    @Published private(set) var isTyping = false
    /// The user holds a key, and releasing it finishes.
    @Published private(set) var isHeld = false
    @Published var installed = Catalog.shared.installedLanguages
    @Published var installing: Set<String> = []
    /// A newer release, once a check has found one.
    @Published private(set) var update: Update? { didSet { onUpdate(update) } }
    @AppStorage("checkForUpdates") var checksForUpdates = true
    /// The newest version the user has been asked about.
    @AppStorage("promptedVersion") var promptedVersion = ""
    @AppStorage("seenVersion") private var seenVersion = ""
    private var nextUpdateCheck = Date.distantPast

    @AppStorage("language") var languageID = "en"
    /// The languages Auto chooses between, separated by commas. Empty means those the Mac is set to.
    @AppStorage("autoLanguages") private var autoList = ""
    @AppStorage("removeFillers") var removeFillers = true
    @AppStorage("tone") var tone = Tone.spoken
    @AppStorage("customTone") var customTone = ""
    @AppStorage("customWords") var customWords = ""
    @AppStorage("talkKey") var talkKey = TalkKey.rightCommand
    /// Talk with one remapped key, besides the shortcut.
    @AppStorage("singleKey") var singleKey = true
    @AppStorage("shortcut") var shortcut = Shortcut.standard
    @Published var isRecordingShortcut = false { didSet { onShortcut() } }
    /// A device UID, or empty for the system default.
    @AppStorage("microphone") var micID = ""

    @Published private(set) var input = InputMethod.status
    /// When the input method became usable. Apps opened earlier may need to be reopened.
    @AppStorage("inputSince") private(set) var inputSince = 0.0

    @Published private(set) var notice = Notice(title: "", detail: "")
    /// When the microphone last heard a voice.
    private(set) var lastVoice = Date.distantPast
    private var noise: Float = 1

    var onPhase: (Phase) -> Void = { _ in }
    var onLevel: (Float) -> Void = { _ in }
    /// New words are available from `takeTyped`.
    var onWords: () -> Void = {}
    var onInput: (Bool) -> Void = { _ in }
    var onShortcut: () -> Void = {}
    var onUpdate: (Update?) -> Void = { _ in }
    /// Dictation could not start because a permission is missing.
    var onBlocked: () -> Void = {}

    private let recorder = Recorder()
    private let transcriber = Transcriber()
    private var chunks: AsyncStream<[Float]>.Continuation?
    private var live: Task<LiveWords, Never>?
    private var typer: LiveTyper?
    private var untyped = ""
    private var replyExpired = false

    var autoLanguages: [String] {
        let available = installed.map(\.id)
        let chosen = autoList.split(separator: ",").map(String.init).filter(available.contains)
        guard chosen.isEmpty else { return chosen }
        let codes = Locale.preferredLanguages.compactMap { Locale(identifier: $0).language.languageCode?.identifier }
        let spoken = available.filter { id in codes.contains { id == $0 || id.hasPrefix($0 + "-") } }
        return spoken.isEmpty ? available : spoken
    }

    /// The languages the user may speak now.
    private var spokenLanguages: [String] { languageID == Self.auto ? autoLanguages : [languageID] }

    /// Languages that Apple's model can't edit. Their text is typed as spoken.
    var uneditedLanguages: [String] { spokenLanguages.filter { !Cleanup.supports($0) } }
    var editsAnyLanguage: Bool { uneditedLanguages.count < spokenLanguages.count }

    var hasTone: Bool { CleanupOptions(tone: tone, customTone: customTone).toneInstruction != nil }

    /// Whether the chosen tone changes text in `language`, which needs the whole text first.
    private func rewrites(_ language: String) -> Bool { hasTone && Cleanup.supports(language) }

    func setAuto(_ id: String, _ isOn: Bool) {
        let list = autoLanguages.filter { $0 != id } + (isOn ? [id] : [])
        // At least one must stay.
        if !list.isEmpty { autoList = list.joined(separator: ",") }
    }

    private var words: [String] {
        customWords.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    // MARK: Dictation

    func begin() {
        guard phase == .ready || phase == .notice else { return }
        refreshSystemState()
        guard !micAllowed else { return startDictation() }
        message = "Can't record: Microphone access is off. Click Allow on Home, then try again."
        onBlocked()
    }

    /// What to hold.
    var keyName: String { singleKey ? talkKey.rawValue : shortcutName }

    /// Without the input method, only the service's own shortcut works.
    var shortcutName: String { input == .ready ? shortcut.name : DictationService.shortcut }

    func applySingleKey() { SingleKey.use(singleKey ? talkKey : nil) }

    var micName: String? { mics.first { $0.id == micID }?.name ?? defaultMic }

    /// Permissions and the default input change outside the app. Assigns only real changes, to avoid needless redraws.
    func refreshSystemState() {
        if micAllowed != Microphone.isAllowed {
            micAllowed.toggle()
            if micAllowed { message = nil }
        }
        // Stop asking once it works, because the list is slow to read.
        if input != .ready { refreshInput() }
        let found = Microphone.all.map { Mic(id: $0.uniqueID, name: $0.localizedName) }
        if mics != found { mics = found }
        if defaultMic != Microphone.defaultName { defaultMic = Microphone.defaultName }
    }

    func refreshInput() {
        var now = InputMethod.status
        if now == .unselected {
            InputMethod.select()
            now = InputMethod.status
        }
        guard now != input else { return }
        input = now
        if now == .ready { inputSince = Date.now.timeIntervalSince1970 }
        onInput(now == .ready)
    }

    func setUpInput() {
        message = nil
        Task {
            do { try await InputMethod.setUp() } catch { message = error.localizedDescription }
            refreshInput()
        }
    }

    private func startDictation() {
        let (stream, continuation) = AsyncStream<[Float]>.makeStream()
        do {
            try recorder.start(device: micID.isEmpty ? nil : micID) { continuation.yield($0) } onLevel: { [weak self] level in
                guard let self, self.phase == .listening else { return }
                self.track(level)
                self.onLevel(level)
            }
        } catch {
            message = error.localizedDescription
            return
        }
        chunks = continuation
        noise = 1
        isTyping = false
        isHeld = false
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
        var heard: [Float] = [], waiting: [Float] = []
        var started = false, checked = 0
        // Auto shows its best guess at once and corrects it. Typed words can't be taken back, so they wait
        // until the language is clear.
        var isClear = languageID != Self.auto, waitsForRewrite = false
        for await chunk in stream {
            waiting += chunk
            do {
                if !isClear {
                    heard += chunk
                    if heard.count >= checked + 8_000 {
                        checked = heard.count
                        if let guess = try await transcriber.detect(heard, candidates: autoLanguages) {
                            isClear = guess.speech >= 3 || guess.speech >= 1.2 && guess.share >= 0.85
                            if guess.language != liveLanguage {
                                liveLanguage = guess.language
                                started = false
                                waiting = heard
                            }
                        }
                    }
                }
                guard let language = liveLanguage else { continue }
                if !started {
                    try await transcriber.beginLive(language, words: words)
                    started = true
                }
                let words = await transcriber.pushLive(waiting)
                waiting = []
                let now = text(words.words)
                if now != liveText { liveText = now }
                if isHeld, isClear, !isTyping, !waitsForRewrite {
                    if rewrites(language) {
                        waitsForRewrite = true
                    } else {
                        typer = LiveTyper(language: language, removeFillers: removeFillers)
                        isTyping = true
                    }
                }
                if isTyping {
                    untyped += typer!.next(words)
                    onWords()
                }
            } catch {
                message = error.localizedDescription
                return LiveWords()
            }
        }
        return started ? await transcriber.finishLive() : LiveWords()
    }

    /// The user holds a key. Words become available from `takeTyped` while they talk, unless the tone rewrites them.
    func startTyping() {
        isHeld = true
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
        let seconds = Double(samples.count) / 16_000
        replyExpired = false
        Task {
            var result: String?
            let liveWords = await live?.value ?? LiveWords()
            let liveResult = text(liveWords.words)
            if typer?.inserted.isEmpty == false {
                // Part of the text is in the field already, so add only what is missing.
                let rest = untyped + typer!.next(liveWords, final: true)
                untyped = ""
                count(typer!.inserted, language: typer!.language, seconds: seconds)
                deliver(rest.isEmpty ? nil : rest, reply: replyExpired ? nil : reply)
                await transcriber.unloadWhenIdle(after: 60)
                return
            }
            do {
                var language = liveLanguage
                // The whole recording tells more than its beginning did.
                if languageID == Self.auto {
                    language = try await transcriber.detect(samples, candidates: autoLanguages)?.language ?? language
                }
                if let language {
                    let full = try await transcriber.transcribe(samples, language: language, words: words)
                    let raw = Transcriber.best(full: full, live: language == liveLanguage ? liveResult : "")
                    liveText = raw
                    let text = await Cleanup.apply(raw, language: language, options: options)
                    if !text.isEmpty {
                        result = text
                        count(text, language: language, seconds: seconds)
                    }
                }
            } catch {
                message = error.localizedDescription
            }
            deliver(result, reply: replyExpired ? nil : reply)
            await transcriber.unloadWhenIdle(after: 60)
        }
    }

    /// Adds a finished dictation to the stats. The text itself is not kept.
    private func count(_ text: String, language: String, seconds: Double) {
        stats.add(text, language: language, seconds: seconds)
        stats.save()
    }

    func showToday() {
        page = .stats
        period = .today
        replay += 1
    }

    private func deliver(_ text: String?, reply: ((String?) -> Void)?) {
        if let reply {
            reply(text)
            set(.ready)
        } else if let text {
            Clipboard.copy(text)
            show(Notice(title: "Copied", detail: "Press ⌘V to paste"))
        } else {
            set(.ready)
        }
    }

    /// The app that asked for the text stopped waiting, so copy it when it is ready.
    func copyInstead() { replyExpired = true }

    /// Shows a short message in the popover.
    func show(_ notice: Notice, seconds: Double = 3) {
        self.notice = notice
        set(.notice)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            if self.phase == .notice, self.notice == notice { self.set(.ready) }
        }
    }

    func cancel() {
        guard phase == .listening else { return }
        _ = recorder.stop()
        chunks?.finish()
        set(.ready)
        Task { await transcriber.unloadWhenIdle(after: 60) }
    }

    /// Compares the level with the quietest recent one, because microphones differ.
    private func track(_ level: Float) {
        noise = min(noise * 1.005 + 0.00001, level)
        if level > max(noise * 3, 0.02) { lastVoice = .now }
    }

    private func set(_ new: Phase) {
        phase = new
        onPhase(new)
    }

    // MARK: Updates

    /// Checks at launch and then once a day. A failed check stays silent and is tried again in an hour.
    func checkForUpdates() {
        guard checksForUpdates else {
            if update != nil { update = nil }
            nextUpdateCheck = .distantPast
            return
        }
        guard Date() >= nextUpdateCheck else { return }
        nextUpdateCheck = Date() + 86_400
        Task {
            do {
                let found = try await Update.check(current: Update.installedVersion)
                if checksForUpdates { update = found }
            } catch {
                NSLog("Update check failed: \(error)")
                nextUpdateCheck = Date() + 3_600
            }
        }
    }

    /// What is new, on the first launch after an update and only then. A new install has nothing to compare with.
    func takeChangelog() -> String? {
        let version = Update.installedVersion
        // Versions before 1.0.0 recorded no version, but anyone who used one has these.
        let usedBefore = !seenVersion.isEmpty || inputSince > 0 || UserDefaults.standard.object(forKey: "history") != nil
        guard seenVersion != version else { return nil }
        seenVersion = version
        guard usedBefore, let url = Bundle.main.url(forResource: "changelog", withExtension: "md"),
              let notes = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return Update.changes(in: notes)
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
}
