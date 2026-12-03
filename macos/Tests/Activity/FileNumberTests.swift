import Foundation
import Testing
@testable import Ghostty

/// Numbers from files other programs write are cut down or left out, never trapped on.
struct FileNumberTests {
    private func json(_ text: String) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    @Test func aCountStaysInRange() throws {
        let values = try json(#"{"most":9223372036854775807,"huge":1e300,"below":-5,"part":1.5,"past":18446744073709551615,"fine":12,"text":"7"}"#)
        #expect(FileNumber.count(values["most"]) == FileNumber.most)
        #expect(FileNumber.count(values["huge"]) == 0)
        #expect(FileNumber.count(values["below"]) == 0)
        #expect(FileNumber.count(values["part"]) == 0)
        #expect(FileNumber.count(values["past"]) == 0)
        #expect(FileNumber.count(values["fine"]) == 12)
        #expect(FileNumber.count(values["text"]) == 0)
        #expect(FileNumber.count(values["missing"]) == 0)
    }

    @Test func aTotalStopsInsteadOfOverflowing() {
        #expect(FileNumber.sum(2, 3) == 5)
        #expect(FileNumber.sum(Int.max, Int.max) == FileNumber.mostTotal)
        #expect(FileNumber.sum(Int.max, 1) == FileNumber.mostTotal)
        #expect(FileNumber.sum(Int.min, 3) == 3)
        #expect(zip([1, Int.max], [2, Int.max]).map(FileNumber.sum) == [3, FileNumber.mostTotal])
        // A few totals still add up inside an Int.
        #expect(FileNumber.mostTotal.multipliedReportingOverflow(by: 8).overflow == false)
    }

    @Test func aDoubleBecomesAWholeNumberWithoutTrapping() {
        #expect(FileNumber.whole(12.7) == 12)
        #expect(FileNumber.whole(1e300) == FileNumber.mostTotal)
        #expect(FileNumber.whole(Double(Int.max)) == FileNumber.mostTotal)
        #expect(FileNumber.whole(.infinity) == FileNumber.mostTotal)
        #expect(FileNumber.whole(-.infinity) == 0)
        #expect(FileNumber.whole(-3) == 0)
        #expect(FileNumber.whole(.nan) == 0)
    }

    @Test func aPercentageIsARealNumberInRange() throws {
        let values = try json(#"{"huge":1e300,"below":-1e300,"fine":42.4,"over":104,"text":"50"}"#)
        #expect(FileNumber.percent(values["huge"]) == 999)
        #expect(FileNumber.percent(values["below"]) == 0)
        #expect(FileNumber.percent(values["fine"]) == 42.4)
        #expect(FileNumber.percent(values["over"]) == 104)
        #expect(FileNumber.percent(values["text"]) == nil)
        #expect(FileNumber.percent(values["missing"]) == nil)
        #expect(FileNumber.percent(Double.infinity) == nil)
        #expect(FileNumber.percent(Double.nan) == nil)
    }

    @Test func aTimeThatCannotBeOneIsLeftOut() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let values = try json(#"{"huge":1e300,"below":-1e300,"soon":1800003600,"past":1700000000,"far":1900000000}"#)
        #expect(FileNumber.date(values["huge"], now: now) == nil)
        #expect(FileNumber.date(values["below"], now: now) == nil)
        #expect(FileNumber.date(values["far"], now: now) == nil)
        #expect(FileNumber.date(values["soon"], now: now) == Date(timeIntervalSince1970: 1_800_003_600))
        // A reset that has passed still counts: it's how a window is known to have reset.
        #expect(FileNumber.date(values["past"], now: now) == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(FileNumber.date(Double.infinity, now: now) == nil)
        #expect(FileNumber.date(Double.nan, now: now) == nil)
        #expect(FileNumber.date("1800003600", now: now) == nil)
    }
}
