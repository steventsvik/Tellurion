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
            Component("dream-welcome", width: 760) { dream(DreamProject(root: "/work/acme-shop")) },
            Component("dream-ideas", width: 760) { dream(dreamt, open: dreamt.ideas.last?.id) },
            Component("dream-learned", width: 760) { dream(dreamt, part: .learned) },
            Component("buttons", width: 260) {
                HStack(spacing: 8) {
                    Button("Allow") {}.buttonStyle(TellurionButtonStyle(prominent: true))
                    Button("Don't run") {}.buttonStyle(TellurionButtonStyle())
                }
            },
        ]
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
