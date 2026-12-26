import AppKit
import Testing
@testable import Ghostty

/// The bar across a terminal while its program works.
@MainActor struct BouncingBarTests {
    @Test func theBlockGoesFromEndToEndAsALayerAnimation() throws {
        let bar = BouncingBarLayer.View(frame: NSRect(x: 0, y: 0, width: 400, height: 2))
        bar.layout()
        #expect(bar.block.frame == CGRect(x: 0, y: 0, width: 100, height: 2))
        let move = try #require(bar.block.animation(forKey: "bounce") as? CABasicAnimation)
        #expect(move.fromValue as? CGFloat == 50)
        #expect(move.toValue as? CGFloat == 350)
        #expect(move.autoreverses && move.repeatCount == .infinity)
    }

    @Test func aNewWidthMovesTheEnds() throws {
        let bar = BouncingBarLayer.View(frame: NSRect(x: 0, y: 0, width: 400, height: 2))
        bar.layout()
        bar.frame.size.width = 800
        bar.layout()
        let move = try #require(bar.block.animation(forKey: "bounce") as? CABasicAnimation)
        #expect(move.toValue as? CGFloat == 700)
    }

    @Test func itStopsWhileNobodySeesIt() {
        let bar = BouncingBarLayer.View(frame: NSRect(x: 0, y: 0, width: 400, height: 2))
        bar.layout()
        bar.moving = false
        #expect(bar.block.animation(forKey: "bounce") == nil)
        // A new size meanwhile doesn't set it going.
        bar.frame.size.width = 800
        bar.layout()
        #expect(bar.block.animation(forKey: "bounce") == nil)
        bar.moving = true
        #expect((bar.block.animation(forKey: "bounce") as? CABasicAnimation)?.toValue as? CGFloat == 700)
    }
}
