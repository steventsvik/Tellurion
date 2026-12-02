import Foundation
import Testing
@testable import Ghostty

struct FlightRuleTextTests {
    private func rule(_ text: String) throws -> FlightRule {
        try #require(FlightRuleText.rule(from: text))
    }

    @Test func theOpeningWordsGiveTheVerdict() throws {
        #expect(try rule("Never push").verdict == .deny)
        #expect(try rule("don't push").verdict == .deny)
        #expect(try rule("Do not ever push").verdict == .deny)
        #expect(try rule("no sudo").verdict == .deny)
        #expect(try rule("Ask before publishing").verdict == .ask)
        #expect(try rule("always ask before deploying").verdict == .ask)
        #expect(try rule("Allow npm test").verdict == .allow)
        #expect(try rule("always allow lint").verdict == .allow)
        // No opening it knows: the careful reading.
        #expect(try rule("git push").verdict == .deny)
        #expect(try rule("git push").commands == ["git push"])
    }

    @Test func everydayWordsBecomeCommands() throws {
        #expect(try rule("Never push").commands == ["git push"])
        #expect(try rule("never push to main").commands == ["git push"])
        #expect(try rule("Never force push").commands == ["git push --force*", "git push -f", "git push * +*"])
        #expect(try rule("never commit").commands == ["git commit"])
        #expect(try rule("no sudo").commands == ["sudo"])
        #expect(try rule("Ask before publishing").commands.contains("npm publish"))
        #expect(try rule("ask before deploying").commands.contains("terraform apply"))
        #expect(try rule("Ask before rm -rf").commands == ["rm -rf", "rm -r"])
        #expect(try rule("never delete files").commands == ["rm", "git clean", "git rm"])
        #expect(try rule("never delete branches").commands.contains("git branch -D"))
        #expect(try rule("Allow running the tests").commands.contains("pytest"))
        #expect(try rule("allow tests").commands.contains("npm test"))
        #expect(try rule("Never push").paths.isEmpty)
    }

    @Test func aCommandIsKeptAsWritten() throws {
        #expect(try rule("Allow npm test").commands == ["npm test"])
        #expect(try rule("never run terraform destroy").commands == ["terraform destroy"])
        #expect(try rule("Never use kubectl delete").commands == ["kubectl delete"])
        #expect(try rule("never `docker system prune -a`").commands == ["docker system prune -a"])
        #expect(try rule("allow \"make check\"").commands == ["make check"])
    }

    @Test func wordsAboutFilesBecomePaths() throws {
        let migrations = try rule("Never touch migrations")
        #expect(migrations.paths == ["migrations"])
        #expect(migrations.commands.isEmpty)
        #expect(!migrations.reads)
        #expect(try rule("never edit the migrations folder").paths == ["migrations"])
        #expect(try rule("Never change package.json or the lockfile").paths == ["package.json", "lockfile"])
        #expect(try rule("never write to /etc").paths == ["/etc"])
        #expect(try rule("Allow edits in docs").paths == ["docs"])
        #expect(try rule("Allow edits in docs").verdict == .allow)
        #expect(try rule("never db/schema.sql").paths == ["db/schema.sql"])

        let secrets = try rule("Never read .env files")
        #expect(secrets.paths == [".env*"])
        #expect(secrets.reads)
        #expect(try rule("never open ~/.ssh").reads)
    }

    @Test func aProhibitionIsNeverReadAsAnAllow() throws {
        for text in ["You may not `git push`", "you can't push", "You cannot push", "You must not push",
                     "Never allow `git push`", "Don't allow rm", "Do not allow pushing", "Not allowed to push",
                     "Allow no pushes", "It's not ok to push", "Don\u{2019}t push", "You may never push"] {
            #expect(try rule(text).verdict == .deny, "\(text)")
        }
        #expect(try rule("You may not `git push`").commands == ["git push"])
        #expect(try rule("Don\u{2019}t push").commands == ["git push"])
        #expect(try rule("Don't allow rm").commands == ["rm"])
        // An Allow with an exception in it can't be made of what follows the exception.
        for text in ["Always allow except `git push`", "Allow everything except push", "Allow everything but rm",
                     "Allow anything unless it deletes", "Allow all git commands without push", "Allow npm test only",
                     "You can do anything but not push"] {
            let made = try rule(text)
            #expect(made.verdict == .allow, "\(text)")
            #expect(!made.covers, "\(text)")
        }
        // More words than the everyday phrase: not every push, so nothing until it is written out.
        #expect(try !rule("Allow push to staging").covers)
        #expect(try rule("Allow push").commands == ["git push"])
        // A quoted command is exact, whatever is inside it.
        #expect(try rule("Allow `npm test -- --no-color`").commands == ["npm test -- --no-color"])
        // Broad programs aren't allowed by a narrow word.
        #expect(try !rule("Allow build").commands.contains("make"))
        #expect(try rule("Allow curl").commands == ["curl"])
    }

    @Test func everydaySentencesAreUnderstoodOrAdmittedNot() throws {
        #expect(try rule("Never push or commit").commands == ["git push", "git commit"])
        #expect(try rule("Never force push to main").commands.contains("git push --force*"))
        #expect(try !rule("Never force push to main").commands.contains("git push"))
        #expect(try rule("No force pushes").commands.contains("git push -f"))
        #expect(try rule("Never commit to main").commands == ["git commit"])
        #expect(try rule("Don't let agents push").commands == ["git push"])
        #expect(try rule("Never let it push").commands == ["git push"])
        #expect(try rule("never push, rebase or merge").commands == ["git push", "git rebase", "git merge"])
        #expect(FlightRuleText.severalPhrases(in: "delete old log output") == nil)
        #expect(FlightRuleText.severalPhrases(in: "nothing known here") == nil)
    }

    @Test func wordsItCannotPlaceCoverNothingYet() throws {
        #expect(FlightRuleText.rule(from: "   ") == nil)
        let bare = try rule("Never")
        #expect(!bare.covers)
        #expect(bare.verdict == .deny)
        #expect(try rule("never delete old log output").paths.isEmpty)
    }
}

struct FlightRuleStoreTests {
    private func scratch() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("flight-rules-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func hooksRules(_ url: URL) throws -> [[String: Any]] {
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        return try #require(object?["rules"] as? [[String: Any]])
    }

    @Test func theHooksOnlyGetWhatIsInForce() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let saved = folder.appendingPathComponent("saved.json"), hooks = folder.appendingPathComponent("rules.json")
        var store = FlightRuleStore(url: saved, hooks: hooks)
        #expect(store.rules.isEmpty)

        var off = FlightRule(text: "Never commit", verdict: .deny, commands: ["git commit"])
        off.on = false
        let push = FlightRule(text: "  Never push ", verdict: .deny, commands: [" git push ", "git push", ""])
        let empty = FlightRule(text: "Never", verdict: .deny)
        let wasSaved = store.save([push, off, empty], inForce: true)
        #expect(wasSaved)
        #expect(store.rules.map(\.text) == ["Never push", "Never commit", "Never"])
        #expect(store.rules.first?.commands == ["git push"])

        // What the hook reads: the keys flight_rules.py looks for.
        let written = try hooksRules(hooks)
        #expect(written.count == 1)
        let first = try #require(written.first)
        #expect(first["verdict"] as? String == "deny")
        #expect(first["commands"] as? [String] == ["git push"])
        #expect(first["text"] as? String == "Never push")
        #expect(first["paths"] as? [String] == [])

        // Everything is still there for the window.
        #expect(FlightRuleStore(url: saved, hooks: hooks).rules == store.rules)

        // The feature turned off, or nothing in force: no file, so the hooks do nothing more.
        store.publish(inForce: false)
        #expect(!FileManager.default.fileExists(atPath: hooks.path))
        store.publish(inForce: true)
        #expect(FileManager.default.fileExists(atPath: hooks.path))
        store.save([off, empty], inForce: true)
        #expect(!FileManager.default.fileExists(atPath: hooks.path))
        #expect(FileManager.default.fileExists(atPath: saved.path))
    }

    @Test func aFileFromAnotherVersionStillLoads() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let saved = folder.appendingPathComponent("saved.json")
        try Data(#"{"rules":[{"verdict":"ask","commands":["npm publish"],"later":true}]}"#.utf8).write(to: saved)
        let store = FlightRuleStore(url: saved, hooks: folder.appendingPathComponent("rules.json"))
        #expect(store.rules.count == 1)
        let loaded = try #require(store.rules.first)
        #expect(loaded.on)
        #expect(loaded.verdict == .ask)
        #expect(!loaded.id.isEmpty)

        try Data("{not json".utf8).write(to: saved)
        let broken = FlightRuleStore(url: saved, hooks: folder.appendingPathComponent("rules.json"))
        #expect(broken.rules.isEmpty)
        #expect(broken.wasUnreadable)
    }

    @Test func rulesThatCouldNotBeReadAreSaidToBe() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let saved = folder.appendingPathComponent("saved.json")
        try Data("{not json".utf8).write(to: saved)
        let rules = FlightRules(store: FlightRuleStore(url: saved, hooks: folder.appendingPathComponent("rules.json")))
        #expect(rules.wasUnreadable)
        #expect(rules.add("Never push") != nil)
        #expect(!rules.wasUnreadable)
    }

    @Test func aMacWithoutTheHooksToolsIsTold() {
        #expect(FlightRuleCoverage.notice(missing: []) == nil)
        #expect(FlightRuleCoverage.notice(missing: ["jq"])?.contains("brew install jq") == true)
        #expect(FlightRuleCoverage.notice(missing: ["jq", "python3"])?.contains("python3") == true)
    }

    @Test func theListKeepsItsOrderThroughEdits() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let rules = FlightRules(store: FlightRuleStore(url: folder.appendingPathComponent("saved.json"),
                                                       hooks: folder.appendingPathComponent("rules.json")))
        #expect(rules.add("  ") == nil)
        let push = try #require(rules.add("Never push"))
        let tests = try #require(rules.add("Allow npm test"))
        #expect(rules.rules.map(\.id) == [tests.id, push.id])

        var changed = push
        changed.paths = ["migrations", "migrations"]
        changed.projects = ["/work/app/"]
        rules.update(changed)
        #expect(rules.rules.last?.paths == ["migrations"])
        #expect(rules.rules.last?.projects == ["/work/app"])
        rules.remove(tests)
        #expect(rules.rules.map(\.id) == [push.id])
    }

    @Test func whatTheHooksDidIsReadNewestFirst() async throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = folder.appendingPathComponent("log.jsonl")
        let lines = (1...60).map {
            #"{"time":\#($0),"agent":"codex","verdict":"deny","id":"r","rule":"Never push","what":"git push \#($0)","cwd":"/work/app"}"#
        }
        try Data((lines + ["{broken", #"{"time":61,"agent":"claude","verdict":"allow","rule":"Allow tests","what":"npm test"}"#])
            .joined(separator: "\n").appending("\n").utf8).write(to: log)
        let events = await Task.detached { FlightRuleEvent.recent(limit: 5, log: log) }.value
        #expect(events.map(\.what) == ["npm test", "git push 60", "git push 59", "git push 58"])
        #expect(events.first?.verdict == .allow)
        #expect(events.first?.cwd == nil)
        let none = await Task.detached { FlightRuleEvent.recent(log: folder.appendingPathComponent("missing")) }.value
        #expect(none.isEmpty)
    }
}
