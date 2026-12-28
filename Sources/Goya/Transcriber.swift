import AVFoundation
import CTinyASR

/// A recognition language and the model pack that serves it.
struct Language: Identifiable, Hashable {
    let id: String
    let name: String
    let pack: String

    static let installed = [
        Language(id: "en", name: "English", pack: "en-es-it-pt"),
        Language(id: "es", name: "Spanish", pack: "en-es-it-pt"),
        Language(id: "it", name: "Italian", pack: "en-es-it-pt"),
        Language(id: "pt", name: "Portuguese", pack: "en-es-it-pt"),
        Language(id: "fa", name: "Persian", pack: "fa"),
    ]
}

struct TranscriptionError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Owns the TinyASR handles. TinyASR is not thread-safe per object, so the actor serializes calls.
/// Only one pack stays loaded, to keep memory small.
actor Transcriber {
    private var models: OpaquePointer?
    private var loadedPack: String?

    static var modelDirectory: URL {
        if let path = ProcessInfo.processInfo.environment["GOYA_MODELS"] { return URL(fileURLWithPath: path) }
        return Bundle.main.resourceURL!.appendingPathComponent("models")
    }

    func load(_ language: Language) throws {
        guard loadedPack != language.pack else { return }
        unload()
        var error = [CChar](repeating: 0, count: 512)
        let directory = Self.modelDirectory
        models = tinyasr_load_file(
            directory.appendingPathComponent("\(language.pack).tzf").path,
            directory.appendingPathComponent("silero_vad.onnx").path,
            &error, error.count)
        guard models != nil else { throw TranscriptionError(String(cString: error)) }
        tinyasr_set_threads(models, 4)
        loadedPack = language.pack
    }

    func unload() {
        if let models { tinyasr_free(models) }
        models = nil
        loadedPack = nil
    }

    /// `samples` are mono 16 kHz floats.
    func transcribe(_ samples: [Float], language: Language) throws -> String {
        try load(language)
        var error = [CChar](repeating: 0, count: 512)
        guard let file = tinyasr_file_new(models, language.id, 0, &error, error.count) else {
            throw TranscriptionError(String(cString: error))
        }
        defer { tinyasr_file_free(file) }

        var pieces: [String] = []
        func drain() {
            struct Piece: Decodable { let text: String }
            while let json = tinyasr_file_next(file) {
                let data = Data(String(cString: json).utf8)
                pieces += ((try? JSONDecoder().decode([Piece].self, from: data)) ?? []).map(\.text)
            }
        }
        samples.withUnsafeBufferPointer { tinyasr_file_push(file, $0.baseAddress, $0.count) }
        drain()
        tinyasr_file_finish(file)
        drain()
        return pieces.joined(separator: " ")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
