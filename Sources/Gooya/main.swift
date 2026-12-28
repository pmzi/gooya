import AVFoundation
import AppKit

/// Command-line checks that need no permissions:
///   Gooya --transcribe file.wav language|auto [custom words...]
///   Gooya --clean "text" language [tone] [custom tone]
///   Gooya --install language
func runCommand(_ arguments: [String]) async throws {
    switch arguments[0] {
    case "--transcribe":
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: arguments[1]))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              let resampler = Resampler(from: file.processingFormat) else { throw GooyaError("Unreadable audio") }
        try file.read(into: buffer)
        let samples = resampler.convert(buffer), words = Array(arguments.dropFirst(3))
        let transcriber = Transcriber()
        var language = arguments[2]
        if language == "auto" {
            language = try await transcriber.detect(samples, candidates: Catalog.shared.installedLanguages.map(\.id)) ?? "en"
        }
        try await transcriber.beginLive(language, words: words)
        for start in stride(from: 0, to: samples.count, by: 1600) {
            _ = await transcriber.pushLive(Array(samples[start..<min(start + 1600, samples.count)]))
        }
        let live = await transcriber.finishLive()
        let full = try await transcriber.transcribe(samples, language: language, words: words)
        let raw = Transcriber.best(full: full, live: live)
        print("language: \(language)\nlive:     \(live)\nfull:     \(full)")
        print("final:    \(await Cleanup.apply(raw, language: language, options: CleanupOptions(words: words)))")
    case "--clean":
        let tone = arguments.count > 3 ? Tone(rawValue: arguments[3]) ?? .spoken : .spoken
        let options = CleanupOptions(tone: tone, customTone: arguments.count > 4 ? arguments[4] : "")
        print(await Cleanup.apply(arguments[1], language: arguments[2], options: options))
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
    app.setActivationPolicy(.accessory)
    app.run()
}
