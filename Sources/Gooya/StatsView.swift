import SwiftUI
import UniformTypeIdentifiers

/// Repeats the recap for as long as someone can see it. It shows one drawn picture after another, because a
/// SwiftUI animation here makes the whole window lay itself out for every frame.
private struct RecapPlayer: NSViewRepresentable {
    let recap: Recap
    /// Nil shows only the last frame.
    let started: Date?

    final class Screen: NSView {
        private let renderer: ImageRenderer<RecapScene>
        private var player: RecapPlayer
        private var timer: Timer?
        private var observer: NSObjectProtocol?

        init(_ player: RecapPlayer) {
            self.player = player
            renderer = ImageRenderer(content: RecapScene(recap: player.recap, time: 0))
            renderer.scale = 1.5
            renderer.isOpaque = true
            super.init(frame: .zero)
            wantsLayer = true
            layerContentsRedrawPolicy = .never
            layer?.contentsGravity = .resizeAspect
            setAccessibilityElement(true)
            setAccessibilityRole(.image)
        }

        required init?(coder: NSCoder) { nil }

        func show(_ player: RecapPlayer) {
            self.player = player
            setAccessibilityLabel("\(player.recap.title): \(player.recap.stats.words) \(player.recap.caption). \(player.recap.joke)")
            draw()
            run()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = window.map { window in
                NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) {
                    [weak self] _ in MainActor.assumeIsolated { self?.run() }
                }
            }
            run()
        }

        /// Runs only while the window is visible.
        private func run() {
            guard player.started != nil, window?.occlusionState.contains(.visible) == true else {
                timer?.invalidate()
                timer = nil
                return
            }
            guard timer == nil else { return }
            let timer = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.draw() } }
            // Also while a menu is open or the page scrolls.
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }

        private func draw() {
            let time = player.started.map { max(Date.now.timeIntervalSince($0), 0).truncatingRemainder(dividingBy: RecapScene.duration) }
            renderer.content = RecapScene(recap: player.recap, time: time ?? RecapScene.duration)
            layer?.contents = renderer.cgImage
        }
    }

    func makeNSView(context: Context) -> Screen { Screen(self) }

    func updateNSView(_ view: Screen, context: Context) { view.show(self) }
}

struct StatsView: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var started = Date.now
    @State private var status = ExportStatus.idle

    private static let side = 380.0
    private var recap: Recap { Recap(model.period, of: model.stats) }

    var body: some View {
        HStack(spacing: 12) {
            Title("Stats")
            Spacer()
            Picker("Period", selection: $model.period) { ForEach(Period.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            ExportMenu(status: status, words: recap.stats.words, pick: export)
        }
        // The cards fall over what is below.
        .zIndex(1)
        HStack(alignment: .top, spacing: 20) {
            RecapPlayer(recap: recap, started: reduceMotion ? nil : started)
                .frame(width: Self.side, height: Self.side)
                .clipShape(RoundedRectangle(cornerRadius: 14))
            VStack(spacing: 0) {
                ForEach((0..<7).reversed(), id: \.self) { ago in day(Stats.daysAgo(ago)) }
            }
            .frame(height: Self.side)
        }
        .onChange(of: model.replay) { started = .now }
        .onChange(of: model.period) { started = .now }
        Text("Gooya keeps these numbers on this Mac. It never keeps your words.").foregroundStyle(.secondary)
    }

    /// One of the last seven days, as a face that grows with its words.
    private func day(_ date: Date) -> some View {
        let words = model.stats.day(date).words
        return HStack(spacing: 10) {
            Canvas { context, size in
                var face = Face(words: words)
                face.showsCursor = false
                let unit = 1.3 + min(log10(Double(words) + 1) / 4, 1)
                face.draw(in: context, foot: CGPoint(x: size.width / 2 + 1.5 * unit, y: size.height / 2 + 6.9 * unit), unit: unit)
            }
            .frame(width: 44, height: 54)
            Text(Stats.format(date, "EEE")).foregroundStyle(.secondary)
            Spacer()
            Text(words.formatted(.number.notation(.compactName).locale(Locale(identifier: "en_US")))).fontWeight(.bold).monospacedDigit()
        }
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Stats.format(date, "EEEE")): \(words) words")
    }

    private func export(_ kind: ExportKind) {
        // The one on screen now, even if the day changes while a video is made.
        let recap = recap
        model.message = nil
        Task {
            do {
                switch kind {
                case .copy:
                    let image = NSImage(cgImage: try RecapExport.image(recap), size: NSSize(width: RecapScene.side, height: RecapScene.side))
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([image])
                    finish("Copied")
                case .picture:
                    guard let file = ask(for: .png, name: recap.title) else { return }
                    try RecapExport.savePicture(recap, to: file)
                    finish("Saved", file: file)
                case .video:
                    guard let file = ask(for: .mpeg4Movie, name: recap.title) else { return }
                    status = .filming(0)
                    try await RecapExport.saveVideo(recap, to: file) { progress in
                        // Every change lays out the window, so skip the small ones.
                        let rounded = (progress * 50).rounded(.down) / 50
                        if status != .filming(rounded) { status = .filming(rounded) }
                    }
                    finish("Saved", file: file)
                }
            } catch {
                status = .idle
                model.message = error.localizedDescription
            }
        }
    }

    /// Shows the result on the button for a moment.
    private func finish(_ text: String, file: URL? = nil) {
        let done = ExportStatus.done(text, file: file)
        status = done
        DispatchQueue.main.asyncAfter(deadline: .now() + (file == nil ? 2 : 6)) { if status == done { status = .idle } }
    }

    private func ask(for type: UTType, name: String) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = "Gooya \(name)"
        return panel.runModal() == .OK ? panel.url : nil
    }
}
