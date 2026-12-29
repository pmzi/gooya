import Foundation

/// Tells whether GitHub has a newer Mac release. It only looks: the user downloads and installs it.
struct Update: Equatable {
    let version: String

    var page: URL { URL(string: "https://github.com/pmzi/gooya/releases/tag/v\(version)")! }

    /// The release tagged `tag`, when it is a Mac release newer than `current`.
    init?(tag: String, newerThan current: String) {
        guard tag.wholeMatch(of: #/v\d+\.\d+\.\d+/#) != nil else { return nil }
        version = String(tag.dropFirst())
        guard version.compare(current, options: .numeric) == .orderedDescending else { return nil }
    }

    /// GitHub's "latest" release is the Mac one: the others are published as pre-releases.
    static func check(current: String) async throws -> Update? {
        struct Release: Decodable { let tag_name: String }
        let url = URL(string: "https://api.github.com/repos/pmzi/gooya/releases/latest")!
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw GooyaError("Could not check for updates.") }
        return Update(tag: try JSONDecoder().decode(Release.self, from: data).tag_name, newerThan: current)
    }

    /// The "New in" part of release notes, as plain text.
    static func changes(in notes: String) -> String? {
        let lines = notes.components(separatedBy: .newlines)
        guard let start = lines.firstIndex(where: { $0.hasPrefix("## New in ") }) else { return nil }
        let text = lines.dropFirst(start + 1).prefix { !$0.hasPrefix("## ") }.joined(separator: "\n")
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "\n- ", with: "\n• ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text.hasPrefix("- ") ? "• " + text.dropFirst(2) : text
    }

    static var installedVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }
}
