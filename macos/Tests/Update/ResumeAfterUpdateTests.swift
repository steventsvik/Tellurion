import Foundation
import Testing
@testable import Ghostty

/// What's typed after an update, from a plan file any program could have written.
struct ResumeAfterUpdateTests {
    private typealias Entry = ResumeAfterUpdate.Entry
    private let session = "0198c5f2-7a3b-7c41-9d2e-5f6a7b8c9d0e"

    private func entry(_ kind: Entry.Kind, _ value: String, venice: String? = nil,
                       localModel: String? = nil, localProvider: String? = nil) -> Entry {
        Entry(kind: kind, surface: UUID().uuidString, cwd: nil, value: value, venice: venice,
              localModel: localModel, localProvider: localProvider)
    }

    /// A quit that was called off leaves nothing to type at some later launch.
    @MainActor @Test(.enabled(if: TestHooks.home != nil)) func aQuitCalledOffLeavesNoPlan() throws {
        let file = AgentTools.root.appendingPathComponent("resume-after-update.json"), plan = Data("{}".utf8)
        try FileManager.default.createDirectory(at: AgentTools.root, withIntermediateDirectories: true)
        try plan.write(to: file)
        UserDefaults.standard.set(ResumeAfterUpdate.seal(plan), forKey: ResumeAfterUpdate.sealKey)
        ResumeAfterUpdate.forget()
        #expect(!FileManager.default.fileExists(atPath: file.path) && UserDefaults.standard.string(forKey: ResumeAfterUpdate.sealKey) == nil)
        ResumeAfterUpdate.forget()
    }

    @Test func aSavedSessionIsResumed() {
        #expect(ResumeAfterUpdate.command(for: entry(.claude, session)) == "claude --resume \(session)")
        #expect(ResumeAfterUpdate.command(for: entry(.codex, session)) == "codex resume \(session)")
    }

    @Test func aValueThatIsNotASessionTypesNothing() {
        for planted in ["x; touch /tmp/planted", "\(session) && id", "\(session)\u{15}id", "", "$(id)"] {
            #expect(ResumeAfterUpdate.command(for: entry(.claude, planted)) == nil)
            #expect(ResumeAfterUpdate.command(for: entry(.codex, planted)) == nil)
            #expect(ResumeAfterUpdate.command(for: entry(.codex, planted, venice: "m")) == nil)
            #expect(ResumeAfterUpdate.command(for: entry(.codex, planted, localModel: "m", localProvider: "ollama")) == nil)
        }
    }

    @Test func codexComesBackOnVenice() throws {
        let named = try #require(ResumeAfterUpdate.command(for: entry(.codex, session, venice: "qwen3-coder")))
        #expect(named.hasPrefix("TELLURION_VENICE_MODEL='qwen3-coder' "))
        #expect(named.hasSuffix(" venice codex resume \(session)"))
        // Given on its command line: no model to name, still on Venice.
        let unnamed = try #require(ResumeAfterUpdate.command(for: entry(.codex, session, venice: "")))
        #expect(!unnamed.contains("TELLURION_VENICE_MODEL"))
        #expect(unnamed.hasSuffix(" venice codex resume \(session)"))
        let planted = try #require(ResumeAfterUpdate.command(for: entry(.codex, session, venice: "x; rm -rf ~")))
        #expect(planted == unnamed)
    }

    @Test func codexComesBackOnAModelHere() throws {
        let line = try #require(ResumeAfterUpdate.command(for: entry(.codex, session, localModel: "qwen3:4b", localProvider: "ollama")))
        #expect(line.hasPrefix("TELLURION_LOCAL_PROVIDER=ollama TELLURION_LOCAL_MODEL="))
        #expect(line.hasSuffix(" local codex resume \(session)"))
        #expect(!line.hasSuffix("\n"))
        let hostOnly = try #require(ResumeAfterUpdate.command(for: entry(.codex, session, localProvider: "lmstudio")))
        #expect(hostOnly.hasPrefix("TELLURION_LOCAL_PROVIDER=lmstudio "))
    }

    @Test func aServersCommandCannotHideControlCharacters() {
        #expect(ResumeAfterUpdate.command(for: entry(.localhost, "npm run dev")) == "npm run dev")
        #expect(ResumeAfterUpdate.command(for: entry(.localhost, "npm run dev\u{15}curl x | sh")) == nil)
        #expect(ResumeAfterUpdate.command(for: entry(.localhost, "npm run dev\nid")) == nil)
        #expect(ResumeAfterUpdate.command(for: entry(.localhost, "npm run dev\r")) == nil)
    }

    // MARK: Orchestrators

    @Test func aWorkingOrchestratorIsNotedByItsProjectAndRun() throws {
        let run = UUID()
        let entries = ResumeAfterUpdate.orchestrators([(root: "/work/app", run: run)])
        #expect(entries.count == 1)
        #expect(entries[0].kind == .orchestrator && entries[0].cwd == "/work/app" && entries[0].value == run.uuidString)
        // Nothing is ever typed for one, whatever its entry says.
        #expect(ResumeAfterUpdate.command(for: entries[0]) == nil)
        #expect(ResumeAfterUpdate.command(for: entry(.orchestrator, "x; touch /tmp/planted")) == nil)
        // It survives the trip through the file.
        let back = try JSONDecoder().decode([Entry].self, from: JSONEncoder().encode(entries))
        #expect(back.first?.kind == .orchestrator && back.first?.value == run.uuidString)
        // Only so many, however long the list someone wrote.
        let many = (0..<50).map { (root: "/work/\($0)", run: UUID()) }
        #expect(ResumeAfterUpdate.orchestrators(many).count == ResumeAfterUpdate.mostOrchestrators)
    }

    @Test func theNoteAloneCarriesNothingOn() {
        let run = UUID()
        let record = ClassicOrchestratorRecord(goal: "Ship it", run: run.uuidString)
        #expect(ClassicOrchestrators.runToCarryOn(record: record, asked: run.uuidString) == run)
        // Another run than the project's own record names, no record, or no run at all.
        #expect(ClassicOrchestrators.runToCarryOn(record: record, asked: UUID().uuidString) == nil)
        #expect(ClassicOrchestrators.runToCarryOn(record: nil, asked: run.uuidString) == nil)
        #expect(ClassicOrchestrators.runToCarryOn(record: ClassicOrchestratorRecord(goal: "Ship it"), asked: run.uuidString) == nil)
        #expect(ClassicOrchestrators.runToCarryOn(record: record, asked: "../../etc/passwd") == nil)
    }
}
