import Foundation
import Testing
@testable import Ghostty

/// The Skills window suggests installed skills for a described piece of work.
struct SkillAdvisorTests {
    private func skill(_ name: String, _ summary: String, id: String? = nil) -> InstalledSkill {
        InstalledSkill(id: id ?? "/tmp/skills/" + name, name: name, summary: summary, folder: "/tmp/skills/" + name,
                       group: .shared, project: false, root: nil, origin: .local, modified: nil)
    }

    private var shelf: [InstalledSkill] {
        [skill("nextjs-on-cloudflare", "Build, migrate, and deploy Next.js apps on Cloudflare Workers."),
         skill("turnstile-spin", "Set up Cloudflare Turnstile bot verification in a frontend and backend."),
         skill("pdf", "Read or extract text and tables from PDF files."),
         skill("xlsx", "Open, read, edit or create spreadsheet files."),
         skill("tdd", "Test-driven development: build features or fix bugs test-first."),
         skill("web-perf", "Audit website loading performance and Core Web Vitals.")]
    }

    @Test func theWorkPicksTheSkillsThatMentionIt() {
        let found = SkillAdvisor.suggest(for: "A storefront in Next.js, deployed on Cloudflare", from: shelf)
        #expect(found.first?.skill.name == "nextjs-on-cloudflare")
        #expect(found.first?.matched.contains("cloudflare") == true)
        #expect(!found.contains { $0.skill.name == "pdf" || $0.skill.name == "xlsx" })
    }

    @Test func aNameCountsForMoreThanADescription() {
        let found = SkillAdvisor.suggest(for: "tables from a pdf into a spreadsheet", from: shelf)
        #expect(found.map(\.skill.name) == ["pdf", "xlsx"])
    }

    @Test func aCommonWordAloneIsNotEnough() {
        // "website" is all this shares with web-perf, out of everything described.
        let found = SkillAdvisor.suggest(for: "a kernel driver in Zig with a small website for its manual", from: shelf)
        #expect(found.isEmpty)
        #expect(SkillAdvisor.suggest(for: "my website loads slowly", from: shelf).map(\.skill.name) == ["web-perf"])
    }

    @Test func wordFormsMeet() {
        #expect(SkillAdvisor.suggest(for: "writing tests before each feature", from: shelf).first?.skill.name == "tdd")
        #expect(SkillAdvisor.stem("testing") == "test")
        #expect(SkillAdvisor.stem("tested") == "test")
        #expect(SkillAdvisor.stem("libraries") == "library")
        #expect(SkillAdvisor.stem("class") == "class")
    }

    @Test func fillerWordsSuggestNothing() {
        #expect(SkillAdvisor.suggest(for: "", from: shelf).isEmpty)
        #expect(SkillAdvisor.suggest(for: "I want to make a new project with you", from: shelf).isEmpty)
        #expect(SkillAdvisor.suggest(for: "a kernel driver in Zig", from: shelf).isEmpty)
    }

    @Test func aSkillInSeveralPlacesIsSuggestedOnce() {
        let twice = shelf + [skill("pdf", "Read or extract text and tables from PDF files.", id: "/tmp/other/pdf")]
        #expect(SkillAdvisor.suggest(for: "a pdf report", from: twice).filter { $0.skill.name == "pdf" }.count == 1)
    }

    @Test func theSearchWordsAreTheRareOnes() {
        let words = SkillAdvisor.keywords(for: "A storefront on Cloudflare with a checkout", from: shelf)
        #expect(words == ["storefront", "checkout"])
        #expect(SkillAdvisor.keywords(for: "fixing a slow sidebar in my editor", from: shelf) == ["sidebar", "editor"])
    }

    @Test func thePromptNamesTheSkills() {
        let found = SkillAdvisor.suggest(for: "a pdf report", from: shelf)
        #expect(SkillAdvisor.prompt(for: " a pdf report\n", using: found) == "a pdf report\n\nUse these skills where they fit: pdf.")
        #expect(SkillAdvisor.prompt(for: "a pdf report", using: []) == "a pdf report")
    }
}
