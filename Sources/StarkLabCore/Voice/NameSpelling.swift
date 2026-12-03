import Foundation

/// Names speech recognition spells the common way. The user asked for "Raj" always to be "Raaj".
public enum NameSpelling {
    /// Whole words only, so "Rajasthan" is left alone.
    public static func correct(_ text: String) -> String {
        text.replacingOccurrences(
            of: #"(?<![\p{L}\p{N}])raj(?![\p{L}\p{N}])"#, with: "Raaj",
            options: [.regularExpression, .caseInsensitive])
    }
}
