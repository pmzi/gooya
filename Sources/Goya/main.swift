import AVFoundation
import AppKit

/// `Goya --transcribe file.wav [language]` runs the recognizer and cleanup without the UI.
func transcribeFile(_ path: String, languageID: String) async throws {
    guard let language = Language.installed.first(where: { $0.id == languageID }) else {
        throw TranscriptionError("Unknown language \(languageID)")
    }
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
          let resampler = Resampler(from: file.processingFormat) else { throw TranscriptionError("Unreadable audio") }
    try file.read(into: buffer)
    let raw = try await Transcriber().transcribe(resampler.convert(buffer), language: language)
    print("raw:     \(raw)")
    print("cleaned: \(await Cleanup.apply(raw, language: language.id, removeFillers: true, tone: .spoken))")
}

// `main` stays synchronous: an async main would block the main queue once the app loop runs.
let arguments = CommandLine.arguments
if arguments.count > 3, arguments[1] == "--clean" {
    // `Goya --clean "text" language [tone]`
    Task.detached {
        let tone = arguments.count > 4 ? Tone(rawValue: arguments[4]) ?? .spoken : .spoken
        print(await Cleanup.apply(arguments[2], language: arguments[3], removeFillers: true, tone: tone))
        exit(0)
    }
    dispatchMain()
} else if arguments.count > 2, arguments[1] == "--transcribe" {
    Task.detached {
        do {
            try await transcribeFile(arguments[2], languageID: arguments.count > 3 ? arguments[3] : "en")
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
