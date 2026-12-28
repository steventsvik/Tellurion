#if os(macOS)
import Foundation

/// The name you give an orchestrator, which the interface calls a manager.
enum ManagerName {
    static let longest = 40
    /// One character can be any number of marks piled on a letter, so those are counted too.
    private static let longestParts = 160

    /// One line of plain text, short enough for a card, or nil when nothing is left of it. A name
    /// is read back from a file any program can write, so it's cleaned there too.
    static func clean(_ text: String?) -> String? {
        guard let text else { return nil }
        let parts = Array(text.unicodeScalars)
        let plain = String(String.UnicodeScalarView(parts.indices.map { index in
            let part = parts[index]
            guard CharacterSet.controlCharacters.contains(part) || CharacterSet.newlines.contains(part) else { return part }
            // What joins two emoji into one counts as a control character; anywhere else it's unseen.
            let joins = part == "\u{200D}" && index > 0 && index + 1 < parts.count && isPicture(parts[index - 1]) && isPicture(parts[index + 1])
            return joins ? part : " "
        }))
        let line = plain.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let short = String(String(String.UnicodeScalarView(line.unicodeScalars.prefix(longestParts))).prefix(longest)).trimmingCharacters(in: .whitespaces)
        return short.isEmpty ? nil : short
    }

    private static func isPicture(_ part: Unicode.Scalar) -> Bool {
        part.value == 0xFE0F || part.value > 0xFF && part.properties.isEmoji
    }

    /// What it's called until you name it.
    static func standard(folder: String) -> String { ProjectPath.title(folder) + " manager" }

    /// How an agent is told who a message is from: always the same word, with the name in
    /// brackets as a label. Whatever could end the label, or read as anything but a name, goes.
    static func forAgents(_ name: String?) -> String {
        let allowed = CharacterSet.alphanumerics.union(.init(charactersIn: " -_.'&+#"))
        let label = clean(name).map { String(String.UnicodeScalarView($0.unicodeScalars.filter(allowed.contains))) }.flatMap(clean)
        return label.map { "Manager (\($0))" } ?? "Manager"
    }
}
#endif
