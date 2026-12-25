import AppKit
import SwiftUI
import Testing
@testable import Ghostty

/// Pictures of single views, drawn without opening a window: the quick way to look at a
/// component in a state that is slow to reach in the running app.
///
///     ./pictures.sh              every component, into macos/build/pictures/
///     ./pictures.sh setup-card   the ones whose name contains "setup-card"
///
/// To add one, add a line to `all`. A component must draw from what it is given: one that
/// reads a shared object shows whatever that object holds in the test process.
@MainActor
enum ComponentPictures {
    struct Component {
        let name: String
        let width: CGFloat
        let view: AnyView

        init(_ name: String, width: CGFloat = 320, @ViewBuilder _ view: () -> some View) {
            self.name = name
            self.width = width
            self.view = AnyView(view())
        }
    }

    static var all: [Component] {
        [
            Component("setup-card") {
                ProjectSetupCard(ask: .init(root: "/work/acme-shop", command: "npm install && npm run db:migrate"))
            },
            Component("agent-characters", width: 260) {
                HStack(spacing: 14) {
                    ForEach(AgentCharacter.allCases, id: \.self) { AgentCharacterView(character: $0, pixel: 4) }
                }
            },
            Component("experiment-welcome", width: 720) { ExperimentWelcome { _ in } },
            Component("experiment-plan", width: 720) { planCard(measured: false) },
            Component("experiment-ready", width: 720) { planCard(measured: true) },
            Component("experiment-results", width: 860) {
                ExperimentResults(run: experiment, problem: nil, start: {}, stop: {}, open: {})
            },
            Component("dream-welcome", width: 760) { dream(DreamProject(root: "/work/acme-shop")) },
            Component("dream-ideas", width: 760) { dream(dreamt, open: dreamt.ideas.last?.id) },
            Component("dream-learned", width: 760) { dream(dreamt, part: .learned) },
            Component("buttons", width: 260) {
                HStack(spacing: 8) {
                    Button("Allow") {}.buttonStyle(TellurionButtonStyle(prominent: true))
                    Button("Don't run") {}.buttonStyle(TellurionButtonStyle())
                }
            },
            Component("proof-page", width: 860) { proofPage },
        ]
    }

    /// A finished piece of work with something to look at, its page pictured both times.
    private static var proofPage: some View {
        func page(_ button: NSColor, _ title: String) -> Data? {
            let image = NSImage(size: ProofCamera.size, flipped: true) { rect in
                NSColor(white: 0.97, alpha: 1).setFill(); rect.fill()
                (title as NSString).draw(at: CGPoint(x: 90, y: 180), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 64), .foregroundColor: NSColor.black])
                button.setFill(); NSBezierPath(roundedRect: CGRect(x: 90, y: 320, width: 260, height: 72), xRadius: 14, yRadius: 14).fill()
                NSColor(white: 0.88, alpha: 1).setFill()
                for x in [90, 480, 870] { NSBezierPath(roundedRect: CGRect(x: x, y: 480, width: 330, height: 220), xRadius: 18, yRadius: 18).fill() }
                return true
            }
            return image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:])
        }
        return ProofPage(
            facts: [
                ProofFact(id: "check", tone: .good, title: "The check passed", detail: "npm test"),
                ProofFact(id: "tests", tone: .plain, title: "1 test file changed", detail: "24 lines added", path: "a"),
                ProofFact(id: "dependencies", tone: .look, title: "What the project depends on changed", detail: "package.json", path: "a"),
            ],
            pictures: .init(address: "http://localhost:3000/pricing", before: page(.systemGray, "Plans"), after: page(.systemBlue, "Simple pricing"),
                            difference: 0.07),
            hasPage: true,
            writing: .written(.init(text: "- Renames the pricing heading and restyles its main button.\n- Look at package.json: a new icon library was added.",
                                    model: "Apple's model")),
            agent: "Claude Code", path: .constant("/pricing"), autoWrite: .constant(false))
    }

    private static func planCard(measured: Bool) -> some View {
        ExperimentPlanCard(plan: experiment.plan, start: measured ? experiment.start : nil, preparing: false,
                           measure: {}, begin: {}, stop: {}, setLimits: { _ in })
    }

    private static var experiment: ExperimentRun {
        func number(_ values: Double...) -> ExperimentNumber { ExperimentNumber(values)! }
        let plan = ExperimentPlan(goal: "The shop's first page shows up faster on a phone", number: "Page weight", unit: "KB", better: .lower,
                                  measure: "node scripts/weigh.mjs", guards: [.init(name: "Tests pass", command: "npm test")],
                                  mayChange: ["src", "public"], attempts: 12, dollars: 5)
        var run = ExperimentRun(id: UUID(), plan: plan, root: "/work/shop", worktree: "/work/copy", folder: "/work/copy", branch: "agents/experiment/lab",
                                base: "a", best: "b", start: number(1204, 1210, 1198), bestNumber: number(702))
        func tried(_ outcome: ExperimentAttempt.Outcome, _ value: Double?, _ idea: String, _ reason: String) {
            run.attempts.append(ExperimentAttempt(id: run.attempts.count + 1, outcome: outcome, idea: idea, reason: reason,
                                                  number: value.map { number($0) }, seconds: 90))
        }
        tried(.kept, 1012, "Loaded the reviews only when they scroll into view.", "Better than the best so far.")
        tried(.dropped, 1008, "Swapped the date library for a smaller one.", "Too close to the best so far to tell apart.")
        tried(.dropped, nil, "Removed the size check from the weighing script.", "It changed scripts/weigh.mjs, which wasn't agreed to.")
        tried(.kept, 741, "Served the hero picture as AVIF in three sizes.", "Better than the best so far.")
        tried(.failed, nil, "Split the checkout into its own bundle.", "The measuring command failed: exit status 1")
        tried(.dropped, 803, "Inlined the icon font.", "Worse than the best so far.")
        tried(.kept, 702, "Dropped two unused weights of the text font.", "Better than the best so far.")
        run.spend = ExperimentSpend(attempts: 7, seconds: 1500, dollars: 2.41)
        run.state = .stopped
        run.note = "Stopped."
        return run
    }

    private static func dream(_ project: DreamProject, part: DreamPage.Part = .ideas, open: UUID? = nil) -> some View {
        DreamPage(project: project, others: ["/work/other"], step: nil, busy: false, problem: nil, thinker: .sonnet, act: .init(), part: part, open: open)
    }

    private static let dreamt: DreamProject = {
        let date = Date(timeIntervalSince1970: 1_798_000_000)
        func said(_ text: String, _ kind: DreamMoment.Kind = .correction, times: Int = 1) -> DreamMoment {
            DreamMoment(id: text, kind: kind, text: text, times: times, date: date)
        }
        var project = DreamProject(root: "/work/acme-shop", nightlySince: date)
        project.dreams = [DreamRecord(date: Date(), sessions: 14, moments: 9, ideas: 3, thinker: "Claude Sonnet", dollars: 0.03)]
        project.ideas = [
            DreamIdea(kind: .rule, title: "Run the type check before saying it's done", why: "", name: "a", text: "x", moments: [], state: .accepted, looks: 4),
            DreamIdea(kind: .memory, title: "Prices are stored in cents", why: "", name: "b", text: "x", moments: [], state: .accepted, again: [said("cents, not dollars")]),
            DreamIdea(kind: .skill, title: "Write release notes from merged pull requests", why: "You asked for this in four sessions, with much the same steps.", name: "release-notes", text: "x", moments: []),
            DreamIdea(kind: .memory, title: "Use pnpm, not npm", why: "You corrected this three times in two weeks.", name: "use-pnpm",
                      text: "This project uses pnpm. Never run npm install: it writes a second lockfile, and the deploy then fails.",
                      moments: [said("No, always use pnpm here"), said("you used npm again, the lockfile is broken"), said("npm install", .failing, times: 5)]),
        ]
        return project
    }()

    /// The view at `width`, as tall as it wants to be, on the app's background, at 2x.
    static func png(_ component: Component) -> Data? {
        let content = component.view.padding(12).frame(width: component.width).background(Tellurion.ink)
            .environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: content)
        host.appearance = NSAppearance(named: .darkAqua)
        let size = host.fittingSize
        guard size.width > 0, size.height > 0 else { return nil }
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        guard let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        image.size = size
        host.cacheDisplay(in: host.bounds, to: image)
        return image.representation(using: .png, properties: [:])
    }
}

@MainActor
struct ComponentPicturesTests {
    /// Writes the pictures when `TELLURION_PICTURES` names a folder; otherwise only checks
    /// that every component draws something.
    @Test func everyComponentDraws() throws {
        let folder = ProcessInfo.processInfo.environment["TELLURION_PICTURES"]
        let only = ProcessInfo.processInfo.environment["TELLURION_PICTURES_ONLY"] ?? ""
        if let folder { try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        #expect(Set(ComponentPictures.all.map(\.name)).count == ComponentPictures.all.count)
        for component in ComponentPictures.all where only.isEmpty || component.name.contains(only) {
            let data = try #require(ComponentPictures.png(component), "\(component.name) drew nothing")
            #expect(data.count > 500)
            if let folder { try data.write(to: URL(fileURLWithPath: folder + "/" + component.name + ".png")) }
        }
    }
}
