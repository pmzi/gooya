import AVFoundation
import AppKit

/// Command-line checks that need no permissions:
///   Gooya --transcribe file.wav language|auto [custom words...]
///   Gooya --clean "text" language [tone] [custom tone]
///   Gooya --install language
///   Gooya --check-update current-version
///   Gooya --changelog notes.md
func runCommand(_ arguments: [String]) async throws {
    switch arguments[0] {
    case "--transcribe":
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: arguments[1]))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              let resampler = Resampler(from: file.processingFormat) else { throw GooyaError("Unreadable audio") }
        try file.read(into: buffer)
        let samples = resampler.convert(buffer), custom = Array(arguments.dropFirst(3))
        let transcriber = Transcriber()
        var language = arguments[2]
        if language == "auto" {
            let candidates = ProcessInfo.processInfo.environment["GOOYA_AUTO"]?.components(separatedBy: ",") ?? Catalog.shared.installedLanguages.map(\.id)
            language = try await transcriber.detect(samples, candidates: candidates)?.language ?? "en"
        }
        try await transcriber.beginLive(language, words: custom)
        var typer = LiveTyper(language: language, removeFillers: true)
        for start in stride(from: 0, to: samples.count, by: 1600) {
            let now = await transcriber.pushLive(Array(samples[start..<min(start + 1600, samples.count)]))
            let piece = typer.next(now)
            if !piece.isEmpty { print(String(format: "%5.1f s  %@", Double(start) / 16_000, piece)) }
        }
        let words = await transcriber.finishLive()
        print("  end    \(typer.next(words, final: true))\ntyped:    \(typer.inserted)")
        let live = text(words.words)
        let full = try await transcriber.transcribe(samples, language: language, words: custom)
        let raw = Transcriber.best(full: full, live: live)
        print("language: \(language)\nlive:     \(live)\nfull:     \(full)")
        print("final:    \(await Cleanup.apply(raw, language: language, options: CleanupOptions(words: custom)))")
    case "--clean":
        let tone = arguments.count > 3 ? Tone(rawValue: arguments[3]) ?? .spoken : .spoken
        let options = CleanupOptions(tone: tone, customTone: arguments.count > 4 ? arguments[4] : "")
        print(await Cleanup.apply(arguments[1], language: arguments[2], options: options))
    case "--check-update":
        print(try await Update.check(current: arguments[1]).map { "\($0.version) \($0.page)" } ?? "up to date")
    case "--changelog":
        print(Update.changes(in: try String(contentsOfFile: arguments[1], encoding: .utf8)) ?? "nothing")
    case "--install":
        guard let pack = Catalog.shared.pack(for: arguments[1]) else { throw GooyaError("Unknown language") }
        try await Catalog.shared.install(pack)
        print("installed \(pack.id)")
    default: throw GooyaError("Unknown command")
    }
}

// `main` stays synchronous: an async main would block the main queue once the app loop runs.
let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.count > 1, arguments[0].hasPrefix("--") {
    Task.detached {
        do {
            try await runCommand(arguments)
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
    dispatchMain()
} else {
    let app = NSApplication.shared
    let delegate = MainActor.assumeIsolated { AppDelegate() }
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
