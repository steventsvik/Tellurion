#if os(macOS) && TELLURION_TEST_HOOKS
import AppKit

/// The demo script's `decepticon` lines. They drive the same actions as the workspace:
///
///     decepticon open | install | onboard | launch | resume | stop | home | console
///     decepticon engage <slug> [continue]
///     decepticon go <overview|engagements|console|diagnostics>
///     decepticon state
///     decepticon shot <file.png>
extension DecepticonWorkspace {
    func demo(_ action: String, _ rest: String) {
        switch action {
        case "open": DecepticonWindow.show()
        case "install": install()
        case "onboard": onboard()
        case "launch": launch()
        case "resume": resumeLatest()
        case "stop": stopServices()
        case "home": revealHome()
        case "console": openConsole()
        case "engage":
            let words = rest.split(separator: " ", maxSplits: 1).map(String.init)
            guard let name = words.first else { break }
            // An engagement the refresher has not seen yet is still valid for attach.
            let known = engagements.first { $0.name == name } ?? Engagement(name: name, ready: false)
            attach(known, continuing: words.count > 1 && words[1] == "continue")
        case "go":
            if let page = Page(rawValue: rest) {
                trigger(page: page)
            }
        case "shot": Self.shot(to: rest)
        default: break
        }
        DemoDirector.note("decepticon \(action) state=\(state) session=\(sessionState) busy=\(busy) "
            + "services=\(services.map { "\($0.name):\($0.state):\($0.health)" }) "
            + "engagements=\(engagements.map { "\($0.name):\($0.ready)" }) "
            + "version=\(version) selected=\(selectedEngagement ?? "none")")
    }

    private static func shot(to path: String) {
        guard let window = NSApp.windows.first(where: { $0.title == "Decepticon" }),
              let view = window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            return DemoDirector.note("decepticon shot: no window")
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}

private extension DecepticonWorkspace.SessionState: CustomStringConvertible {
    var description: String {
        switch self {
        case .notStarted: return "notStarted"
        case .ready: return "ready"
        case .attaching: return "attaching"
        case .attached: return "attached"
        case .stopped: return "stopped"
        }
    }
}
#endif
