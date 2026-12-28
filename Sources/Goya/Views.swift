import SwiftUI

extension Color {
    static let goyaRed = Color(red: 1, green: 0x47 / 255, blue: 0x57 / 255)
}

enum Page: String, CaseIterable, Identifiable {
    case home = "Home", languages = "Languages", cleanup = "Cleanup", shortcuts = "Shortcuts"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .home: "house"
        case .languages: "globe"
        case .cleanup: "sparkles"
        case .shortcuts: "keyboard"
        }
    }
}

struct RootView: View {
    @ObservedObject var model: AppModel
    @State private var page: Page? = .home

    var body: some View {
        NavigationSplitView {
            List(Page.allCases, selection: $page) { Label($0.rawValue, systemImage: $0.symbol).tag($0) }
                .navigationSplitViewColumnWidth(200)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    switch page ?? .home {
                    case .home: HomeView(model: model)
                    case .languages: LanguagesView(model: model)
                    case .cleanup: CleanupView(model: model)
                    case .shortcuts: ShortcutsView()
                    }
                }
                .padding(32)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .tint(.goyaRed)
        .preferredColorScheme(.dark)
    }
}

private struct Title: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 28, weight: .bold)) }
}

struct HomeView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Title("Hold fn and talk.")
        Text("Release, and the text lands where your cursor is.").foregroundStyle(.secondary)
        if !model.trusted {
            HStack {
                Text("Goya needs Accessibility access to see the fn key and paste.")
                Spacer()
                Button("Allow…") { Accessibility.request() }.buttonStyle(.borderedProminent)
            }
        }
        HStack(spacing: 16) {
            Button {
                model.phase == .listening ? model.release() : model.press()
            } label: {
                Image(systemName: model.phase == .listening ? "stop.fill" : "mic")
                    .font(.title2).foregroundStyle(.white)
                    .frame(width: 56, height: 56).background(Color.goyaRed, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(model.phase == .working)
            VStack(alignment: .leading) {
                Text(status).font(.headline)
                Text("\(model.language.name), on this Mac.").foregroundStyle(.secondary)
            }
        }
        if let message = model.message { Text(message).foregroundStyle(Color.goyaRed) }
        if !model.history.isEmpty {
            HStack {
                Text("History").font(.headline)
                Spacer()
                Button("Clear") { model.clearHistory() }
            }
            ForEach(model.history) { entry in
                Divider()
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text(entry.date, style: .time).foregroundStyle(.secondary).frame(width: 72, alignment: .leading)
                    Text(entry.text).textSelection(.enabled)
                }
            }
        }
    }

    private var status: String {
        switch model.phase {
        case .ready: "Ready to listen"
        case .listening: "Listening…"
        case .working: "Transcribing…"
        }
    }
}

struct LanguagesView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Title("Languages")
        Text("Installed, offline. Goya listens for one language at a time.").foregroundStyle(.secondary)
        Picker("Language", selection: $model.languageID) {
            ForEach(Language.installed) { Text($0.name).tag($0.id) }
        }
        .pickerStyle(.radioGroup)
        .labelsHidden()
    }
}

struct CleanupView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Title("Cleanup")
        Text("Uses Apple's on-device model. Your words never leave this Mac.").foregroundStyle(.secondary)
        let supported = Cleanup.supports(model.languageID)
        Group {
            Toggle("Remove filler words", isOn: $model.removeFillers).toggleStyle(.switch)
            Picker("Rewrite tone", selection: $model.tone) {
                ForEach(Tone.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 460)
        }
        .disabled(!supported)
        if !supported {
            Text("Apple's model can't edit \(model.language.name) on this Mac, so text is inserted as spoken.")
                .foregroundStyle(Color.goyaRed)
        }
    }
}

struct ShortcutsView: View {
    var body: some View {
        Title("Shortcuts")
        LabeledContent("Push to talk", value: "Hold fn").frame(maxWidth: 320)
        Text("In System Settings › Keyboard, set “Press 🌐 key to” to “Do Nothing”.")
            .foregroundStyle(.secondary)
    }
}
