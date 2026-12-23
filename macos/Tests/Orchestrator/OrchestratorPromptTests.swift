import Foundation
import Testing
@testable import Ghostty

/// What the brain is told about its job.
struct OrchestratorPromptTests {
    private let tabs = OrchestratorPrompt.instructions

    @Test func aClassicWindowsBrainIsAmongTabs() {
        #expect(tabs.hasPrefix("You are an orchestrator in the user's Tellurion terminal: several tabs, each with a coding agent, in a macOS app. "
                               + "Several coding agents (Claude Code, Codex and others, each in its own terminal) are wired to you."))
        #expect(tabs.contains("you act only through the actions below, and Tellurion carries them out."))
        #expect(!tabs.contains("board"))
        #expect(!tabs.contains("canvas"))
    }

    @Test func itKnowsItsRules() {
        #expect(tabs.contains("Reply with JSON only"))
        #expect(tabs.contains("at most 24 in all"))
        #expect(tabs.contains("you can't approve it"))
    }

    @Test func anAgentItStartsIsToldWhereItWorks() {
        #expect(OrchestratorPrompt.memberIntro(role: nil, orchestrator: "Orchestrator")
                == "You're an agent working for Orchestrator, which coordinates several coding agents in the user's Tellurion terminal. "
                + "It sees your final answer each turn, so end each turn with a short summary of what you did and anything you need.")
    }
}
