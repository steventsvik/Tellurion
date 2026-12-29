#if os(macOS)
import Foundation

/// What Decepticon's launcher prints, read into what the workspace shows. Everything it says
/// is shown plain and bounded.
extension DecepticonWorkspace {
    // MARK: Reading what the launcher prints

    nonisolated static func parseServices(_ output: String) -> [Service] {
        guard let data = output.data(using: .utf8),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return rows.prefix(64).compactMap { row in
            let name = row["Service"] as? String ?? row["Name"] as? String ?? row["service"] as? String
            guard let name, !name.isEmpty else { return nil }
            let state = row["State"] as? String ?? row["Status"] as? String ?? "unknown"
            let health = row["Health"] as? String ?? row["Status"] as? String ?? ""
            return Service(name: DecepticonText.plain(name, limit: 60), state: DecepticonText.plain(state, limit: 40),
                           health: DecepticonText.plain(health, limit: 60))
        }
    }

    /// Whether the doctor JSON says a required check failed. A report without `ok` is not
    /// treated as a failure: the text is still useful on versions that changed their schema.
    nonisolated static func doctorProblem(_ output: String) -> Bool {
        guard let data = output.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ok = object["ok"] as? Bool else { return false }
        return !ok
    }

    /// The rows of `decepticon engagements`: a name, padded, then `red approved` or
    /// `not approved`. Only a row that ends in exactly `red approved` is ready; `not approved`
    /// and anything this doesn't recognize are not. A long name is followed by one space, so
    /// the state is read from the end of the row.
    nonisolated static func parseEngagements(_ output: String) -> [Engagement] {
        output.split(separator: "\n").prefix(500).compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("No engagements") else { return nil }
            for (state, ready) in [(" red approved", true), (" not approved", false)] where line.hasSuffix(state) {
                let name = String(line.dropLast(state.count)).trimmingCharacters(in: .whitespaces)
                guard DecepticonLaunch.isName(name) else { return nil }
                return Engagement(name: name, ready: ready)
            }
            // A name alone, as an older launcher might print it. Anything that isn't a name
            // isn't shown: better no row than one that can't be opened.
            return DecepticonLaunch.isName(line) ? Engagement(name: line, ready: false) : nil
        }
    }

    nonisolated static func summary(of doctor: String) -> String {
        if doctorProblem(doctor) {
            return "Decepticon's diagnostics found a problem. Run `\(typedLauncher) doctor --no-update` in the console to see which."
        }
        if let data = doctor.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], object["ok"] as? Bool == true {
            return "Decepticon's diagnostics pass."
        }
        let text = DecepticonText.plain(doctor, limit: 400)
        return text.isEmpty ? "Decepticon's diagnostics gave no answer." : text
    }
}

extension DecepticonScope {
    /// Whether the engagement already has the file its scope is enforced from.
    static func exists(name: String, home: URL = DecepticonEnvironment.home) -> Bool {
        FileManager.default.fileExists(atPath: home.appendingPathComponent("workspace/\(name)/plan/roe.json").path)
    }

    /// Whether the name is in use in Decepticon's workspace by anything but an empty folder.
    static func taken(name: String, home: URL = DecepticonEnvironment.home) -> Bool {
        let root = home.appendingPathComponent("workspace/\(name)")
        guard (try? FileManager.default.attributesOfItem(atPath: root.path)) != nil else { return false }
        return (try? FileManager.default.contentsOfDirectory(atPath: root.path))?.isEmpty != true
    }
}
/// How many of Decepticon's requests wait for the user, and nothing else. The sidebar is in
/// every window and watches this, not the workspace, so nothing else that changes there makes
/// it draw again.
@MainActor
final class DecepticonNeeds: ObservableObject {
    static let shared = DecepticonNeeds()
    @Published private(set) var count = 0

    func set(_ next: Int) {
        if count != next { count = next }
    }
}
#endif
