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
        let (verdict, rest) = verdict(in: text)
        var rule = FlightRule(text: text, verdict: verdict)
        let subject = rest.trimmingCharacters(in: CharacterSet(charactersIn: " .!"))
        guard !subject.isEmpty else { return rule }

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
        if let known = phrases.first(where: { phrase in phrase.words.contains { matches($0, lowered) } }) {
            rule.commands = known.commands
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
                 "no", "block", "deny", "stop", "forbid", "prevent", "disallow", "refuse"]),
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

    // MARK: Commands

    private struct Phrase {
        let words: [String]
        let commands: [String]
    }

    /// Everyday words for things agents do, most specific first.
    private static let phrases: [Phrase] = [
        Phrase(words: ["force push", "force-push", "force pushing", "push --force", "push -f"],
               commands: ["git push --force*", "git push -f"]),
        Phrase(words: ["push", "pushing", "git push", "push to *", "push anything", "push code", "push to the remote"],
               commands: ["git push"]),
        Phrase(words: ["hard reset", "reset --hard", "reset hard", "git reset --hard"], commands: ["git reset --hard"]),
        Phrase(words: ["commit", "committing", "git commit", "make commits", "commit anything", "commit code"],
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
        Phrase(words: ["curl", "download scripts", "pipe curl", "curl to shell"], commands: ["curl", "wget"]),
        Phrase(words: ["tests", "the tests", "test", "run tests", "run the tests", "running tests", "running the tests", "testing"],
               commands: ["npm test", "npm run test*", "pnpm test", "pnpm run test*", "yarn test", "bun test", "pytest",
                          "python -m pytest", "cargo test", "go test", "swift test", "make test", "zig build test"]),
        Phrase(words: ["lint", "linting", "run lint", "run the linter", "the linter", "formatting", "format", "run the formatter"],
               commands: ["npm run lint*", "pnpm lint", "pnpm run lint*", "yarn lint", "eslint", "prettier", "ruff",
                          "swiftlint", "cargo fmt", "cargo clippy", "gofmt", "make lint"]),
        Phrase(words: ["build", "builds", "building", "run the build", "run builds"],
               commands: ["npm run build*", "pnpm build", "pnpm run build*", "yarn build", "cargo build", "go build",
                          "swift build", "make", "make build", "zig build", "tsc"]),
        Phrase(words: ["type check", "typecheck", "type checking", "run the type checker"],
               commands: ["tsc --noEmit", "npm run typecheck", "pnpm typecheck", "mypy", "pyright"]),
    ]

    /// Whether what was written is this phrase: the same words, with `*` in the phrase for
    /// whatever follows ("push to *").
    private static func matches(_ phrase: String, _ lowered: String) -> Bool {
        var subject = lowered
        for lead in ["running ", "run ", "using ", "use ", "to ", "doing a ", "doing ", "a ", "any "] where subject.hasPrefix(lead) {
            subject = String(subject.dropFirst(lead.count))
        }
        if phrase.hasSuffix(" *") { return subject.hasPrefix(String(phrase.dropLast(1))) }
        return subject == phrase || lowered == phrase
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
