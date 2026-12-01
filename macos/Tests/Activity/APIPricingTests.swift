import Foundation
import Testing
@testable import Ghostty

/// What a Claude response costs at API prices, for the models people are on now.
struct APIPricingTests {
    @Test func theNewestModelsHaveAPrice() {
        for model in ["claude-fable-5-2", "claude-mythos-5-2", "claude-fable-5-2[1m]", "claude-opus-5-5", "claude-sonnet-5-5"] {
            #expect(APIPricing.claude(model: model, fast: false) != nil, "\(model)")
        }
    }

    @Test func aFableResponseIsCosted() throws {
        let usage: [String: Any] = ["input_tokens": 1_000_000, "output_tokens": 1_000_000, "cache_read_input_tokens": 1_000_000]
        let cost = try #require(APIPricing.claudeCost(model: "claude-fable-5-2", usage: usage))
        #expect(abs(cost.input - 8.2) < 0.0001)
        #expect(abs(cost.output - 40) < 0.0001)
    }

    @Test func fastModeCostsMore() throws {
        let usage: [String: Any] = ["input_tokens": 1_000_000, "output_tokens": 1_000_000, "speed": "fast"]
        let cost = try #require(APIPricing.claudeCost(model: "claude-fable-5-2", usage: usage))
        #expect(abs(cost.input - 16) < 0.0001)
        #expect(abs(cost.output - 80) < 0.0001)
    }

    @Test func aModelNobodyHasPricedHasNoCost() {
        #expect(APIPricing.claude(model: "claude-some-future-model", fast: false) == nil)
    }

    // MARK: Per model

    @Test func mythosIsPricedAtItsListPrice() throws {
        let rates = try #require(APIPricing.claude(model: "claude-mythos-5-2", fast: false))
        #expect(rates.input == 8 && rates.output == 40 && rates.cacheRead == 0.2)
        let usage: [String: Any] = ["input_tokens": 1_000_000, "output_tokens": 1_000_000]
        let cost = try #require(APIPricing.claudeCost(model: "claude-mythos-5-2[1m]", usage: usage))
        #expect(cost.input == 8 && cost.output == 40)
    }

    @Test func aModelsUseIsKeptByItsShortName() {
        #expect(ClaudeUse.name(model: "claude-mythos-5-2", usage: [:]) == "mythos-5-2")
        #expect(ClaudeUse.name(model: "claude-opus-5-5[1m]", usage: ["speed": "fast"]) == "opus-5-5 fast")
        #expect(ClaudeUse.name(model: "claude-haiku-4-5-20251001", usage: [:]) == "haiku-4-5")
        #expect(ClaudeUse.name(model: "<synthetic>", usage: [:]) == nil)
        #expect(ClaudeUse.title("mythos-5-2") == "Mythos 5.2")
        #expect(ClaudeUse.title("opus-5-5 fast") == "Opus 5.5 · fast")
        #expect(ClaudeUse.title("3-5-sonnet") == "Sonnet 3.5")
        #expect(ClaudeUse.title("some-new-thing") == "some-new-thing")
    }

    @Test func useAddsUpAndAnUnpricedPartSaysSo() {
        let usage: [String: Any] = ["input_tokens": 10, "cache_read_input_tokens": 200, "cache_creation_input_tokens": 30, "output_tokens": 4]
        let one = ClaudeUse.of(usage, dollars: 0.5)
        #expect(one == [10, 200, 30, 4, 0.5])
        #expect(ClaudeUse.sum(nil, one) == one)
        #expect(ClaudeUse.sum(one, one) == [20, 400, 60, 8, 1])
        // Some of it had no price: the total isn't shown as less than it was.
        let unknown = ClaudeUse.of(usage, dollars: nil)
        #expect(ClaudeUse.sum(one, unknown)[4] == ClaudeUse.unpriced)
        #expect(ClaudeUse.sum(ClaudeUse.sum(one, unknown), one)[4] == ClaudeUse.unpriced)
    }
}
