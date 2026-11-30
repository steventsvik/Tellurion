#if os(macOS)
import Foundation

/// Turns a rule written in plain words into what the hooks can match.
///
/// "Never push" becomes Stop + `git push`; "never touch migrations" becomes Stop + the path
/// `migrations`; "allow npm test" becomes Allow + `npm test`. It's a reading of common
/// phrasings, not understanding: the window shows what it made of a rule, and the user can
/// correct it there. Words it can't place give a rule that covers nothing yet.
enum FlightRuleText {
    /// The rule for what was typed. Nil when it's only spaces.
    static func rule(from typed: String) -> FlightRule? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        // Quotes as a phone or a word processor types them.
        let plain = text.replacingOccurrences(of: "\u{2019}", with: "'").replacingOccurrences(of: "\u{2018}", with: "'")
            .replacingOccurrences(of: "\u{201C}", with: "\"").replacingOccurrences(of: "\u{201D}", with: "\"")
        let (verdict, rest) = verdict(in: plain)
        var rule = FlightRule(text: text, verdict: verdict)
        var subject = rest.trimmingCharacters(in: CharacterSet(charactersIn: " .!"))
        if verdict != .allow {
            // "Never let agents push", "don't allow rm": who and "allow" aren't the thing.
            for lead in ["let agents ", "let the agents ", "let the agent ", "let it ", "let them ", "let claude ",
                         "let codex ", "allow ", "agents ", "it "] where subject.lowercased().hasPrefix(lead) {
                subject = String(subject.dropFirst(lead.count)).trimmingCharacters(in: .whitespaces)
                break
            }
        }
        guard !subject.isEmpty else { return rule }
        // An Allow that says what it doesn't allow ("allow everything except push", "you may
        // not push") can't be turned into patterns safely: an Allow made of the words after
        // "except" would allow exactly what was excepted. It covers nothing until it is
        // written out by hand.
        if verdict == .allow, hasException(subject) { return rule }

        // Something in backticks or quotes is a command, exactly as written.
        if let quoted = quoted(in: subject) {
            rule.commands = [quoted]
            return rule
        }
        let lowered = subject.lowercased()
        if let (verb, object) = fileVerb(in: lowered, original: subject) {
            let places = self.paths(in: object)
            if !places.isEmpty {
                rule.paths = places
                rule.reads = verb.reads
                return rule
            }
        }
        if let known = phrases.first(where: { phrase in phrase.words.contains { matches($0, lowered) != nil } }) {
            let loosely = known.words.contains { matches($0, lowered) == .withMore }
            // "Allow push to staging" isn't "allow every push": an Allow with more words than
            // the phrase covers nothing until it is written out.
            if verdict == .allow, loosely { return rule }
            rule.commands = known.commands
            return rule
        }
        // "Never push or commit", "no force pushes to main": everyday words inside a longer
        // sentence, when nothing else is left in it. Not for an Allow, which must be exact.
        if verdict != .allow, let several = severalPhrases(in: lowered) {
            rule.commands = several
            return rule
        }
        var command = subject
        for lead in ["running ", "run ", "using ", "use ", "to run ", "to use ", "calling ", "call "]
        where command.lowercased().hasPrefix(lead) {
            command = String(command.dropFirst(lead.count))
            break
        }
        command = command.trimmingCharacters(in: .whitespaces)
        if looksLikePath(command) {
            rule.paths = [command]
        } else if !command.isEmpty {
            rule.commands = [command]
        }
        return rule
    }

    // MARK: The verdict

    private static let openings: [(FlightRule.Verdict, [String])] = [
        (.ask, ["always ask before", "ask me before", "ask before", "ask me first before", "ask first before",
                "ask when", "ask me when", "confirm before", "check with me before", "ask about", "ask for", "ask"]),
        (.allow, ["always allow", "allow", "auto-approve", "auto approve", "approve", "let it", "let agents",
                  "it's fine to", "its fine to", "ok to", "okay to", "you can", "you may", "permit"]),
        (.deny, ["never ever", "never", "don't ever", "dont ever", "do not ever", "don't", "dont", "do not",
                 "no", "block", "deny", "stop", "forbid", "prevent", "disallow", "refuse",
                 // Longer than the Allow openings they start like, so these win.
                 "you may not", "you may never", "you can not", "you cannot", "you can't", "you cant", "you can never",
                 "you must not", "you must never", "you shouldn't", "you should not", "you should never",
                 "must not", "may not", "never allow", "don't allow", "dont allow", "do not allow", "not allowed to",
                 "let it never", "let agents never", "it's not ok to", "its not ok to", "not ok to", "not okay to",
                 "allow no", "approve no", "no more"]),
    ]

    /// The verdict a rule opens with, and the rest of it. A rule that opens with none of the
    /// known words is a Stop about all of it: the careful reading.
    static func verdict(in text: String) -> (FlightRule.Verdict, String) {
        let lowered = text.lowercased()
        var best: (FlightRule.Verdict, Int)?
        for (verdict, words) in openings {
            for word in words where lowered == word || lowered.hasPrefix(word + " ") {
                if word.count > (best?.1 ?? 0) { best = (verdict, word.count) }
            }
        }
        guard let (verdict, length) = best else { return (.deny, text) }
        return (verdict, String(text.dropFirst(length)).trimmingCharacters(in: .whitespaces))
    }

    /// Words that turn an Allow into something narrower than what follows them.
    private static let exceptions: Set<String> = [
        "except", "excepting", "but", "unless", "without", "not", "never", "no", "don't", "dont", "nothing",
        "none", "other", "besides", "only", "excluding", "apart",
    ]

    static func hasException(_ subject: String) -> Bool {
        // Not inside a quoted command: `npm test -- --no-color` is exact as it stands.
        var outside = subject
        for mark in ["`", "\""] {
            let parts = outside.components(separatedBy: mark)
            outside = parts.enumerated().filter { $0.offset % 2 == 0 }.map(\.element).joined(separator: " ")
        }
        let words = outside.lowercased().split { !($0.isLetter || $0 == "'") }.map(String.init)
        return words.contains { exceptions.contains($0) }
    }

    // MARK: Commands

    private struct Phrase {
        let words: [String]
        let commands: [String]
    }

    /// Everyday words for things agents do, most specific first.
    private static let phrases: [Phrase] = [
        Phrase(words: ["force push", "force-push", "force pushing", "force pushes", "force-pushing", "push --force", "push -f",
                       "force push to *"],
               commands: ["git push --force*", "git push -f", "git push * +*"]),
        Phrase(words: ["push", "pushes", "pushing", "git push", "push to *", "push anything", "push code", "push to the remote"],
               commands: ["git push"]),
        Phrase(words: ["hard reset", "reset --hard", "reset hard", "git reset --hard"], commands: ["git reset --hard"]),
        Phrase(words: ["commit", "commits", "committing", "git commit", "make commits", "commit anything", "commit code", "commit to *"],
               commands: ["git commit"]),
        Phrase(words: ["amend", "amend commits", "amending"], commands: ["git commit --amend"]),
        Phrase(words: ["rebase", "rebasing", "git rebase"], commands: ["git rebase"]),
        Phrase(words: ["merge", "merging", "git merge"], commands: ["git merge"]),
        Phrase(words: ["stash", "stashing", "git stash"], commands: ["git stash"]),
        Phrase(words: ["delete branches", "delete a branch", "deleting branches"], commands: ["git branch -D", "git branch -d", "git push * --delete"]),
        Phrase(words: ["git clean", "clean the tree", "clean the working tree"], commands: ["git clean"]),
        Phrase(words: ["publish", "publishing", "publish packages", "publish a package", "release", "releasing"],
               commands: ["npm publish", "pnpm publish", "yarn publish", "yarn npm publish", "cargo publish",
                          "gem push", "twine upload", "gh release create"]),
        Phrase(words: ["deploy", "deploying", "deploy to production", "deploy anything"],
               commands: ["vercel deploy", "vercel --prod", "netlify deploy", "fly deploy", "flyctl deploy",
                          "wrangler deploy", "wrangler publish", "firebase deploy", "terraform apply",
                          "kubectl apply", "railway up", "supabase db push"]),
        Phrase(words: ["install packages", "install dependencies", "installing packages", "add dependencies",
                       "add packages", "install anything", "install new packages"],
               commands: ["npm install", "npm i", "pnpm add", "pnpm install", "yarn add", "bun add", "pip install",
                          "pip3 install", "uv add", "cargo add", "brew install", "gem install", "go get"]),
        Phrase(words: ["sudo", "use sudo", "run sudo", "run as root", "anything as root"], commands: ["sudo"]),
        Phrase(words: ["rm -rf", "rm -fr", "recursive delete", "delete folders", "deleting folders", "remove folders"],
               commands: ["rm -rf", "rm -r"]),
        Phrase(words: ["delete files", "deleting files", "delete anything", "remove files", "delete"],
               commands: ["rm", "git clean", "git rm"]),
        Phrase(words: ["drop tables", "drop the database", "drop databases", "reset the database", "wipe the database"],
               commands: ["dropdb", "prisma migrate reset", "rails db:drop", "rails db:reset", "supabase db reset"]),
        Phrase(words: ["curl"], commands: ["curl"]),
        Phrase(words: ["wget"], commands: ["wget"]),
        Phrase(words: ["download scripts", "pipe curl", "curl to shell", "downloads", "download anything"], commands: ["curl", "wget"]),
        Phrase(words: ["tests", "the tests", "test", "run tests", "run the tests", "running tests", "running the tests", "testing"],
               commands: ["npm test", "npm run test*", "pnpm test", "pnpm run test*", "yarn test", "bun test", "pytest",
                          "python -m pytest", "cargo test", "go test", "swift test", "make test", "zig build test"]),
        Phrase(words: ["lint", "linting", "run lint", "run the linter", "the linter", "formatting", "format", "run the formatter"],
               commands: ["npm run lint*", "pnpm lint", "pnpm run lint*", "yarn lint", "eslint", "prettier", "ruff",
                          "swiftlint", "cargo fmt", "cargo clippy", "gofmt", "make lint"]),
        Phrase(words: ["build", "builds", "building", "run the build", "run builds"],
               commands: ["npm run build*", "pnpm build", "pnpm run build*", "yarn build", "cargo build", "go build",
                          "swift build", "make build", "make all", "zig build", "tsc"]),
        Phrase(words: ["type check", "typecheck", "type checking", "run the type checker"],
               commands: ["tsc --noEmit", "npm run typecheck", "pnpm typecheck", "mypy", "pyright"]),
    ]

    private enum Match { case exactly, withMore }

    /// Whether what was written is this phrase: the same words, with `*` in the phrase for
    /// whatever follows ("push to *"), which is then a match with more said than the phrase.
    private static func matches(_ phrase: String, _ lowered: String) -> Match? {
        var subject = lowered
        for lead in ["running ", "run ", "using ", "use ", "to ", "doing a ", "doing ", "a ", "any "] where subject.hasPrefix(lead) {
            subject = String(subject.dropFirst(lead.count))
        }
        if phrase.hasSuffix(" *") { return subject.hasPrefix(String(phrase.dropLast(1))) ? .withMore : nil }
        return subject == phrase || lowered == phrase ? .exactly : nil
    }

    /// Words that may stand around everyday phrases without changing what they mean.
    private static let around: Set<String> = [
        "or", "and", "to", "the", "a", "an", "any", "anything", "ever", "code", "changes", "main", "master", "trunk",
        "branch", "branches", "remote", "origin", "upstream", "production", "prod", "on", "from", "in", "into", "it",
        "agents", "please", "at", "all", "them", "things", "stuff", "directly", "straight", "run", "running", "use", "using",
    ]

    /// The commands of every everyday phrase in a sentence ("push or commit", "force pushes
    /// to main"), when the sentence is nothing but such phrases and the words around them.
    /// Nil when anything else is left: that sentence isn't understood.
    static func severalPhrases(in lowered: String) -> [String]? {
        var left = " " + lowered.replacingOccurrences(of: ",", with: " ") + " "
        var commands: [String] = []
        // Most specific first, as the list is: "force push" before "push".
        for phrase in phrases {
            for word in phrase.words.filter({ !$0.contains("*") }).sorted(by: { $0.count > $1.count })
            where left.contains(" " + word + " ") {
                left = left.replacingOccurrences(of: " " + word + " ", with: "  ")
                for command in phrase.commands where !commands.contains(command) { commands.append(command) }
            }
        }
        guard !commands.isEmpty else { return nil }
        let rest = left.split(separator: " ").map(String.init).filter { !around.contains($0) }
        return rest.isEmpty ? commands : nil
    }

    private static func quoted(in text: String) -> String? {
        for mark in ["`", "\"", "'"] {
            let parts = text.components(separatedBy: mark)
            if parts.count >= 3, !parts[1].trimmingCharacters(in: .whitespaces).isEmpty,
               parts[0].trimmingCharacters(in: .whitespaces).split(separator: " ").count <= 1 {
                return parts[1].trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    // MARK: Files

    private struct FileVerb {
        let words: [String]
        let reads: Bool
    }

    private static let fileVerbs: [FileVerb] = [
        FileVerb(words: ["read or touch", "read or edit", "read", "reading", "open", "opening", "look at", "looking at",
                         "look in", "access", "accessing", "print", "show", "cat"], reads: true),
        FileVerb(words: ["touch", "touching", "edit", "editing", "edits to", "edits in", "change", "changing", "changes to",
                         "changes in", "modify", "modifying", "write to", "writing to", "write in", "write", "writing",
                         "overwrite", "delete anything in", "delete", "deleting", "remove", "removing", "rename",
                         "move", "create files in", "add files to", "work in", "working in", "go into", "mess with"],
                 reads: false),
    ]

    /// A verb about files at the start, and what it's about.
    private static func fileVerb(in lowered: String, original: String) -> (FileVerb, String)? {
        var best: (FileVerb, Int)?
        for verb in fileVerbs {
            for word in verb.words where lowered.hasPrefix(word + " ") {
                if word.count > (best?.1 ?? 0) { best = (verb, word.count) }
            }
        }
        guard let (verb, length) = best else { return nil }
        return (verb, String(original.dropFirst(length)).trimmingCharacters(in: .whitespaces))
    }

    private static let fillers: Set<String> = [
        "the", "a", "an", "any", "anything", "in", "inside", "under", "of", "my", "our", "your", "this", "that",
        "files", "file", "folder", "folders", "directory", "directories", "dir", "to", "from", "on",
    ]

    /// The names in "the migrations folder, .env files or secrets/": `migrations`, `.env*`, `secrets`.
    /// Empty when the words are about deleting or changing things in general.
    static func paths(in text: String) -> [String] {
        let separators = text.replacingOccurrences(of: " or ", with: ",").replacingOccurrences(of: " and ", with: ",")
        var found: [String] = []
        for piece in separators.split(separator: ",") {
            let words = piece.split(separator: " ").map(String.init)
            let kept = words.filter { !fillers.contains($0.lowercased()) }
            guard kept.count == 1, var name = kept.first else {
                // More than one real word isn't a name ("delete old log output").
                if kept.count > 1 { return [] }
                continue
            }
            let generic: Set<String> = ["files", "file", "folders", "things", "stuff", "code", "branches", "tables"]
            guard !generic.contains(name.lowercased()) else { return [] }
            // ".env files" covers .env.local too.
            let plural = words.contains { ["files"].contains($0.lowercased()) }
            if plural, name.hasPrefix("."), !name.contains("*") { name += "*" }
            name = name.trimmingCharacters(in: CharacterSet(charactersIn: "\"'`"))
            if !name.isEmpty { found.append(name) }
        }
        return found
    }

    /// A lone word that names a place rather than a program: it has a slash, starts with a
    /// dot or a tilde, or is a pattern for file names.
    static func looksLikePath(_ text: String) -> Bool {
        guard !text.contains(" ") else { return false }
        return text.contains("/") || text.hasPrefix(".") || text.hasPrefix("~") || text.hasPrefix("*.")
    }
}
#endif
