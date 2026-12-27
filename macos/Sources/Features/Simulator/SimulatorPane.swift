#if os(macOS)
import SwiftUI

/// The iOS Simulator a project's agents are working with, as `tellurion sim attach` recorded it.
struct SimulatorAttachment: Equatable {
    let root: String
    let udid: String
    let name: String

    /// A simulator's id as simctl prints it. It's handed to a command, so nothing else passes.
    static func isUDID(_ text: String) -> Bool {
        text.range(of: #"^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}\z"#, options: .regularExpression) != nil
    }

    /// One attachment file's contents, or nil if it isn't one.
    static func parse(_ data: Data) -> SimulatorAttachment? {
        guard data.count < 4096, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let root = object["root"] as? String, root.hasPrefix("/"),
              let udid = object["udid"] as? String, isUDID(udid) else { return nil }
        // The name is shown in the pane: without what doesn't show as itself, and never blank.
        let shown = (object["name"] as? String ?? "").unicodeScalars.filter {
            switch $0.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: return false
            default: return true
            }
        }
        let name = String(String(String.UnicodeScalarView(shown)).trimmingCharacters(in: .whitespaces).prefix(60))
        return SimulatorAttachment(root: root, udid: udid, name: name.isEmpty ? "Simulator" : name)
    }

    static var folder: String { AgentTools.root.path + "/sim" }

    /// The attachment for the project at `root`, comparing the folders as the disk has them
    /// (`/tmp` and `/private/tmp` are the same place).
    static func find(for root: String, in folder: String = SimulatorAttachment.folder) -> SimulatorAttachment? {
        let wanted = real(root)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        for name in names.sorted() where name.hasSuffix(".json") {
            guard let data = FileManager.default.contents(atPath: folder + "/" + name), let found = parse(data) else { continue }
            if real(found.root) == wanted { return found }
        }
        return nil
    }

    private static func real(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}

/// The simulator as a pane beside the terminal: what's on the attached device's screen,
/// refreshed while the pane is on screen.
final class SimulatorPane: ObservableObject {
    static let shared = SimulatorPane()
    static let widthKey = "SimulatorPaneWidth"
    static let defaultWidth: Double = 340
    /// Seconds between pictures of the screen.
    static let interval: TimeInterval = 1.5

    @Published private(set) var visibleTabs: Set<ObjectIdentifier> = []

    func isVisible(_ controller: BaseTerminalController) -> Bool {
        visibleTabs.contains(ObjectIdentifier(controller))
    }

    func toggle(_ controller: BaseTerminalController) {
        guard TellurionSettings.isOn(.simulator) || isVisible(controller) else { return }
        let id = ObjectIdentifier(controller)
        Motion.movingPane {
            if visibleTabs.contains(id) { visibleTabs.remove(id) } else { visibleTabs.insert(id) }
        }
    }

    func closeAll() { visibleTabs = [] }

    /// What simctl is asked for one picture of `udid`'s screen.
    static func screenshotArguments(udid: String, to file: String) -> [String] {
        ["simctl", "io", udid, "screenshot", "--type=jpeg", file]
    }

    /// A picture of the device's screen, or why there isn't one. Runs simctl; call it off the main thread.
    static func capture(_ attachment: SimulatorAttachment) -> Result<NSImage, Problem> {
        let tool = TestHooks.simulatorTool ?? "/usr/bin/xcrun"
        guard FileManager.default.isExecutableFile(atPath: tool) else { return .failure(.noXcode) }
        let file = NSTemporaryDirectory() + "tellurion-sim-\(attachment.udid).jpg"
        let result = GitHubPulls.run(tool, screenshotArguments(udid: attachment.udid, to: file), in: NSTemporaryDirectory())
        guard result.status == 0, let image = NSImage(contentsOfFile: file) else {
            let said = result.output + result.error
            if said.contains("xcode-select") || said.contains("unable to find utility") { return .failure(.noXcode) }
            return .failure(said.contains("Invalid device") ? .gone : .notBooted)
        }
        return .success(image)
    }

    enum Problem: Error {
        case noXcode, notBooted, gone

        var text: String {
            switch self {
            case .noXcode: return "Xcode's command line tools weren't found. The simulator comes with Xcode."
            case .notBooted: return "The simulator isn't running. Start it with tellurion sim attach."
            case .gone: return "That simulator no longer exists. Attach another with tellurion sim attach."
            }
        }
    }
}

/// The pane as placed in the window: a resize handle and the pane.
struct SimulatorPaneColumn: View {
    let controller: BaseTerminalController
    /// The most room there is for it: a board keeps some of the window for itself.
    var maxWidth: CGFloat = .infinity
    @AppStorage(SimulatorPane.widthKey) private var width: Double = SimulatorPane.defaultWidth
    @ObservedObject private var layout = WindowLayout.shared

    var body: some View {
        let left = layout.isLeftOfTerminal(.simulator)
        let handle = ColumnResizeHandle(color: Tellurion.line, width: $width, range: 240...560, onTrailingEdge: left)
        HStack(spacing: 0) {
            if !left { handle }
            SimulatorPaneView(controller: controller).frame(width: min(CGFloat(width), maxWidth))
            if left { handle }
        }
        .transition(.move(edge: left ? .leading : .trailing).combined(with: .opacity))
    }
}

private struct SimulatorPaneView: View {
    let controller: BaseTerminalController
    @Environment(\.tellurionOnScreen) private var onScreen
    @State private var attachment: SimulatorAttachment?
    @State private var image: NSImage?
    @State private var problem: SimulatorPane.Problem?

    private var folder: String? { controller.focusedSurface?.pwd }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "iphone").foregroundColor(Tellurion.gold).accessibilityHidden(true)
                Text(attachment?.name ?? "Simulator").font(Tellurion.font(.label, weight: .semibold))
                    .foregroundColor(Tellurion.text).lineLimit(1)
                Spacer(minLength: 4)
                TellurionIconButtonLite(symbol: "xmark", help: "Close the Simulator pane") { SimulatorPane.shared.toggle(controller) }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            Rectangle().fill(Tellurion.line).frame(height: 1)
            Group {
                if let image, problem == nil {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .padding(14)
                        .accessibilityLabel("The simulator's screen")
                } else {
                    Text(message).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                        .fixedSize(horizontal: false, vertical: true).padding(14)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: image == nil || problem != nil ? .topLeading : .center)
        }
        .background(Tellurion.ink)
        // One picture at a time, and none while the window or tab is off screen.
        .task(id: "\(onScreen)|\(folder ?? "")") {
            guard onScreen else { return }
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(nanoseconds: UInt64(SimulatorPane.interval * 1_000_000_000))
            }
        }
    }

    private var message: String {
        if let problem { return problem.text }
        if attachment == nil {
            return "No simulator is attached to this project. In its terminal, or from its agent, run:\n\ntellurion sim attach \"iPhone 16\"\n\ntellurion sim list shows the ones you have."
        }
        return "Reading the screen…"
    }

    private func refresh() async {
        let folder = self.folder
        let result: (SimulatorAttachment?, Result<NSImage, SimulatorPane.Problem>?) = await Task.detached(priority: .utility) {
            guard let folder else { return (nil, nil) }
            guard let found = SimulatorAttachment.find(for: LocalhostProject(folder: folder).root) else { return (nil, nil) }
            return (found, SimulatorPane.capture(found))
        }.value
        guard !Task.isCancelled else { return }
        attachment = result.0
        switch result.1 {
        case .success(let picture): image = picture; problem = nil
        case .failure(let why): problem = why
        case nil: image = nil; problem = nil
        }
    }
}
#endif
