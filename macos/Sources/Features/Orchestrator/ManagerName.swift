#if os(macOS)
import Foundation

/// The name you give an orchestrator, which the interface calls a manager.
enum ManagerName {
    static let longest = 40

    /// One line of plain text, short enough for a card, or nil when nothing is left of it. A name
    /// is read back from a file any program can write, so it's cleaned there too.
    static func clean(_ text: String?) -> String? {
        guard let text else { return nil }
        let plain = String(String.UnicodeScalarView(text.unicodeScalars.map {
            CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) ? " " : $0
        }))
        let line = plain.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let short = String(line.prefix(longest)).trimmingCharacters(in: .whitespaces)
        return short.isEmpty ? nil : short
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
