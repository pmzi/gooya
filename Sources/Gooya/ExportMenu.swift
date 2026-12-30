import SwiftUI

enum ExportKind: CaseIterable {
    case copy, picture, video

    var title: String {
        switch self {
        case .copy: "Copy"
        case .picture: "Picture"
        case .video: "Video"
        }
    }

    var detail: String {
        switch self {
        case .copy: "Paste it in a chat"
        case .picture: "Square PNG"
        case .video: "\(Int(RecapScene.duration)) seconds, MP4"
        }
    }
}

enum ExportStatus: Equatable {
    case idle
    /// From 0 to 1.
    case filming(Double)
    /// With a file, clicking the button shows it in the Finder.
    case done(String, file: URL?)
}

/// One small button. Its options drop out of it as cards, and it then shows how the export is going.
struct ExportMenu: View {
    let status: ExportStatus
    let words: Int
    let pick: (ExportKind) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isOpen = false

    var body: some View {
        Button(action: press) { label }
            .buttonStyle(Squish())
            .disabled(isFilming)
            .background { if isOpen { closers } }
            .overlay(alignment: .topTrailing) { cards.offset(y: 36) }
    }

    /// Floats over the page, so it takes no space.
    private var cards: some View {
        VStack(spacing: 8) {
            ForEach(Array(ExportKind.allCases.enumerated()), id: \.element) { index, kind in
                if isOpen {
                    ExportCard(kind: kind, words: words) {
                        close()
                        pick(kind)
                    }
                    .transition(reduceMotion ? .opacity : .modifier(active: Drop(progress: 0, index: index), identity: Drop(progress: 1, index: index)))
                    .animation(reduceMotion ? .default : .spring(duration: 0.45, bounce: 0.4).delay(Double(index) * 0.06), value: isOpen)
                }
            }
        }
        .frame(width: 200)
        .padding(8)
        .background {
            if isOpen {
                RoundedRectangle(cornerRadius: 20).fill(Color(white: 0.1))
                    .strokeBorder(.white.opacity(0.1))
                    .shadow(color: .black.opacity(0.5), radius: 16, y: 8)
                    .transition(.opacity)
            }
        }
        .fixedSize()
    }

    /// A click anywhere else closes the cards, and so does Escape.
    private var closers: some View {
        ZStack {
            Color.clear.contentShape(Rectangle()).frame(width: 4000, height: 4000).onTapGesture(perform: close)
            Button("Close", action: close).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
        }
    }

    private var isFilming: Bool { if case .filming = status { true } else { false } }

    private func press() {
        if case .done(_, let file?) = status {
            NSWorkspace.shared.activateFileViewerSelecting([file])
        } else {
            withAnimation(.spring(duration: 0.45, bounce: 0.4)) { isOpen.toggle() }
        }
    }

    private func close() { withAnimation(.easeOut(duration: 0.18)) { isOpen = false } }

    private var label: some View {
        HStack(spacing: 6) {
            switch status {
            case .idle:
                Image(systemName: "square.and.arrow.up")
                Text("Export")
            case .filming(let progress):
                Image(systemName: "film")
                Text("\(Int(progress * 100))%").monospacedDigit()
            case .done(let text, let file):
                Image(systemName: "checkmark.circle.fill")
                Text(text)
                if file != nil { Text("Show").underline() }
            }
        }
        .font(.callout.weight(.semibold))
        .foregroundStyle(.white)
        .fixedSize()
        .padding(.horizontal, 12)
        .frame(height: 28)
        .background {
            // While filming, the red fills the button from the left.
            GeometryReader { area in
                ZStack(alignment: .leading) {
                    Color.gooyaRed.opacity(0.3)
                    Color.gooyaRed.frame(width: area.size.width * filled)
                }
            }
        }
        .clipShape(Capsule())
        .contentShape(Capsule())
        .help(helpText)
    }

    private var filled: Double { if case .filming(let progress) = status { progress } else { 1 } }

    private var helpText: String { if case .done(_, _?) = status { "Show in Finder" } else { "Take your recap with you" } }

    /// Cards fall out of the button and swing into place.
    private struct Drop: ViewModifier {
        let progress: Double
        let index: Int

        func body(content: Content) -> some View {
            content
                .rotationEffect(.degrees((1 - progress) * (index % 2 == 0 ? -9 : 9)), anchor: .top)
                .scaleEffect(0.6 + 0.4 * progress, anchor: .top)
                .offset(y: (1 - progress) * -60 * Double(index + 1))
                .opacity(progress)
        }
    }
}

/// Gives a little when pressed.
private struct Squish: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(duration: 0.25, bounce: 0.5), value: configuration.isPressed)
    }
}

/// An option with a small drawing of what you get. It wakes up under the pointer.
private struct ExportCard: View {
    let kind: ExportKind
    let words: Int
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                drawing
                    .frame(width: 60, height: 60)
                    .rotationEffect(.degrees(isHovered ? 0 : -5))
                    .scaleEffect(isHovered ? 1.08 : 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.title).font(.headline)
                    Text(kind.detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(Color(white: isHovered ? 0.21 : 0.16), in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(isHovered ? Color.gooyaRed : .white.opacity(0.12)) }
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(Squish())
        .onHover { isHovered = $0 }
        .animation(.spring(duration: 0.3, bounce: 0.5), value: isHovered)
        .accessibilityLabel("\(kind.title), \(kind.detail)")
    }

    @ViewBuilder private var drawing: some View {
        switch kind {
        case .copy:
            ZStack {
                sheet.opacity(0.35).offset(x: isHovered ? 9 : 5, y: isHovered ? -8 : -5)
                sheet.overlay { face(unit: 2.3) }.offset(x: -3, y: 3)
            }
        case .picture:
            // An instant photo.
            RoundedRectangle(cornerRadius: 3).fill(.white).frame(width: 48, height: 56)
                .overlay(alignment: .top) { dark.overlay { face(unit: 2.3) }.frame(width: 40, height: 40).padding(.top, 4) }
        case .video:
            // A piece of film.
            RoundedRectangle(cornerRadius: 4).fill(.black).frame(width: 60, height: 48)
                .overlay { dark.overlay { face(unit: 2, mouth: isHovered ? 1 : 0.5) }.frame(width: 42, height: 40) }
                .overlay(alignment: .leading) { holes.padding(.leading, 2.5) }
                .overlay(alignment: .trailing) { holes.padding(.trailing, 2.5) }
        }
    }

    private var dark: some View { Color(red: 0x2A / 255, green: 0x2A / 255, blue: 0x2E / 255) }

    private var sheet: some View {
        RoundedRectangle(cornerRadius: 7).fill(Color(red: 0x3A / 255, green: 0x3A / 255, blue: 0x40 / 255)).frame(width: 44, height: 44)
    }

    private var holes: some View {
        VStack(spacing: 4) { ForEach(0..<5) { _ in RoundedRectangle(cornerRadius: 1).fill(.white.opacity(0.75)).frame(width: 4, height: 4.5) } }
    }

    private func face(unit: Double, mouth: Double? = nil) -> some View {
        Canvas { context, size in
            var face = Face(words: max(1, min(words, 4999)), mouth: mouth)
            face.showsCursor = false
            // The cursor's empty place would push the face to the left.
            face.draw(in: context, foot: CGPoint(x: size.width / 2 + 1.5 * unit, y: size.height / 2 + 6.9 * unit), unit: unit)
        }
    }
}
