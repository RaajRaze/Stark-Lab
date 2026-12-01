import Foundation

/// A sentence split into words. Matching ignores case, but what's extracted (a
/// note, a search, a song title) keeps the capitals as written.
struct Words: Equatable, Sendable {
    private(set) var original: [String]
    private(set) var lower: [String]

    init(_ text: String) {
        let punctuation = CharacterSet(charactersIn: ",.!?;:\"“”‘’'")
        original = text.split(whereSeparator: \.isWhitespace)
            .map { $0.trimmingCharacters(in: punctuation) }
            .filter { !$0.isEmpty }
        lower = original.map { $0.lowercased().replacingOccurrences(of: "’", with: "'") }
    }

    private init(original: [String], lower: [String]) {
        self.original = original
        self.lower = lower
    }

    var text: String { original.joined(separator: " ") }
    var phrase: String { lower.joined(separator: " ") }
    var isEmpty: Bool { lower.isEmpty }
    var count: Int { lower.count }

    private subscript(range: Range<Int>) -> Words {
        Words(original: Array(original[range]), lower: Array(lower[range]))
    }

    func isAny(of phrases: [String]) -> Bool { phrases.contains(phrase) }

    /// What follows the longest of these openings, if something does.
    func after(_ openings: [String]) -> Words? {
        for opening in openings.sorted(by: { $0.count > $1.count }) {
            let parts = opening.split(separator: " ").map(String.init)
            if count > parts.count, Array(lower.prefix(parts.count)) == parts {
                return self[parts.count..<count]
            }
        }
        return nil
    }

    /// What comes before the longest of these endings, if something does.
    func before(_ endings: [String]) -> Words? {
        for ending in endings.sorted(by: { $0.count > $1.count }) {
            let parts = ending.split(separator: " ").map(String.init)
            if count > parts.count, Array(lower.suffix(parts.count)) == parts {
                return self[0..<(count - parts.count)]
            }
        }
        return nil
    }

    func removingOpenings(_ openings: [String]) -> Words {
        var result = self
        while let rest = result.after(openings) { result = rest }
        return result
    }

    func removingEndings(_ endings: [String]) -> Words {
        var result = self
        while let rest = result.before(endings) { result = rest }
        return result
    }

    /// Splits at the first or last place the separator appears, with words on both sides.
    func split(at separator: String, last: Bool = false) -> (Words, Words)? {
        let parts = separator.split(separator: " ").map(String.init)
        guard count >= parts.count + 2 else { return nil }
        let starts = (1...(count - parts.count - 1)).filter {
            Array(lower[$0..<($0 + parts.count)]) == parts
        }
        guard let start = last ? starts.last : starts.first else { return nil }
        return (self[0..<start], self[(start + parts.count)..<count])
    }
}
