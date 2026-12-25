#if os(macOS)
import Foundation

/// One thing that can be said about an agent's work without asking a model.
struct ProofFact: Identifiable, Equatable {
    enum Tone: Equatable {
        /// Shown to be so: the check passed.
        case good
        /// Worth knowing, nothing to do.
        case plain
        /// Look at this before accepting the work.
        case look
        /// Something failed.
        case bad
    }

    let id: String
    let tone: Tone
    let title: String
    var detail: String?
    /// The changed file it's about, to open its diff.
    var path: String?

    var needsLooking: Bool { tone == .look || tone == .bad }
}

/// Reads an agent's diff and its project's check for what they show, and for the ways work can
/// look finished without being it: a test deleted, skipped or left with less to check.
enum ProofFacts {
    /// How the project's check stands for the work.
    enum Check: Equatable {
        /// The project has none, or Project checks is off.
        case none
        /// There is one, with no result for this work.
        case notRun
        case running(String)
        case passed(String)
        case failed(String, summary: String)
    }

    static func read(_ files: [ReviewFile], check: Check) -> [ProofFact] {
        [self.check(check)] + read(files)
    }

    /// What the diff alone shows. It reads every changed line of the tests, so it is worth
    /// keeping for as long as the files are the same (see `ProofOfWork.facts`).
    static func read(_ files: [ReviewFile]) -> [ProofFact] { [tests(files)] + warnings(files) }

    /// The page's headline.
    static func headline(_ facts: [ProofFact]) -> String {
        let look = facts.filter { $0.tone == .look }.count
        let things = look == 0 ? nil : "\(look) thing\(look == 1 ? "" : "s") to look at"
        let check = facts.first { $0.id == "check" }
        switch check?.tone {
        case .bad: return ["The check failed", things].compactMap { $0 }.joined(separator: " · ")
        case .good: return ["The check passed", things].compactMap { $0 }.joined(separator: " · ")
        default: return things.map { "Not checked · \($0)" } ?? "Not checked yet"
        }
    }

    // MARK: Each fact

    static func check(_ check: Check) -> ProofFact {
        switch check {
        case .none:
            return ProofFact(id: "check", tone: .plain, title: "No check is set for this project",
                             detail: "Give it one in Checks, such as npm test, and it runs whenever an agent finishes.")
        case .notRun:
            return ProofFact(id: "check", tone: .plain, title: "The project's check hasn't run on this work")
        case .running(let command):
            return ProofFact(id: "check", tone: .plain, title: "The check is running", detail: command)
        case .passed(let command):
            return ProofFact(id: "check", tone: .good, title: "The check passed", detail: command)
        case .failed(let command, let summary):
            return ProofFact(id: "check", tone: .bad, title: "The check failed", detail: "\(command): \(summary)")
        }
    }

    private static func tests(_ files: [ReviewFile]) -> ProofFact {
        let tests = files.filter { isTest($0.path) && $0.status != .deleted }
        if !tests.isEmpty {
            let added = tests.reduce(0) { $0 + $1.added }
            return ProofFact(id: "tests", tone: .plain, title: "\(count(tests.count, "test file")) changed",
                             detail: "\(count(added, "line")) added", path: tests.first?.path)
        }
        guard files.contains(where: { isCode($0.path) && $0.added > 0 }) else {
            return ProofFact(id: "tests", tone: .plain, title: "No code changed that a test would cover")
        }
        return ProofFact(id: "tests", tone: .look, title: "Code changed and no test did")
    }

    private static func warnings(_ files: [ReviewFile]) -> [ProofFact] {
        var facts: [ProofFact] = []
        func look(_ id: String, _ title: String, _ matching: [ReviewFile], _ detail: String? = nil) {
            guard let first = matching.first else { return }
            facts.append(ProofFact(id: id, tone: .look, title: title, detail: detail ?? names(matching), path: first.path))
        }
        let tests = files.filter { isTest($0.path) || $0.oldPath.map(isTest) == true }
        let deleted = tests.filter { $0.status == .deleted }
        look("tests-deleted", "\(count(deleted.count, "test file")) deleted", deleted)
        look("tests-skipped", "A test was switched off", tests.filter { net($0, isSkip) > 0 })
        look("tests-weaker", "Tests check less than before", tests.filter { $0.status != .deleted && net($0, isAssertion) < 0 })
        look("secrets", "A file that usually holds secrets", files.filter { $0.status != .deleted && isSecret($0.path) })
        look("migrations", "The database's structure changes", files.filter { isMigration($0.path) })
        look("dependencies", "What the project depends on changed", files.filter { manifests.contains($0.name.lowercased()) })
        look("ci", "How the project is built or released changed", files.filter { isPipeline($0.path) })
        return facts
    }

    /// Lines added that `matches` holds for, less those removed.
    private static func net(_ file: ReviewFile, _ matches: (String) -> Bool) -> Int {
        file.hunks.reduce(0) { total, hunk in
            total + hunk.lines.reduce(0) { sum, line in
                guard line.kind != .context, matches(line.text) else { return sum }
                return sum + (line.kind == .added ? 1 : -1)
            }
        }
    }

    private static func names(_ files: [ReviewFile]) -> String {
        files.prefix(3).map(\.name).joined(separator: ", ") + (files.count > 3 ? " and \(files.count - 3) more" : "")
    }

    private static func count(_ number: Int, _ noun: String) -> String { "\(number) \(noun)\(number == 1 ? "" : "s")" }

    // MARK: What a file or line is

    static func isTest(_ path: String) -> Bool {
        let parts = path.lowercased().split(separator: "/").map(String.init)
        guard let name = parts.last, isCode(path) else { return false }
        if parts.dropLast().contains(where: { ["test", "tests", "__tests__", "spec", "specs", "e2e"].contains($0) }) { return true }
        let stem = (name as NSString).deletingPathExtension
        return stem.hasPrefix("test_") || [".test", ".spec", "_test", "_spec", "-test"].contains(where: stem.hasSuffix)
            || (path as NSString).deletingPathExtension.hasSuffix("Tests") || (path as NSString).deletingPathExtension.hasSuffix("Test")
    }

    private static let code: Set<String> = [
        "swift", "m", "mm", "c", "h", "cc", "cpp", "hpp", "rs", "go", "zig", "java", "kt", "kts", "scala", "cs", "fs", "py", "rb", "php",
        "js", "jsx", "ts", "tsx", "mjs", "cjs", "mts", "cts", "vue", "svelte", "astro", "dart", "ex", "exs", "erl", "clj", "hs", "lua",
        "sh", "bash", "zsh", "sql", "sol",
    ]

    static func isCode(_ path: String) -> Bool { code.contains((path as NSString).pathExtension.lowercased()) }

    private static let manifests: Set<String> = [
        "package.json", "package.swift", "cargo.toml", "go.mod", "requirements.txt", "pyproject.toml", "pipfile", "gemfile", "podfile",
        "composer.json", "build.gradle", "build.gradle.kts", "pom.xml", "build.zig.zon", "pubspec.yaml", "mix.exs",
    ]

    static func isSecret(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        if [".env.example", ".env.sample", ".env.template"].contains(name) { return false }
        return name == ".env" || name.hasPrefix(".env.") || ["id_rsa", "id_ed25519", "id_ecdsa", "id_dsa", ".envrc", ".npmrc", ".pypirc", ".netrc", "credentials.json"].contains(name)
            || ["pem", "p8", "p12", "pfx", "key", "jks", "keystore"].contains((name as NSString).pathExtension)
    }

    private static func isMigration(_ path: String) -> Bool {
        path.lowercased().split(separator: "/").dropLast().contains { $0 == "migrations" || $0 == "migrate" }
    }

    private static func isPipeline(_ path: String) -> Bool {
        let path = path.lowercased()
        return path.hasPrefix(".github/workflows/") || path.hasPrefix(".circleci/")
            || [".gitlab-ci.yml", "jenkinsfile", "azure-pipelines.yml"].contains(path)
    }

    static func isSkip(_ line: String) -> Bool { has(line, skip) }
    static func isAssertion(_ line: String) -> Bool { has(line, assertion) }

    private static let skip = try? NSRegularExpression(pattern: #"(?:\b(?:it|test|describe|context)\.(?:skip|only|todo)\b|\bx(?:it|describe)\s*\(|\bXCTSkip|@(?:Ignore|Disabled)\b|\.disabled\(|pytest\.mark\.(?:skip|xfail)|unittest\.skip|#\[ignore|\bt\.Skip)"#)
    private static let assertion = try? NSRegularExpression(pattern: #"(?:\bassert\w*!?\s*[\(\.\s]|\bexpect\w*\s*\(|#(?:expect|require)\b|\bXCTAssert|\bXCTFail|\.should\b|\bt\.(?:Error|Fatal))"#)

    private static func has(_ line: String, _ pattern: NSRegularExpression?) -> Bool {
        // A minified line is nobody's test.
        line.utf8.count < 2000 && pattern?.firstMatch(in: line, range: NSRange(location: 0, length: line.utf16.count)) != nil
    }
}
#endif
