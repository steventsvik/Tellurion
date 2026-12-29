#if os(macOS)
import Foundation

/// One offensive security tool, as the Dark Side section of Settings lists it. Its name and
/// description stay on its `TellurionFeature`, where search and the Tools panel read them.
struct DarkSideTool: Identifiable {
    /// Its switch.
    let feature: TellurionFeature
    let symbol: String
    /// What turning it off does, when something of the tool outlives the switch.
    let warning: String?
    /// Opens its window. Does nothing while the feature is off.
    let open: @MainActor () -> Void

    var id: String { feature.rawValue }
}

/// The tools that attack a target, kept in one place in Settings. The section only lists
/// them: each has its own switch, its own check before a run and its own safeguards, and
/// nothing here reaches into any of that.
///
/// To list a tool, add one entry to `tools`: that puts it on the page, in search under the
/// section's name, and among the opt-in features. As any feature it also needs its
/// `TellurionFeature` case (title, description, key) and a line in the `switch` of
/// `TellurionFeature.group`, which the compiler asks for; and the tests that name the tools
/// (`DarkSideTests`, `SettingsGroupsTests`) are updated with it. What it must bring with it:
/// 1. a description that says what it does and that it is for authorized testing;
/// 2. its own check before any run: a target, a scope and an authorization box that is
///    cleared after each launch and never stored;
/// 3. nothing at switch-on: no download, install, service or run;
/// 4. a defined turn-off (it stops what it started, or asks), named by `warning`;
/// 5. a window opened by `open`, which does nothing while the feature is off;
/// 6. no request in the `tellurion` agent command.
enum DarkSide {
    static let tools: [DarkSideTool] = [
        DarkSideTool(feature: .pentest, symbol: "scope",
                     warning: "Turning this off stops ARTEX's services.",
                     open: { ArtexPentestWindow.show() }),
        DarkSideTool(feature: .decepticon, symbol: "shield.lefthalf.filled",
                     warning: "Turning this off does not stop Decepticon's services; it asks first.",
                     open: { DecepticonWindow.show() }),
    ]

    /// The listed tools' switches. Each is off until turned on (`TellurionSettings.optIn`).
    static let features = Set(tools.map(\.feature))

    static let tag = "AUTHORIZED TESTING ONLY"
    static let epigraph = "> nothing here runs until you say so"
    static let caption = "Every tool is off until you turn it on. A switch only shows the tool in Tellurion: "
        + "it downloads, installs and starts nothing. Each test still asks for its target, its scope and your authorization."
    /// What a search for the section may be typed as.
    static let words = "security pentest hacking red team offensive exploit"

    /// A tool's switch, from the section: the same call as any other feature's switch, for one
    /// feature, passed on once and unchanged. There is no call that takes more than one.
    static func set(_ feature: TellurionFeature, on: Bool,
                    using set: (TellurionFeature, Bool) -> Void = { TellurionSettings.shared.set($0, on: $1) }) {
        set(feature, on)
    }
}
#endif
