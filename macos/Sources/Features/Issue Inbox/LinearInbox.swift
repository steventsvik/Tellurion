#if os(macOS)
import Foundation
import os

/// The Linear API key, in the user's Keychain. It is read only to ask Linear for the issues
/// assigned to them, and goes nowhere else.
enum LinearKeychain {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "com.steventsvik.ghostty-extreme") + ".linear",
         kSecAttrAccount as String: "api-key"]
    }

    /// Whether a key is stored, without reading it.
    static var exists: Bool {
        var attributes = query
        attributes[kSecReturnAttributes as String] = true
        return SecItemCopyMatching(attributes as CFDictionary, nil) == errSecSuccess
    }

    static func read() -> String? {
        var request = query
        request[kSecReturnData as String] = true
        var result: AnyObject?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ key: String) -> Bool {
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = Data(key.utf8)
        item[kSecAttrLabel as String] = "Tellurion: Linear API key"
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func delete() { SecItemDelete(query as CFDictionary) }
}

/// What Linear is asked for the inbox, and what's made of its answer.
enum LinearInbox {
    static let endpoint = URL(string: "https://api.linear.app/graphql")!
    /// A test copy's stand-in for Linear (`TELLURION_TEST_LINEAR`); nil in a shipped app.
    static var server: URL? { TestHooks.linearServer.flatMap(URL.init(string:)) }
    /// How much of an issue's description a task's prompt carries.
    static let descriptionLimit = 1200

    static let query = """
        { viewer { assignedIssues(first: 30, orderBy: updatedAt, filter: { state: { type: { nin: ["completed", "canceled"] } } }) \
        { nodes { identifier title description url updatedAt state { name } labels { nodes { name } } } } } }
        """

    /// A key as Linear makes them: one word, not long. Nothing else is sent anywhere.
    static func isKey(_ key: String) -> Bool {
        !key.isEmpty && key.count <= 200 && key.unicodeScalars.allSatisfy { $0.isASCII && $0.value > 32 && $0.value < 127 }
    }

    /// "ENG-123": a team's letters and a number. It names a branch, so nothing else passes.
    static func isIdentifier(_ text: String) -> Bool {
        text.range(of: #"^[A-Za-z][A-Za-z0-9]{0,9}-[0-9]{1,7}\z"#, options: .regularExpression) != nil
    }

    /// Linear's own address for an issue, or nothing.
    static func address(_ url: String?) -> String {
        guard let url, url.hasPrefix("https://linear.app/"), !url.contains(where: \.isWhitespace), url.count < 300 else { return "" }
        return url
    }

    static func request(key: String, to url: URL = endpoint) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "Authorization")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["query": query])
        return request
    }

    private static let dates: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    /// The issues in Linear's answer, or nil when it isn't one (a bad key answers with errors).
    static func items(_ data: Data) -> [InboxItem]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let viewer = (object["data"] as? [String: Any])?["viewer"] as? [String: Any],
              let nodes = (viewer["assignedIssues"] as? [String: Any])?["nodes"] as? [[String: Any]] else { return nil }
        return nodes.compactMap { node in
            guard let key = node["identifier"] as? String, isIdentifier(key) else { return nil }
            let labels = (((node["labels"] as? [String: Any])?["nodes"] as? [[String: Any]]) ?? [])
                .compactMap { $0["name"] as? String }.map { ScheduledGitHub.line($0, limit: 30) }
            let state = ((node["state"] as? [String: Any])?["name"] as? String).map { ScheduledGitHub.line($0, limit: 30) } ?? ""
            return InboxItem(kind: .linear, number: Int(key.split(separator: "-").last ?? "") ?? 0,
                             title: ScheduledGitHub.line(node["title"] as? String ?? ""),
                             url: address(node["url"] as? String), author: state, labels: Array(labels.prefix(4)),
                             updated: (node["updatedAt"] as? String).flatMap(dates.date(from:)), root: "",
                             key: key.uppercased(),
                             details: ScheduledGitHub.line(node["description"] as? String ?? "", limit: descriptionLimit))
        }
    }
}
#endif
