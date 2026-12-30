#if os(macOS) && TELLURION_TEST_HOOKS
import AppKit

/// The demo script's `decepticon` lines. They press the same buttons as the window, and get
/// past none of its checks: `launch` starts nothing while the form has a problem, and
/// `engage` opens nothing unless the line says `authorized`.
///
///     decepticon open | install | launch | stoprun | stop | home | console | doctor
///     decepticon form <json>      name, target, also, out, goal, cap, agent_cap, hours, authorized
///     decepticon engage <name> [continue] [authorized]
///     decepticon go <overview|new|engagements|console|diagnostics>
///     decepticon state
///     decepticon shot <file.png>
extension DecepticonWorkspace {
    func demo(_ action: String, _ rest: String) {
        switch action {
        case "open": DecepticonWindow.show()
        case "install": install()
        case "launch": launch()
        case "stoprun": stopRun()
        case "stop": stopServices()
        case "home": revealHome()
        case "console": openConsole()
        case "doctor": runDoctor()
        case "form":
            guard let fields = (try? JSONSerialization.jsonObject(with: Data(rest.utf8))) as? [String: Any] else { break }
            var next = DecepticonLaunch()
            next.name = fields["name"] as? String ?? ""
            next.target = fields["target"] as? String ?? ""
            next.alsoInScope = fields["also"] as? String ?? ""
            next.outOfScope = fields["out"] as? String ?? ""
            next.goal = fields["goal"] as? String ?? ""
            next.cap = fields["cap"] as? Int ?? DecepticonLaunch.defaultCap
            next.perAgentCap = fields["agent_cap"] as? Int ?? DecepticonLaunch.defaultPerAgentCap
            next.hours = fields["hours"] as? Int ?? DecepticonLaunch.defaultHours
            next.authorized = fields["authorized"] as? Bool ?? false
            form = next
        case "engage":
            let words = rest.split(separator: " ").map(String.init)
            guard let name = words.first else { break }
            let asked = Opening(name: name, continuing: words.contains("continue"), scope: DecepticonScope.read(name: name),
                               lacking: DecepticonEnvironment.limits().lacking)
            open(asked, authorized: words.contains("authorized"))
        case "go":
            if let page = Page(rawValue: rest) { trigger(page: page) }
        case "shot": Self.shot(to: rest)
        default: break
        }
        DemoDirector.note("decepticon \(action) state=\(state) page=\(page.rawValue) stopping=\(stopping) "
            + "installing=\(installing) step=\(launchStep ?? "none") run=\(run?.name ?? "none") approvals=\(approvals.count) "
            + "services=\(services.map { "\($0.name):\($0.state)" }) "
            + "engagements=\(engagements.map { "\($0.name):\($0.ready)" }) "
            + "problems=\(launchProblems().count) alert=\(alert ?? "none")")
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
#endif
