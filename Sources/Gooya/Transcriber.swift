import CTinyASR
import Foundation

struct Word: Decodable {
    let text: String
    /// True when the word is written without a space before it.
    let join: Bool?
}

private struct Event: Decodable {
    let type: String
    let words, open, tail: [Word]?
}

struct LiveWords {
    var words: [Word] = []
    /// The first `settled` words will not change any more.
    var settled = 0
}

func text(_ words: [Word]) -> String {
    words.reduce(into: "") { result, word in
        if !result.isEmpty, word.join != true, !result.hasSuffix("\n") { result += " " }
        result += word.text
    }.trimmingCharacters(in: .whitespacesAndNewlines)
}

private func decode<T: Decodable>(_ json: UnsafePointer<CChar>?) -> [T] {
    guard let json else { return [] }
    return (try? JSONDecoder().decode([T].self, from: Data(String(cString: json).utf8))) ?? []
}

/// Owns the TinyASR handles. They are not thread-safe, so the actor serializes every call.
/// One pack is loaded at a time and dropped when idle: loading takes about 0.1 s.
actor Transcriber {
    private var models: OpaquePointer?
    private var loadedPack: String?
    private var detector: OpaquePointer?
    private var session: OpaquePointer?
    private var committed: [Word] = []
    /// Words that may still change. Kept between pushes, because most pushes bring no events.
    private var pending: [Word] = []
    private var use = 0

    private static let vad = Pack.bundled.appendingPathComponent("silero_vad.onnx")

    private func load(_ language: String) throws {
        use += 1
        guard let pack = Catalog.shared.pack(for: language), pack.isInstalled else {
            throw GooyaError("Download this language first.")
        }
        guard loadedPack != pack.id else { return }
        unload()
        var error = [CChar](repeating: 0, count: 512)
        models = tinyasr_load_file(pack.file.path, Self.vad.path, &error, error.count)
        guard models != nil else { throw GooyaError(String(cString: error)) }
        tinyasr_set_threads(models, 4)
        loadedPack = pack.id
    }

    private func unload() {
        endLive()
        if let models { tinyasr_free(models) }
        models = nil
        loadedPack = nil
        if let detector { tinylid_free(detector) }
        detector = nil
    }

    /// Frees the models unless they are used again within `seconds`.
    func unloadWhenIdle(after seconds: Double) async {
        let current = use
        try? await Task.sleep(for: .seconds(seconds))
        if use == current, session == nil { unload() }
    }

    // MARK: Language detection

    struct Guess {
        let language: String
        /// From 0 to 1: how far it is ahead of the other candidates.
        let share: Float
        /// Seconds of speech heard, without silence and noise.
        let speech: Double
    }

    /// The likeliest of `candidates`, or nil when there is no speech.
    func detect(_ samples: [Float], candidates: [String]) throws -> Guess? {
        use += 1
        if detector == nil {
            let model = try Data(contentsOf: Pack.bundled.appendingPathComponent("tinylid.bin"))
            let vad = try Data(contentsOf: Self.vad)
            detector = model.withUnsafeBytes { tinylid_load($0.bindMemory(to: UInt8.self).baseAddress, model.count) }
            guard detector != nil else { throw GooyaError("The language detector could not be loaded.") }
            _ = vad.withUnsafeBytes { tinylid_set_vad(detector, $0.bindMemory(to: UInt8.self).baseAddress, vad.count) }
        }
        var voice = [Float](repeating: 0, count: samples.count)
        let speech = max(0, tinylid_speech(detector, samples, samples.count, &voice))
        func ask(_ candidates: String) -> (language: String, score: Float)? {
            var code = [CChar](repeating: 0, count: 64), score: Float = 0
            guard tinylid_detect(detector, samples, samples.count, candidates, &code, code.count, &score) == 1 else { return nil }
            return (String(cString: code), score)
        }
        // The detector hears codes, not ids. Where two ids share a code, the plain one wins.
        var ids: [String: String] = [:]
        for id in candidates where ids[Catalog.shared.code(id)] == nil || Catalog.shared.code(id) == id {
            ids[Catalog.shared.code(id)] = id
        }
        let codes = ids.keys.sorted()
        guard let best = ask(codes.joined(separator: ",")) else { return nil }
        // Scores are low for short speech even when the choice is clear, so compare them with each other.
        let total = codes.reduce(Float(0)) { $0 + ($1 == best.language ? best.score : ask($1)?.score ?? 0) }
        return Guess(language: ids[best.language] ?? best.language, share: total > 0 ? best.score / total : 0, speech: Double(speech) / 16_000)
    }

    // MARK: Live text

    func beginLive(_ language: String, words: [String]) throws {
        try load(language)
        endLive()
        var error = [CChar](repeating: 0, count: 512)
        session = tinyasr_session_new(models, Catalog.shared.code(language), nil, 0, 0, &error, error.count)
        guard session != nil else { throw GooyaError(String(cString: error)) }
        if !words.isEmpty { tinyasr_session_set_context(session, words.joined(separator: ", "), nil, nil, 0) }
    }

    func pushLive(_ samples: [Float]) -> LiveWords {
        apply(decode(tinyasr_session_push(session, samples, samples.count)))
    }

    func finishLive() -> LiveWords {
        guard session != nil else { return LiveWords() }
        let result = apply(decode(tinyasr_session_finish(session)))
        endLive()
        return result
    }

    func endLive() {
        if let session { tinyasr_session_free(session) }
        session = nil
        committed = []
        pending = []
    }

    private func apply(_ events: [Event]) -> LiveWords {
        for event in events {
            switch event.type {
            case "commit":
                committed += event.words ?? []
                pending = []
            case "replace":
                committed = event.words ?? []
                pending = []
            case "partial": pending = (event.open ?? []) + (event.tail ?? [])
            default: break
            }
        }
        return LiveWords(words: committed + pending, settled: committed.count)
    }

    // MARK: Final text

    /// Full-context pass over the whole recording: mono 16 kHz floats.
    func transcribe(_ samples: [Float], language: String, words: [String]) throws -> String {
        try load(language)
        var error = [CChar](repeating: 0, count: 512)
        guard let file = tinyasr_file_new(models, Catalog.shared.code(language), 0, &error, error.count) else {
            throw GooyaError(String(cString: error))
        }
        defer { tinyasr_file_free(file) }
        if !words.isEmpty { tinyasr_file_set_context(file, words.joined(separator: ", "), nil, nil, 0) }
        var result: [Word] = []
        func drain() { while let json = tinyasr_file_next(file) { result += decode(json) } }
        tinyasr_file_push(file, samples, samples.count)
        drain()
        tinyasr_file_finish(file)
        drain()
        return text(result)
    }

    /// The full pass reads better but sometimes drops a clause before a pause. The live text keeps it.
    static func best(full: String, live: String) -> String {
        Double(full.count) < Double(live.count) * 0.85 ? live : full
    }
}
