#if os(macOS)
import AppKit
import SwiftUI

/// The board agent's mark: a disc in the AI's color that turns while it works and swells
/// while it listens. Core Animation, and only while busy or listening.
struct BoardAssistantOrb: NSViewRepresentable {
    var busy: Bool
    var listening: Bool

    func makeNSView(context: Context) -> BoardAssistantOrbView { BoardAssistantOrbView() }

    func updateNSView(_ view: BoardAssistantOrbView, context: Context) {
        view.set(busy: busy, listening: listening)
    }
}

final class BoardAssistantOrbView: NSView {
    private let disc = CAGradientLayer()
    private let shine = CAGradientLayer()
    private var busy = false
    private var listening = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        let core = Tellurion.chrome.core.nsColor, gold = Tellurion.chrome.gold.nsColor
        disc.type = .conic
        disc.startPoint = CGPoint(x: 0.5, y: 0.5)
        disc.endPoint = CGPoint(x: 0.5, y: 0)
        disc.colors = [core, gold, core.withAlphaComponent(0.55), gold.withAlphaComponent(0.8), core].map(\.cgColor)
        shine.type = .radial
        shine.startPoint = CGPoint(x: 0.35, y: 0.7)
        shine.endPoint = CGPoint(x: 1.05, y: 0)
        shine.colors = [NSColor.white.withAlphaComponent(0.55).cgColor, NSColor.white.withAlphaComponent(0).cgColor]
        layer?.addSublayer(disc)
        layer?.addSublayer(shine)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in [disc, shine] {
            layer.frame = bounds
            layer.cornerRadius = bounds.width / 2
            layer.masksToBounds = true
        }
        CATransaction.commit()
    }

    func set(busy: Bool, listening: Bool) {
        guard busy != self.busy || listening != self.listening else { return }
        self.busy = busy
        self.listening = listening
        let still = TellurionSettings.motion != .full
        if busy && !still {
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            spin.toValue = -Double.pi * 2
            spin.duration = 1.4
            spin.repeatCount = .infinity
            spin.preferredFrameRateRange = Motion.chromeRate
            disc.add(spin, forKey: "spin")
        } else {
            disc.removeAnimation(forKey: "spin")
        }
        if listening && !still {
            let pulse = CABasicAnimation(keyPath: "transform.scale")
            pulse.fromValue = 0.86
            pulse.toValue = 1.0
            pulse.duration = 0.6
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.preferredFrameRateRange = Motion.chromeRate
            layer?.add(pulse, forKey: "pulse")
        } else {
            layer?.removeAnimation(forKey: "pulse")
        }
        alphaValue = busy || listening ? 1 : 0.85
    }
}
#endif
