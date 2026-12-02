import Foundation

/// Cuts a reply that is still being written into sentences that can be spoken
/// one at a time, so STARK can start talking before the reply is finished.
///
/// Feed it the whole text so far each time. It returns only the sentences that
/// are complete and haven't been returned before. A sentence counts as complete
/// when its full stop, question mark or exclamation mark is followed by a space
/// or a new line, so "3.5" and a half-written ending are left alone.
public struct SentenceSplitter: Sendable {
    /// Short sentences are joined to the next one, so speech doesn't come in jerks.
    public static let minimumLength = 24

    private static let closers: Set<Character> = ["\"", "'", ")", "]", "\u{201D}", "\u{2019}"]
    private static let abbreviations: Set<String> = [
        "mr", "mrs", "ms", "dr", "prof", "st", "vs", "e.g", "i.e", "approx",
    ]

    /// How many characters of the text have been handed out, with the space after.
    private var handedOut = 0

    public init() {}

    /// With `isFinal`, whatever is left over is returned too.
    public mutating func feed(_ text: String, isFinal: Bool) -> [String] {
        let characters = Array(text)
        guard characters.count >= handedOut else { return [] }

        var pieces: [String] = []
        var start = handedOut
        var index = start
        while index < characters.count {
            if let end = Self.boundary(in: characters, at: index),
               Self.length(of: characters[start..<end]) >= Self.minimumLength {
                let piece = String(characters[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !piece.isEmpty { pieces.append(piece) }
                var next = end
                while next < characters.count, characters[next].isWhitespace { next += 1 }
                start = next
                index = next
                handedOut = next
            } else {
                index += 1
            }
        }

        if isFinal {
            let rest = String(characters[start...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !rest.isEmpty { pieces.append(rest) }
            handedOut = characters.count
        }
        return pieces
    }

    /// Where a sentence that ends at `index` stops, or nil if none does.
    private static func boundary(in characters: [Character], at index: Int) -> Int? {
        let character = characters[index]
        if character == "\n" { return index + 1 }
        guard ".!?\u{2026}".contains(character) else { return nil }

        var end = index + 1
        while end < characters.count, closers.contains(characters[end]) { end += 1 }
        // The ending is only certain once a space or new line follows it.
        guard end < characters.count, characters[end].isWhitespace else { return nil }
        if character == "." && isAbbreviationOrListNumber(characters, dotAt: index) { return nil }
        return end
    }

    private static func isAbbreviationOrListNumber(_ characters: [Character], dotAt index: Int) -> Bool {
        var begin = index
        while begin > 0, characters[begin - 1].isLetter || characters[begin - 1].isNumber
            || characters[begin - 1] == "." {
            begin -= 1
        }
        let word = String(characters[begin..<index]).lowercased()
        if abbreviations.contains(word) { return true }
        // "1." at the start of a line is a list number, not the end of a sentence.
        return !word.isEmpty && word.allSatisfy(\.isNumber) && (begin == 0 || characters[begin - 1] == "\n")
    }

    private static func length(of slice: ArraySlice<Character>) -> Int {
        slice.filter { !$0.isWhitespace }.count
    }
}
