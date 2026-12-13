import Foundation
import Testing
@testable import Ghostty

/// The release's number as pixel art, beside the logo.
struct PixelNumeralsTests {
    @Test func everyDigitIsFiveBySeven() {
        for digit in "0123456789" {
            let rows = PixelNumerals.glyphs[digit] ?? []
            #expect(rows.count == 7 && rows.allSatisfy { $0.count == 5 })
        }
        #expect(PixelNumerals.glyphs["."]?.count == 7)
    }

    @Test func theReleaseIsLaidOutWithAColumnBetweenCharacters() {
        // "2", a gap, the point, a gap, "0": 5 + 1 + 1 + 1 + 5 columns.
        let drawing = PixelNumerals.pixels(of: "2.0")
        #expect(drawing.columns == 13)
        #expect(drawing.lit.allSatisfy { (0..<13).contains($0.x) && (0..<7).contains($0.y) })
        // The point is one pixel, on the bottom row, between the digits.
        #expect(drawing.lit.contains { $0.x == 6 && $0.y == 6 })
        #expect(!drawing.lit.contains { $0.x == 6 && $0.y < 6 })
        // What isn't a digit or a point takes no room.
        #expect(PixelNumerals.pixels(of: "v2").columns == 5)
    }

    @Test func theReleaseNameIsTheVersionsFirstTwoNumbers() {
        #expect(TellurionRelease.name(of: "2.2.0") == "2.2")
        #expect(TellurionRelease.name(of: "2.10") == "2.10")
        // A build with no usable version still shows a number.
        #expect(TellurionRelease.name(of: "") == "2")
        #expect(TellurionRelease.name(of: "dev.build") == "2")
        #expect(PixelNumerals.pixels(of: TellurionRelease.name).columns > 0)
    }
}
