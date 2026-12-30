import Foundation
import NaturalLanguage

/// What one day added up to. Only counts, never the words themselves.
struct DayStats: Codable, Equatable {
    var words = 0
    var dictations = 0
    var seconds = 0.0
    /// Words per language id.
    var languages: [String: Int] = [:]

    static func + (a: DayStats, b: DayStats) -> DayStats {
        DayStats(words: a.words + b.words, dictations: a.dictations + b.dictations, seconds: a.seconds + b.seconds,
                 languages: a.languages.merging(b.languages, uniquingKeysWith: +))
    }
}

struct Stats {
    /// `-statsFile demo.json` on the command line uses other numbers and leaves the real ones alone.
    static let file = UserDefaults.standard.string(forKey: "statsFile").map { URL(fileURLWithPath: $0) }
        ?? URL.applicationSupportDirectory.appendingPathComponent("Gooya/stats.json")

    /// By day, such as "2026-12-29".
    private(set) var days: [String: DayStats] = [:]

    static func load(from file: URL = file) -> Stats {
        guard let data = try? Data(contentsOf: file) else { return Stats() }
        if let days = try? JSONDecoder().decode([String: DayStats].self, from: data) { return Stats(days: days) }
        // Keep a file that can't be read, because the next save would replace it.
        let damaged = file.deletingPathExtension().appendingPathExtension("damaged.json")
        try? FileManager.default.removeItem(at: damaged)
        try? FileManager.default.moveItem(at: file, to: damaged)
        return Stats()
    }

    func save(to file: URL = file) {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(days).write(to: file, options: .atomic)
        } catch {
            NSLog("Stats could not be saved: \(error)")
        }
    }

    mutating func add(_ text: String, language: String, seconds: Double, on date: Date = .now) {
        let words = Self.countWords(text)
        guard words > 0 else { return }
        let key = Self.key(date)
        days[key] = (days[key] ?? DayStats())
            + DayStats(words: words, dictations: 1, seconds: seconds, languages: [language: words])
    }

    func day(_ date: Date) -> DayStats { days[Self.key(date)] ?? DayStats() }

    var total: DayStats { days.values.reduce(DayStats(), +) }

    /// Knows languages that put no spaces between words, such as Japanese.
    static func countWords(_ text: String) -> Int {
        // The tokenizer splits Persian words at their half-spaces.
        let text = text.replacingOccurrences(of: "\u{200C}", with: "")
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        return tokenizer.tokens(for: text.startIndex..<text.endIndex).count
    }

    static func key(_ date: Date) -> String { format(date, "yyyy-MM-dd") }

    /// Always Gregorian and English, whatever calendar the Mac uses.
    static func format(_ date: Date, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    static func daysAgo(_ count: Int) -> Date {
        Calendar(identifier: .gregorian).date(byAdding: .day, value: -count, to: .now)!
    }
}

enum Period: String, CaseIterable, Identifiable {
    case today = "Today", yesterday = "Yesterday", week = "7 days", all = "All time"
    var id: String { rawValue }
}

/// Everything the recap shows.
struct Recap: Equatable {
    var title: String
    var stats: DayStats
    /// Picks the joke, so the same day keeps the same one.
    var seed: Int

    init(title: String, stats: DayStats, seed: Int = 0) {
        (self.title, self.stats, self.seed) = (title, stats, seed)
    }

    init(_ period: Period, of stats: Stats) {
        let date = Stats.daysAgo(period == .yesterday ? 1 : 0)
        seed = Int(Stats.format(date, "D")) ?? 0
        switch period {
        case .today, .yesterday:
            title = Stats.format(date, "EEEE, MMMM d")
            self.stats = stats.day(date)
        case .week:
            title = "The last 7 days"
            self.stats = (0..<7).map { stats.day(Stats.daysAgo($0)) }.reduce(DayStats(), +)
        case .all:
            title = "Since we met"
            self.stats = stats.total
        }
    }

    var caption: String {
        let word = stats.words == 1 ? "word" : "words"
        return stats.languages.count > 1 ? "\(word) in \(stats.languages.count) languages" : word
    }

    var facts: [(value: String, label: String)] {
        guard stats.words > 0 else { return [] }
        var facts = [(stats.dictations.formatted(.number.locale(Locale(identifier: "en_US"))), stats.dictations == 1 ? "dictation" : "dictations"),
                     (Self.duration(stats.seconds), "talking")]
        // Many people type about 40 words a minute.
        let saved = Double(stats.words) / 40 * 60 - stats.seconds
        if saved >= 60 { facts.append(("~" + Self.duration(saved), "typing skipped")) }
        return facts
    }

    var joke: String {
        let jokes: [String]
        // The Gettysburg Address has 272 words in its best known version.
        let ratio = Double(stats.words) / 272
        let speeches = ratio.formatted(.number.precision(.fractionLength(0...(ratio < 10 ? 1 : 0))).locale(Locale(identifier: "en_US")))
        let lincoln = speeches == "1"
            ? "About one Gettysburg Address.\nLincoln wants his speech back."
            : "That's \(speeches) Gettysburg Addresses.\nLincoln stopped at one."
        switch stats.words {
        case 0: jokes = ["Not a word. The cursor blinked alone.", "Gooya sat by the phone. Nobody called.", "Your keyboard thinks it won."]
        case 1: jokes = ["One word. It had better be a good one."]
        case ..<50: jokes = ["Strong, silent type. Mostly silent.", "Your keyboard didn't even notice.", "Just clearing your throat, then?"]
        case ..<272: jokes = ["Enough for one very passive-aggressive email.", "Your keyboard is starting to ask questions.", "Your fingers took a coffee break."]
        case ..<1000: jokes = [lincoln, "Your keyboard has filed a missing person report.", "Your fingers are officially on vacation."]
        case ..<5000: jokes = [lincoln, "Your keyboard is updating its résumé.", "Somewhere, a podcast is missing its host."]
        default: jokes = [lincoln, "Your jaw is asking about overtime pay.", "Your keyboard has moved out. It took the mouse."]
        }
        return jokes[seed % jokes.count]
    }

    private static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        if total < 60 { return "\(total) s" }
        if total < 3600 { return "\(total / 60) min" }
        return total % 3600 < 60 || total >= 36_000 ? "\(total / 3600) h" : "\(total / 3600) h \(total % 3600 / 60) min"
    }
}
