import Foundation
import Testing
@testable import Ghostty

/// What a Claude response costs at API prices, for the models people are on now.
struct APIPricingTests {
    @Test func theNewestModelsHaveAPrice() {
        for model in ["claude-fable-5-2", "claude-mythos-5-2", "claude-fable-5-2[1m]", "claude-opus-5-6", "claude-sonnet-5-6", "claude-opus-5-5", "claude-sonnet-5-5"] {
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

    @Test func opus56AndSonnet56ArePricedAtTheirListPrices() throws {
        let opus = try #require(APIPricing.claude(model: "claude-opus-5-6[1m]", fast: false))
        #expect(opus == APIPricing.Rates(input: 4, output: 20, cacheWrite5m: 5, cacheWrite1h: 8, cacheRead: 0.2))
        let fast = try #require(APIPricing.claude(model: "claude-opus-5-6", fast: true))
        #expect(fast == APIPricing.Rates(input: 8, output: 40, cacheWrite5m: 10, cacheWrite1h: 16, cacheRead: 0.4))
        let sonnet = try #require(APIPricing.claude(model: "claude-sonnet-5-6", fast: false))
        #expect(sonnet == APIPricing.Rates(input: 2, output: 10, cacheWrite5m: 2.5, cacheWrite1h: 4, cacheRead: 0.1))
        #expect(ClaudeUse.title("opus-5-6 fast") == "Opus 5.6 · fast")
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

    @Test func haiku55HasTwoRateCardsByPromptLength() throws {
        // A short prompt: $0.10 in, $0.50 out, cache reads a tenth of input.
        let short: [String: Any] = ["input_tokens": 50_000, "cache_read_input_tokens": 40_000, "output_tokens": 10_000]
        let low = try #require(APIPricing.claudeCost(model: "claude-haiku-5-5", usage: short))
        #expect(abs(low.input - (0.005 + 0.0004)) < 1e-9 && abs(low.output - 0.005) < 1e-9)
        // Past 100K prompt tokens, cached ones included, the whole response is on the higher card.
        let long: [String: Any] = ["input_tokens": 50_000, "cache_read_input_tokens": 60_000, "cache_creation_input_tokens": 10_000, "output_tokens": 10_000]
        let high = try #require(APIPricing.claudeCost(model: "claude-haiku-5-5", usage: long))
        #expect(abs(high.input - (0.025 + 0.003 + 0.00625)) < 1e-9 && abs(high.output - 0.025) < 1e-9)
        // Exactly at the line is still the lower card; Haiku 4.5 has one card at any length.
        let edge: [String: Any] = ["input_tokens": 100_000, "output_tokens": 0]
        #expect(abs((APIPricing.claudeCost(model: "claude-haiku-5-5", usage: edge)?.input ?? 0) - 0.01) < 1e-9)
        let old = try #require(APIPricing.claudeCost(model: "claude-haiku-4-5", usage: long))
        #expect(abs(old.output - 0.05) < 1e-9)
    }

    @Test func aModelGetsItsOwnPriceOrNone() {
        #expect(APIPricing.claude(model: "claude-opus-5-6-20261201", fast: false)?.input == 4, "a dated name is the same model")
        #expect(APIPricing.claude(model: "claude-opus-5", fast: false)?.input == 5 && APIPricing.claude(model: "claude-opus-4-6", fast: false)?.input == 5)
        for model in ["claude-opus-5-7", "claude-opus-5-60", "claude-opus-5-6-preview", "claude-sonnet-6", "opus", ""] {
            #expect(APIPricing.claude(model: model, fast: false) == nil && APIPricing.claude(model: model, fast: true) == nil, "\(model)")
        }
    }
}
