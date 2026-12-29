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
                .safeAreaInset(edge: .top) {
                    HStack(spacing: 10) {
                        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 40, height: 40)
                        Text("Gooya").font(.title3.bold())
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
                }
                .safeAreaInset(edge: .bottom) {
                    HStack {
                        Link("GitHub", destination: URL(string: "https://github.com/pmzi/gooya")!)
                        Spacer()
                        Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                            .foregroundStyle(.secondary)
                    }
                    .font(.callout)
                    .padding(14)
                }
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    switch page {
                    case .home: HomeView(model: model)
                    case .languages: LanguagesView(model: model)
                    case .cleanup: CleanupView(model: model)
                    case .shortcuts: ShortcutsView(model: model)
                    }
                    if let message = model.message { InfoBox { Text(message) } }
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

/// Something the user should know: a soft box with a colored left edge.
private struct InfoBox<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(.vertical, 12)
            .padding(.leading, 17)
            .padding(.trailing, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.gooyaRed.opacity(0.09))
            .overlay(alignment: .leading) { Color.gooyaRed.frame(width: 3) }
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

struct HomeView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack {
            Title("Hold \(model.keyName) and talk.")
            Spacer()
            LanguagePicker(model: model)
        }
        if let update = model.update {
            InfoBox {
                HStack {
                    Text("Gooya \(update.version) is available.")
                    Spacer()
                    Link("Download…", destination: update.page).buttonStyle(.borderedProminent)
                }
            }
        }
        Text("Click into a text field first. " + (model.hasTone && model.editsAnyLanguage
            ? "The text appears when you release, because the \(model.tone.rawValue) tone rewrites all of it."
            : "Words appear as you speak. Release to finish."))
            .foregroundStyle(.secondary)
        if model.hasTone, !model.uneditedLanguages.isEmpty {
            InfoBox { Text("Languages that Apple's model doesn't support are typed as spoken.") }
        }
        if model.input != .ready {
            InfoBox {
                Text("Type in every app").font(.headline)
                Text("Some apps, such as Telegram and WhatsApp, only take text from an input method. Gooya has a hidden one. macOS will warn that it can access what you type; Gooya's only inserts your words and never receives your keys.")
                    .foregroundStyle(.secondary)
                Button("Set Up…", action: model.setUpInput).buttonStyle(.borderedProminent)
            }
        }
        if !model.micAllowed {
            InfoBox {
                HStack {
                    Text("Gooya needs Microphone access to hear you.")
                    Spacer()
                    Button("Allow…", action: Microphone.request).buttonStyle(.borderedProminent)
                }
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
        Divider()
        Toggle("Check for updates", isOn: $model.checksForUpdates).toggleStyle(.switch)
            .onChange(of: model.checksForUpdates) { model.checkForUpdates() }
        Text("Asks GitHub once a day whether there is a newer version. Nothing is installed for you.")
            .foregroundStyle(.secondary)
    }

    private var status: String {
        switch model.phase {
        case .ready: model.micAllowed ? "Ready to listen" : "Permission needed"
        case .listening: "Listening…"
        case .working: "Transcribing…"
        case .notice: model.notice.title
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
        Text("Everything runs offline once downloaded. Auto picks between the languages you check. Fewer languages make it more reliable.")
            .foregroundStyle(.secondary)
        TextField("Search languages", text: $search).textFieldStyle(.roundedBorder)
        LazyVStack(spacing: 0) {
            ForEach(rows, id: \.language.id) { row in
                HStack {
                    Text(row.language.name)
                    Spacer()
                    if row.pack.isInstalled {
                        Toggle("Auto", isOn: Binding { model.autoLanguages.contains(row.language.id) } set: { model.setAuto(row.language.id, $0) })
                            .toggleStyle(.checkbox)
                    }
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
        InfoBox { Text("Only works for languages that Apple's model supports. Others are typed as spoken.") }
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
        .disabled(!model.editsAnyLanguage)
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
        Text("Hold a key while you talk, and release it to finish. Escape cancels.")
            .foregroundStyle(.secondary)
        Divider()
        Toggle("Use a single key", isOn: $model.singleKey).toggleStyle(.switch)
        if model.singleKey {
            Picker("Talk key", selection: $model.talkKey) {
                ForEach(TalkKey.allCases) { Text($0.rawValue).tag($0) }
            }
            .fixedSize()
            .tint(.primary)
            InfoBox { Text("\(model.talkKey.rawValue) stops doing its normal job while Gooya is open. Apps that were open when you first installed Gooya need to be reopened once.") }
        }
        Divider()
        HStack {
            Text("Shortcut").font(.headline)
            Spacer()
            if model.input != .ready {
                Text(model.shortcutName).foregroundStyle(.secondary)
            } else {
                if model.shortcut != .standard, !model.isRecordingShortcut {
                    Button("Reset") {
                        model.shortcut = .standard
                        model.onShortcut()
                    }
                    .tint(.primary)
                }
                ShortcutRecorder(model: model)
            }
        }
        Text(model.input == .ready
            ? "Works the same way\(model.singleKey ? ", next to \(model.talkKey.rawValue)" : ""). Click it and press the new keys."
            : "Finish the setup on Home to change it.")
            .foregroundStyle(.secondary)
            .onChange(of: model.singleKey) { model.applySingleKey() }
            .onChange(of: model.talkKey) { model.applySingleKey() }
    }
}

/// Shows the shortcut, and records a new one after a click. Escape cancels.
private struct ShortcutRecorder: View {
    @ObservedObject var model: AppModel
    @State private var monitor: Any?

    var body: some View {
        Button(model.isRecordingShortcut ? "Press keys…" : model.shortcut.name) {
            model.isRecordingShortcut ? stop() : start()
        }
        .tint(model.isRecordingShortcut ? .gooyaRed : .primary)
        .onDisappear(perform: stop)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stop() }
    }

    private func start() {
        model.isRecordingShortcut = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                stop()
            } else if let shortcut = Shortcut(event) {
                model.shortcut = shortcut
                stop()
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if model.isRecordingShortcut { model.isRecordingShortcut = false }
    }
}

/// Hangs under the menu bar icon while the user talks.
struct LiveView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(model.phase == .working ? "Writing" : model.phase == .notice ? model.notice.title : "Listening").foregroundStyle(Color.gooyaRed).fontWeight(.semibold)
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
                if model.phase == .notice {
                    Text(model.notice.detail)
                } else {
                    Text(model.isHeld ? "Release to finish" : "Press Stop in Gooya to finish")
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
