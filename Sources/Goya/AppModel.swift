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
    @Published var phase = Phase.ready
    @Published var message: String?
    @Published var trusted = Accessibility.isTrusted
    @Published var history: [Entry] = AppModel.loadHistory()
    @AppStorage("language") var languageID = "en"
    @AppStorage("removeFillers") var removeFillers = true
    @AppStorage("tone") var tone = Tone.spoken

    var onPhase: (Phase, Float) -> Void = { _, _ in }

    var language: Language { Language.installed.first { $0.id == languageID } ?? Language.installed[0] }

    private let recorder = Recorder()
    private let transcriber = Transcriber()

    func press() {
        guard phase == .ready else { return }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
            message = "Allow the microphone, then try again."
            return
        }
        do {
            try recorder.start { [weak self] level in
                guard let self, self.phase == .listening else { return }
                self.onPhase(.listening, level)
            }
            message = nil
            set(.listening)
        } catch {
            message = error.localizedDescription
        }
    }

    func release() {
        guard phase == .listening else { return }
        let samples = recorder.stop()
        // Under 0.3 s is an accidental tap.
        guard samples.count > 4_800 else { return set(.ready) }
        set(.working)
        let language = language, removeFillers = removeFillers, tone = tone
        Task {
            do {
                let raw = try await transcriber.transcribe(samples, language: language)
                let text = await Cleanup.apply(raw, language: language.id, removeFillers: removeFillers, tone: tone)
                if !text.isEmpty {
                    Inserter.insert(text)
                    remember(text)
                }
            } catch {
                message = error.localizedDescription
            }
            set(.ready)
        }
    }

    private func set(_ new: Phase) {
        phase = new
        onPhase(new, 0)
    }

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
