import SwiftUI

/// Shown once after an update, from the "New in" part of the release notes.
struct WhatsNewView: View {
    let version: String
    let changes: String
    var close: () -> Void = {}

    /// An icon for each title in the release notes. Others get sparkles.
    private static let symbols = [
        "Persian + English": "character.bubble", "Better rewrite tones": "wand.and.stars",
        "What's new": "gift", "Update notice": "arrow.down.circle",
        "Stats": "chart.bar", "Export": "square.and.arrow.up", "Today's Recap": "moon.stars", "Private": "lock",
    ]

    /// "• Title: detail" lines. A line without a title is all detail.
    private var items: [(title: String, detail: String)] {
        changes.split(separator: "\n").map { line in
            let text = line.hasPrefix("• ") ? String(line.dropFirst(2)) : String(line)
            guard let colon = text.range(of: ": ") else { return ("", text) }
            return (String(text[..<colon.lowerBound]), String(text[colon.upperBound...]))
        }
    }

    var body: some View {
        VStack(spacing: 24) {
            VStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72)
                Text("What's new in Gooya").font(.system(size: 26, weight: .bold))
                Text("Version \(version)").foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 18) {
                ForEach(items, id: \.detail) { item in
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: Self.symbols[item.title] ?? "sparkles")
                            .font(.title2)
                            .foregroundStyle(Color.gooyaRed)
                            .frame(width: 44, height: 44)
                            .background(Color.gooyaRed.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 3) {
                            if !item.title.isEmpty { Text(item.title).font(.headline) }
                            Text(item.detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            Button(action: close) { Text("Continue").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
        }
        .padding(32)
        .frame(width: 460)
        .background(Color(red: 0x14 / 255, green: 0x14 / 255, blue: 0x15 / 255))
        .tint(.gooyaRed)
        .environment(\.colorScheme, .dark)
    }
}
