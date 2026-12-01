import Foundation

/// Removes formatting marks, which look wrong on screen and sound wrong aloud.
public enum PlainText {
    public static func clean(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in
                // Heading marks and bullets at the start of a line.
                String(line).replacingOccurrences(
                    of: #"^\s*(#{1,6}|[-*•])\s+"#, with: "", options: .regularExpression)
            }
            .joined(separator: "\n")
            // Bold and code marks. Single * and _ stay: "2 * 3", "file_name".
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
