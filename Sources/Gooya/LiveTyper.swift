import Foundation

/// Decides which live words are safe to insert. Inserted text can't be corrected later, so a word waits
/// until two different updates agree on it and more words follow it, or its sentence is settled.
struct LiveTyper {
    let language: String
    let removeFillers: Bool
    /// Everything handed out so far.
    private(set) var inserted = ""
    private var done: [String] = []
    private var previous: [String] = []
    private var latest: [String] = []

    init(language: String, removeFillers: Bool) {
        self.language = language
        self.removeFillers = removeFillers
    }

    /// The text to insert now. `final` releases every remaining word.
    mutating func next(_ live: LiveWords, final: Bool = false) -> String {
        let words = live.words
        let keys = words.map { Self.key($0.text) }
        // Most audio chunks bring no update, and those must not count as agreement.
        guard keys != latest || final || live.settled > done.count else { return "" }
        if keys != latest {
            previous = latest
            latest = keys
        }
        let start = position(in: keys)
        var end = keys.count
        if !final {
            let agreed = zip(keys, previous).prefix { $0 == $1 }.count
            end = max(live.settled, min(agreed, keys.count - 2))
        }
        guard end > start else { return "" }
        done += keys[start..<end]
        let fillers = removeFillers ? Self.fillers[String(language.prefix(2))] ?? [] : []
        var piece = ""
        for word in words[start..<end] where !fillers.contains(Self.key(word.text)) {
            let before = piece.isEmpty ? inserted : piece
            if !before.isEmpty, word.join != true, !before.hasSuffix("\n") { piece += " " }
            piece += word.text
        }
        inserted += piece
        return piece
    }

    /// Where the words not yet inserted begin. The recognizer may have revised earlier words into more or
    /// fewer ones, so look near the expected place for the best match with the last inserted words.
    private func position(in keys: [String]) -> Int {
        let expected = done.count
        let recent = Array(done.suffix(4).reversed())
        var best = (score: Int.min, index: min(expected, keys.count))
        for index in max(0, expected - 4)...max(0, expected + 4) where index <= keys.count {
            let matches = zip(recent, keys[..<index].reversed()).filter { $0 == $1 }.count
            let score = matches * 3 - abs(index - expected)
            if score > best.score { best = (score, index) }
        }
        return best.index
    }

    private static func key(_ text: String) -> String {
        let letters = text.lowercased().filter { $0.isLetter || $0.isNumber }
        return letters.isEmpty ? text : letters
    }

    /// Per language, because "um" is a word in German and Portuguese.
    private static let fillers: [String: Set<String>] = [
        "en": ["um", "umm", "uhm", "uh", "uhh", "erm", "hmm"],
        "de": ["äh", "ähm", "öh", "öhm", "hmm"],
        "fr": ["euh", "heu", "hmm"],
        "es": ["eh", "ehm", "em", "mmm"],
        "it": ["ehm", "eh", "mmm"],
    ]
}
