import Foundation
import Testing
@testable import Ghostty

/// Transcripts with absurd token counts are read to the end. Each of these stopped the app.
struct TranscriptNumbersTests {
    private let most = "9223372036854775807"
    private let least = "-9223372036854775808"

    private func claude(_ id: String, model: String = "claude-sonnet-4-5", input: String = "0", written: String = "0",
                        read: String = "0", output: String = "0") -> String {
        """
        {"type":"assistant","timestamp":"2026-10-01T10:00:00.000Z","cwd":"/tmp/project","message":{"id":"\(id)","model":"\(model)",\
        "content":[{"type":"text","text":"ok"}],"usage":{"input_tokens":\(input),"cache_creation_input_tokens":\(written),\
        "cache_read_input_tokens":\(read),"output_tokens":\(output)}}}
        """
    }

    private func codexTotals(input: String, cached: String = "0", output: String = "0", at time: String = "10:00:05") -> String {
        """
        {"timestamp":"2026-10-01T\(time).000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":\
        {"input_tokens":\(input),"cached_input_tokens":\(cached),"output_tokens":\(output)}}}}
        """
    }

    private func data(_ lines: [String]) -> Data { Data(lines.joined(separator: "\n").utf8) }

    // MARK: Activity

    @Test func activityReadsAClaudeReplyWhoseCountsOverflowTogether() {
        let session = ActivityStats.parseClaude(data([claude("a", input: most, read: "1", output: most)]), id: "s")
        #expect(session.tokensIn == FileNumber.most + 1)
        #expect(session.tokensOut == FileNumber.most)
    }

    @Test func activityReadsManyOversizedClaudeReplies() {
        let lines = (0..<40).map { claude("m\($0)", input: most, written: most, read: most, output: most) }
        let session = ActivityStats.parseClaude(data(lines), id: "s")
        #expect(session.tokensIn == 120 * FileNumber.most)
        #expect(session.tokensOut == 40 * FileNumber.most)
        let use = session.claudeModels.values.first?["sonnet-4-5"] ?? []
        #expect(use.count == 5)
        #expect(use.prefix(4).allSatisfy { $0 == 40 * Double(FileNumber.most) })
    }

    @Test func activityReadsNegativeClaudeCountsAsNothing() {
        let session = ActivityStats.parseClaude(data([claude("a", input: least, written: "-1", read: "5", output: least)]), id: "s")
        #expect(session.tokensIn == 5)
        #expect(session.tokensOut == 0)
        let cost = session.claudeCostByDay.values.first ?? []
        #expect(cost.allSatisfy { $0 >= 0 })
    }

    /// One count of Int.max adds up fine, but as a Double it's past what an Int holds: the
    /// check for the long-prompt price converted it back.
    @Test func aLoneLargestCountIsPricedOnAModelWithLongPromptRates() throws {
        let usage = try #require(try JSONSerialization.jsonObject(with: Data(#"{"input_tokens":\#(most)}"#.utf8)) as? [String: Any])
        let cost = try #require(APIPricing.claudeCost(model: "claude-haiku-5-5", usage: usage))
        #expect(cost.input.isFinite && cost.input > 0)
        let session = ActivityStats.parseClaude(data([claude("a", model: "claude-haiku-5-5", input: most)]), id: "s")
        #expect(session.tokensIn == FileNumber.most)
    }

    @Test func aClaudeReplysUseIsKeptInRange() throws {
        let usage = try #require(try JSONSerialization.jsonObject(with: Data(
            #"{"input_tokens":\#(most),"cache_read_input_tokens":\#(least),"cache_creation_input_tokens":1e300,"output_tokens":7}"#.utf8)) as? [String: Any])
        #expect(ClaudeUse.of(usage, dollars: 1) == [Double(FileNumber.most), 0, 0, 7, 1])
    }

    @Test func activityKeepsTheLinesAClaudeSessionChangedInRange() {
        let line = #"{"type":"cost-state","totalLinesAdded":\#(most),"totalLinesRemoved":\#(most)}"#
        let session = ActivityStats.parseClaude(data([line]), id: "s")
        #expect(session.linesAdded == FileNumber.most)
        #expect(session.linesRemoved == FileNumber.most)
        let negative = #"{"type":"cost-state","totalLinesAdded":\#(least),"totalLinesRemoved":3}"#
        let other = ActivityStats.parseClaude(data([negative]), id: "s")
        #expect(other.linesAdded == 0)
        #expect(other.linesRemoved == 3)
    }

    /// Codex's totals only grow, so the step from the last total is taken by subtracting:
    /// a total far below zero after a real one overflowed there.
    @Test func activityReadsACodexTotalFarBelowZero() {
        let session = ActivityStats.parseCodex(data([
            codexTotals(input: "1000", cached: "200", output: "50"),
            codexTotals(input: least, cached: least, output: least, at: "10:00:06"),
        ]), id: "s")
        #expect(session.tokensIn == 1000)
        #expect(session.tokensOut == 50)
        #expect(session.codexTokens.values.first?["unknown"] == [1000, 200, 50])
    }

    @Test func activityReadsOversizedCodexTotals() {
        let session = ActivityStats.parseCodex(data([
            codexTotals(input: "1000", cached: "200", output: "50"),
            codexTotals(input: most, cached: most, output: most, at: "10:00:06"),
        ]), id: "s")
        #expect(session.tokensIn == FileNumber.most)
        #expect(session.tokensOut == FileNumber.most)
        #expect(session.codexTokens.values.first?["unknown"] == [FileNumber.most, FileNumber.most, FileNumber.most])
    }

    // MARK: Budgets

    @Test func aBudgetMeterReadsOversizedClaudeReplies() {
        var meter = TranscriptMeter(format: .claude)
        meter.add(line: Data(claude("a", input: most, written: most, read: most, output: most).utf8))
        meter.add(line: Data(claude("b", input: most, read: "1").utf8))
        let usage = meter.usage(BudgetPrices(codex: APIPricing.publishedCodexRates))
        #expect(usage.tokens == 5 * FileNumber.most + 1)
        #expect(usage.dollars.isFinite)
        // Two meters' use (a session and its sub-agents) adds up without overflowing either.
        let full = BudgetUsage(tokens: Int.max)
        #expect((full + full).tokens == FileNumber.mostTotal)
    }

    @Test func aBudgetMeterReadsTheSameOversizedReplyAgain() {
        var meter = TranscriptMeter(format: .claude)
        meter.add(line: Data(claude("a", input: most, output: most).utf8))
        meter.add(line: Data(claude("a", input: "10", output: "5").utf8))
        #expect(meter.usage(BudgetPrices(codex: APIPricing.publishedCodexRates)).tokens == 15)
    }

    @Test func aBudgetMeterReadsACodexTotalFarBelowZero() {
        var meter = TranscriptMeter(format: .codex)
        meter.add(line: Data(codexTotals(input: "1000", cached: "200", output: "50").utf8))
        meter.add(line: Data(codexTotals(input: least, cached: least, output: least).utf8))
        meter.add(line: Data(codexTotals(input: most, cached: most, output: most).utf8))
        #expect(meter.codexTokens["unknown"] == [FileNumber.most, FileNumber.most, FileNumber.most])
        #expect(meter.usage(BudgetPrices(codex: APIPricing.publishedCodexRates)).tokens == 2 * FileNumber.most)
    }

    // MARK: Agents run without a terminal

    @Test func aTurnsUseIsKeptInRange() throws {
        let usage = try #require(try JSONSerialization.jsonObject(with: Data(
            #"{"input_tokens":\#(most),"cache_creation_input_tokens":\#(most),"cache_read_input_tokens":\#(most),"output_tokens":1e300,"cached_input_tokens":\#(least)}"#.utf8)) as? [String: Any])
        let claude = try #require(HeadlessAgent.claudeUsage(["usage": usage]))
        #expect(claude.tokensIn == 3 * FileNumber.most)
        #expect(claude.tokensOut <= FileNumber.most && claude.tokensOut >= 0)
        let codex = HeadlessAgent.codexUsage(usage, model: nil, rates: [:])
        #expect(codex.tokensIn == FileNumber.most)
        #expect(codex.tokensOut <= FileNumber.most && codex.tokensOut >= 0)
    }

    /// Every session is read in one go when its summary is rebuilt. What each line left behind
    /// used to stay until the last one was read: more than the transcripts themselves.
    @Test func whatALineLeavesBehindIsGoneBeforeTheNext() {
        weak var left: NSObject?
        var read = 0, held = 0
        ActivityStats.eachRecord(in: data(Array(repeating: claude("a"), count: 20) + ["not a record"])) { _ in
            read += 1
            if left != nil { held += 1 }
            let object = NSObject()
            _ = Unmanaged.passRetained(object).autorelease()
            left = object
        }
        #expect(read == 20 && held == 0)
    }
}
