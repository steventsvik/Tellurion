import AppKit
import Foundation
import SwiftUI
import Testing

@testable import Ghostty

/// The Dark Side section of Settings only lists the offensive security tools. These hold it
/// to that: nothing is on by default, a switch is the same call as before and starts nothing,
/// each tool keeps its own check, and what was chosen before stays chosen.
@MainActor
struct DarkSideTests {
    private final class Calls {
        var made: [(TellurionFeature, Bool)] = []
    }

    // MARK: Off by default, and the section turns nothing on

    @Test func everyDarkSideToolIsOptIn() {
        #expect(!DarkSide.tools.isEmpty)
        #expect(DarkSide.features == [.pentest, .decepticon])
        #expect(DarkSide.features.count == DarkSide.tools.count)
        for feature in DarkSide.features {
            #expect(TellurionSettings.optIn.contains(feature), "\(feature.rawValue)")
            #expect(!TellurionSettings.isOn(feature, stored: nil), "\(feature.rawValue)")
        }
    }

    @Test func noPresetTouchesADarkSideTool() {
        for preset in TellurionPreset.allCases {
            let set = TellurionSettings.presetFeatures(preset)
            #expect(Set(set.keys).isDisjoint(with: DarkSide.features), "\(preset.rawValue)")
            #expect(Set(set.keys).isDisjoint(with: TellurionSettings.optIn), "\(preset.rawValue)")
        }
        // "Everything" still sets every feature that isn't opt-in, and to on.
        let everything = TellurionSettings.presetFeatures(.everything)
        #expect(Set(everything.keys) == Set(TellurionFeature.allCases).subtracting(TellurionSettings.optIn))
        #expect(everything.values.allSatisfy { $0 })
    }

    @Test func theWelcomeWindowLeavesTheDarkSideOut() {
        #expect(!FeatureGroup.welcome.contains(.darkSide))
        #expect(FeatureGroup.welcome == FeatureGroup.allCases.filter { $0 != .darkSide })
        #expect(Set(FeatureGroup.welcome.flatMap(\.features)).isDisjoint(with: DarkSide.features))
    }

    /// Drawing the page, with the tools off and with them on, flips no switch.
    @Test func openingTheSectionTurnsNothingOn() throws {
        for state in [false, true] {
            let calls = Calls()
            let page = DarkSideSettingsPage(isOn: { _ in state }, set: { calls.made.append(($0, $1)) })
                .frame(width: 540).environment(\.colorScheme, .dark)
            let host = NSHostingView(rootView: page)
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            #expect(host.fittingSize.height > 100)
            #expect(calls.made.isEmpty)
        }
    }

    // MARK: A switch is the same call, and starts nothing

    @Test func noDarkSideToolHasAClock() {
        #expect(TellurionSettings.clocked == [.scheduled, .dreams])
        #expect(TellurionSettings.clocked.isDisjoint(with: DarkSide.features))
    }

    /// On or off, the section passes one feature to the switch every feature uses, once, as
    /// given. Off therefore reaches what each tool does today: ARTEX's services are taken
    /// down, Decepticon asks first.
    @Test func theSectionForwardsASwitchOnceAndUnchanged() {
        for tool in DarkSide.tools {
            for on in [true, false] {
                let calls = Calls()
                DarkSide.set(tool.feature, on: on) { calls.made.append(($0, $1)) }
                #expect(calls.made.count == 1)
                #expect(calls.made.first?.0 == tool.feature)
                #expect(calls.made.first?.1 == on)
            }
        }
    }

    // MARK: Each tool keeps its own authorization

    @Test func aFreshArtexTaskStillNeedsAuthorization() {
        let fresh = ArtexConfiguration()
        #expect(!fresh.authorized)
        #expect(fresh.taskProblems.contains("Confirm that you own the target or are authorized to test it."))
    }

    @Test func aFreshDecepticonFormStillNeedsAuthorization() {
        let fresh = DecepticonLaunch()
        #expect(!fresh.authorized)
        #expect(fresh.launchProblems.contains(DecepticonLaunch.authorizationProblem))
    }

    /// Every row says in plain words what the tool is for and what turning it off does.
    @Test func everyToolSaysWhatItIsAndThatItIsForAuthorizedTesting() {
        #expect(DarkSide.tag == "AUTHORIZED TESTING ONLY")
        #expect(DarkSide.epigraph == "> nothing here runs until you say so")
        #expect(FeatureGroup.darkSide.title == "Dark Side")
        #expect(FeatureGroup.darkSide.detail.hasPrefix("Offensive security tools."))
        for tool in DarkSide.tools {
            #expect(tool.feature.detail.contains("authorized"), "\(tool.id)")
            #expect(!(tool.warning ?? "").isEmpty, "\(tool.id)")
            #expect(!tool.symbol.isEmpty)
        }
        #expect(DarkSide.tools.first { $0.feature == .pentest }?.warning == "Turning this off stops ARTEX's services.")
        #expect(DarkSide.tools.first { $0.feature == .decepticon }?.warning == "Turning this off does not stop Decepticon's services; it asks first.")
    }

    // MARK: What was chosen before stays chosen

    @Test func theSwitchesKeepTheirKeys() {
        #expect(TellurionFeature.pentest.key == "ExtremeFeature.pentest")
        #expect(TellurionFeature.decepticon.key == "ExtremeFeature.decepticon")
    }

    @Test func aStoredChoiceCarriesOver() {
        for feature in DarkSide.features {
            #expect(TellurionSettings.isOn(feature, stored: true))
            #expect(!TellurionSettings.isOn(feature, stored: false))
        }
        // And nothing changed for a feature that is on unless turned off.
        #expect(TellurionSettings.isOn(.editor, stored: nil))
        #expect(!TellurionSettings.isOn(.editor, stored: false))
    }

    @Test func aStoredPageStillOpens() {
        #expect(SettingsPage(id: "models") == .features(.models))
        #expect(SettingsPage(id: "review") == .features(.review))
        #expect(SettingsPage(id: "darkside") == .features(.darkSide))
        #expect(SettingsPage.all.last == .features(.darkSide))
    }

    // MARK: One group each

    @Test func theToolsMovedAndNothingElseDid() {
        #expect(FeatureGroup.darkSide.features == [.pentest, .decepticon])
        #expect(TellurionFeature.pentest.group == .darkSide && TellurionFeature.decepticon.group == .darkSide)
        #expect(Set(FeatureGroup.review.features) == [.review, .proof, .undo, .checks, .conflicts, .flightRules, .budgets])
        #expect(Set(FeatureGroup.models.features) == [.localModels, .modelLab, .smallJobs])
        for feature in TellurionFeature.allCases {
            #expect(FeatureGroup.allCases.filter { $0.features.contains(feature) }.count == 1, "\(feature.rawValue)")
        }
    }

    @Test func searchStillFindsTheTools() {
        #expect(TellurionFeature.matching("artex") == [.pentest])
        #expect(TellurionFeature.matching("decepticon") == [.decepticon])
        for words in ["dark side", "security", "pentest", "offensive", "red team", "hacking", "exploit"] {
            #expect(Set(TellurionFeature.matching(words)).isSuperset(of: DarkSide.features), "\(words)")
        }
        // The section's words find its tools and nothing from another group.
        #expect(Set(TellurionFeature.matching("offensive")) == DarkSide.features)
    }
}

/// The real switches, flipped for real. Among the Decepticon workspace's tests because they
/// share its stand-ins and its stored switch, and that suite runs one test at a time. The
/// real switch also rewrites the hooks' flag files and the flight rules in force, so each
/// test first requires the test home: without it those would be the user's own.
extension DecepticonWorkspaceTests {
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func add() { lock.withLock { count += 1 } }
        var value: Int { lock.withLock { count } }
    }

    /// Sets the stored switch aside, runs `body` with it unset, and puts it back.
    private func withSwitchUnset(_ feature: TellurionFeature, _ body: () async throws -> Void) async rethrows {
        let was = UserDefaults.standard.object(forKey: feature.key)
        UserDefaults.standard.removeObject(forKey: feature.key)
        defer {
            if let was { UserDefaults.standard.set(was, forKey: feature.key) } else { UserDefaults.standard.removeObject(forKey: feature.key) }
        }
        try await body()
    }

    @Test func switchingDecepticonOnRunsNothing() async throws {
        try #require(TestHooks.home != nil, "needs TELLURION_TEST_HOME: the real switch writes files")
        let runs = Counter(), downloads = Counter()
        var consoles = 0
        DecepticonWorkspace.runnerOverride = { _ in
            runs.add()
            return ProcessRunner.Output(status: 0, stdout: Data("[]".utf8), stderr: Data())
        }
        DecepticonWorkspace.downloadOverride = { _ in
            downloads.add()
            return .failure(HookInstaller.Failure(message: "no download in a test"))
        }
        DecepticonWorkspace.consoleOverride = { _ in consoles += 1 }
        defer {
            DecepticonWorkspace.runnerOverride = nil
            DecepticonWorkspace.downloadOverride = nil
            DecepticonWorkspace.consoleOverride = nil
        }
        try await withSwitchUnset(.decepticon) {
            #expect(!TellurionSettings.isOn(.decepticon))
            DarkSide.set(.decepticon, on: true)
            #expect(TellurionSettings.isOn(.decepticon))
            try await Task.sleep(nanoseconds: 500_000_000)
            #expect(runs.value == 0)
            #expect(downloads.value == 0)
            #expect(consoles == 0)
        }
    }

    /// What can be seen without a stand-in for ARTEX's commands: nothing is installed, and its
    /// model is where it was and isn't working on anything. It does not count processes.
    @Test func switchingArtexOnInstallsNothingAndLeavesItsModelAlone() async throws {
        try #require(TestHooks.home != nil, "needs TELLURION_TEST_HOME: the real switch writes files")
        // In the test home there is no ARTEX, so "still not installed" means something.
        try #require(!ArtexPentestModel.installed)
        let model = ArtexPentestModel.shared
        let before = model.state
        try await withSwitchUnset(.pentest) {
            #expect(!TellurionSettings.isOn(.pentest))
            DarkSide.set(.pentest, on: true)
            #expect(TellurionSettings.isOn(.pentest))
            try await Task.sleep(nanoseconds: 500_000_000)
            #expect(!ArtexPentestModel.installed)
            #expect(!FileManager.default.fileExists(atPath: ArtexPentestModel.root.path))
            #expect(model.state == before)
            if case .working = model.state { Issue.record("ARTEX's model started working") }
        }
    }
}
