import SwiftUI

extension Color {
    static let gooyaRed = Color(red: 1, green: 0x47 / 255, blue: 0x57 / 255)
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
    /// `-page Cleanup` on the command line opens that page.
    @State private var page = Page(rawValue: UserDefaults.standard.string(forKey: "page") ?? "") ?? .home

    var body: some View {
        NavigationSplitView {
            List(Page.allCases, selection: Binding($page)) { Label($0.rawValue, systemImage: $0.symbol).tag($0).listItemTint(.gooyaRed) }
                .navigationSplitViewColumnWidth(200)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    switch page {
                    case .home: HomeView(model: model)
                    case .languages: LanguagesView(model: model)
                    case .cleanup: CleanupView(model: model)
                    case .shortcuts: ShortcutsView(model: model)
                    }
                    if let message = model.message { Text(message).foregroundStyle(Color.gooyaRed) }
                }
                .padding(32)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color(red: 0x14 / 255, green: 0x14 / 255, blue: 0x15 / 255))
        }
        .tint(.gooyaRed)
        .preferredColorScheme(.dark)
    }
}

/// The current language: Auto, or one of the installed ones.
struct LanguagePicker: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Picker("Language", selection: $model.languageID) {
            Text("Auto").tag(AppModel.auto)
            Divider()
            ForEach(model.installed) { Text($0.name).tag($0.id) }
        }
        .labelsHidden()
        .fixedSize()
        .tint(.primary)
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
        HStack {
            Title(model.usesSingleKey ? "\(model.tapToTalk ? "Tap" : "Hold") \(model.talkKey.rawValue) and talk." : "Hold \(DictationService.shortcut) and talk.")
            Spacer()
            LanguagePicker(model: model)
        }
        Text(model.usesSingleKey
            ? "Click into a text field first. Words appear as you speak. \(model.tapToTalk ? "Tap again" : "Release") to finish."
            : "Click into a text field first. Words appear as you speak. Or tap it to start, and again to insert everything at once.")
            .foregroundStyle(.secondary)
        if model.singleKey, !model.trusted {
            VStack(alignment: .leading, spacing: 12) {
                Text("\(model.talkKey.rawValue) doesn't work yet").font(.headline)
                Text("macOS hides single keys from apps until you add them to \(Accessibility.settingName). This gives Gooya broad access to your Mac. Gooya uses it only to see your talk key and to type.")
                    .foregroundStyle(.secondary)
                Text(Accessibility.steps)
                HStack {
                    Button("Open Settings", action: Accessibility.request).buttonStyle(.borderedProminent)
                    Button("Use only \(DictationService.shortcut)") { model.singleKey = false }.tint(.primary)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        }
        if !model.micAllowed {
            HStack {
                Text("Gooya needs Microphone access to hear you.")
                Spacer()
                Button("Allow…", action: Microphone.request).buttonStyle(.borderedProminent)
            }
        }
        HStack(spacing: 16) {
            Button {
                model.phase == .listening ? model.finish() : model.begin()
            } label: {
                Image(systemName: model.phase == .listening ? "stop.fill" : "mic")
                    .font(.title2).foregroundStyle(.white)
                    .frame(width: 56, height: 56).background(Color.gooyaRed, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(model.phase == .working)
            VStack(alignment: .leading) {
                Text(status).font(.headline)
                Picker("Microphone", selection: $model.micID) {
                    Text("System default (\(model.defaultMic ?? "none"))").tag("")
                    Divider()
                    ForEach(model.mics) { Text($0.name).tag($0.id) }
                    // Keeps the choice while the device is unplugged.
                    if !model.micID.isEmpty, !model.mics.contains(where: { $0.id == model.micID }) {
                        Text("Not connected, using default").tag(model.micID)
                    }
                }
                .labelsHidden().fixedSize().tint(.primary)
                .disabled(model.phase == .listening)
            }
        }
        if model.phase != .ready, !model.liveText.isEmpty { Text(model.liveText) }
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
        case .ready: model.micAllowed ? "Ready to listen" : "Permission needed"
        case .listening: "Listening…"
        case .working: "Transcribing…"
        case .copied: "Copied. Press ⌘V to paste."
        }
    }
}

struct LanguagesView: View {
    @ObservedObject var model: AppModel
    @State private var search = ""

    private var rows: [(language: Language, pack: Pack)] {
        let search = search.trimmingCharacters(in: .whitespaces)
        return Catalog.shared.packs
            .flatMap { pack in pack.languages.map { ($0, pack) } }
            .filter { search.isEmpty || $0.0.name.localizedCaseInsensitiveContains(search) }
            .sorted { ($0.1.isInstalled ? 0 : 1, $0.0.name) < ($1.1.isInstalled ? 0 : 1, $1.0.name) }
    }

    var body: some View {
        HStack {
            Title("Languages")
            Spacer()
            LanguagePicker(model: model)
        }
        Text("Everything runs offline once downloaded. Auto picks among the installed languages.")
            .foregroundStyle(.secondary)
        TextField("Search languages", text: $search).textFieldStyle(.roundedBorder)
        LazyVStack(spacing: 0) {
            ForEach(rows, id: \.language.id) { row in
                HStack {
                    Text(row.language.name)
                    Spacer()
                    action(row.pack).tint(.primary)
                }
                .frame(height: 34)
                Divider()
            }
        }
    }

    @ViewBuilder private func action(_ pack: Pack) -> some View {
        if model.installing.contains(pack.id) {
            ProgressView().controlSize(.small)
        } else if pack.isBundled {
            Text("Built in").foregroundStyle(.secondary)
        } else if pack.isInstalled {
            Button("Remove") { model.remove(pack) }.help(shared(pack))
        } else {
            Button("Download \(pack.bytes / 1_000_000) MB") { model.install(pack) }.help(shared(pack))
        }
    }

    private func shared(_ pack: Pack) -> String {
        "Includes " + pack.languages.map(\.name).joined(separator: ", ")
    }
}

struct CleanupView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Title("Cleanup")
        Text("Uses Apple's on-device model. Your words never leave this Mac.").foregroundStyle(.secondary)
        let supported = model.languageID == AppModel.auto || Cleanup.supports(model.languageID)
        Group {
            Toggle("Remove filler words", isOn: $model.removeFillers).toggleStyle(.switch)
            Text("Rewrite tone").font(.headline)
            Picker("Rewrite tone", selection: $model.tone) {
                ForEach(Tone.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            if model.tone == .custom {
                TextField("For example: like a short, upbeat Slack message", text: $model.customTone, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
            }
        }
        .disabled(!supported)
        if !supported {
            Text("Apple's model can't edit \(model.languageName) on this Mac, so text is inserted as spoken.")
                .foregroundStyle(Color.gooyaRed)
        }
        Divider()
        Text("Custom words").font(.headline)
        Text("Names and jargon to listen for, one per line. Works in every language.").foregroundStyle(.secondary)
        TextEditor(text: $model.customWords)
            .font(.body)
            .scrollContentBackground(.hidden)
            .padding(8)
            .frame(height: 110)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct ShortcutsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Title("Shortcuts")
        Text("\(DictationService.shortcut) dictates into the text field you are in.").font(.headline)
        Text("Hold it and words appear as you speak. Or tap it to start, and again to insert everything at once; Escape cancels. Tapping is more accurate, and only tapping can rewrite the tone. Needs no extra permission.")
            .foregroundStyle(.secondary)
        Button("Change shortcut…") {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?Shortcuts")!)
        }
        Text("It is under Keyboard Shortcuts › Services › Text › Dictate with Gooya.").foregroundStyle(.secondary)
        Divider()
        Toggle("Use a single key", isOn: $model.singleKey).toggleStyle(.switch)
        Text("Watching a key like fn in every app needs a broad permission: macOS would let Gooya control your whole Mac.")
            .foregroundStyle(.secondary)
        if model.singleKey { singleKey }
    }

    @ViewBuilder private var singleKey: some View {
        if !model.trusted {
            HStack(alignment: .top) {
                Text(Accessibility.steps)
                Spacer()
                Button("Open Settings", action: Accessibility.request).buttonStyle(.borderedProminent)
            }
        }
        Picker("Talk key", selection: $model.talkKey) {
            ForEach(TalkKey.allCases) { Text($0.rawValue).tag($0) }
        }
        .fixedSize()
        Picker("Mode", selection: $model.tapToTalk) {
            Text("Hold to talk").tag(false)
            Text("Tap to start and stop").tag(true)
        }
        .pickerStyle(.radioGroup)
        if model.talkKey == .fn {
            Text("In System Settings › Keyboard, set “Press 🌐 key to” to “Do Nothing”.").foregroundStyle(.secondary)
        }
    }
}

/// Hangs under the menu bar icon while the user talks.
struct LiveView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(model.phase == .working ? "Writing" : model.phase == .copied ? "Copied" : "Listening").foregroundStyle(Color.gooyaRed).fontWeight(.semibold)
                Spacer()
                Text([model.liveLanguage.flatMap { Catalog.shared.language($0)?.name } ?? "Auto", model.micName]
                    .compactMap { $0 }.joined(separator: " · "))
                    .foregroundStyle(.secondary).lineLimit(1)
            }
            .font(.caption)
            // Only the newest lines matter while talking.
            Text(model.liveText.isEmpty ? "…" : model.liveText)
                .lineLimit(3)
                .truncationMode(.head)
                // A fixed height, so the panel does not resize as words arrive.
                .frame(maxWidth: .infinity, minHeight: 52, maxHeight: 52, alignment: .topLeading)
            HStack {
                if model.phase == .copied {
                    Text("Press ⌘V to paste")
                } else {
                    Text(model.usesSingleKey
                        ? "\(model.tapToTalk ? "Tap" : "Release") \(model.talkKey.rawValue) to finish"
                        : model.isTyping ? "Release to finish" : "\(DictationService.shortcut) to insert")
                    Spacer()
                    if !model.isTyping { Text("esc to cancel") }
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 340)
        .background(Color(red: 0x1C / 255, green: 0x1C / 255, blue: 0x1E / 255), in: RoundedRectangle(cornerRadius: 14))
        .environment(\.colorScheme, .dark)
    }
}
