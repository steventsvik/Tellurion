#if os(macOS)
import AppKit
import SwiftUI

/// Tellurion's own settings: which features are on, how much the chrome moves, the
/// sidebar, and agent setup. Ghostty's settings stay in its config file (⌘,).
enum TellurionSettingsWindow {
    static let windowID = "extreme-settings"

    /// Opens Settings where it was left.
    static func show() { show(page: nil) }

    /// `page`: the page to open on (a `SettingsPage` id).
    static func show(page: String?) {
        if let page, !page.isEmpty { UserDefaults.standard.set(SettingsPage(id: page).id, forKey: SettingsPage.key) }
        AgentToolWindows.show(id: windowID, title: "Tellurion Settings", size: NSSize(width: 800, height: 640)) {
            TellurionSettingsView()
        }
    }
}

struct TellurionSettingsView: View {
    /// For a picture: the page to show and what counts as on, in place of what is stored.
    /// The list, the search field and the Dark Side's switches then change nothing.
    struct Picture {
        let page: SettingsPage
        let isOn: (TellurionFeature) -> Bool
    }

    private let picture: Picture?
    @ObservedObject private var settings = TellurionSettings.shared
    @ObservedObject private var setup = SetupChecks.shared
    @AppStorage(AgentAurora.enabledKey) private var aurora = false
    @AppStorage(VerticalTabs.widthKey) private var sidebarWidth: Double = VerticalTabs.defaultWidth
    @AppStorage(VerticalTabs.condensedKey) private var condensed = false
    @AppStorage(SettingsPage.key) private var pageID = SettingsPage.general.id
    @State private var query = ""

    init(picture: Picture? = nil) { self.picture = picture }

    private var page: SettingsPage { picture?.page ?? SettingsPage(id: pageID) }
    private func isOn(_ feature: TellurionFeature) -> Bool { picture?.isOn(feature) ?? settings.isOn(feature) }
    /// A Dark Side tool's switch: the one call every switch makes.
    private func setTool(_ feature: TellurionFeature, on: Bool) {
        if picture == nil { DarkSide.set(feature, on: on) }
    }
    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        HStack(spacing: 0) {
            list.frame(width: 232)
            Rectangle().fill(Tellurion.line).frame(width: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if searching { results } else { content }
                }
                .padding(.horizontal, 20).padding(.top, 34).padding(.bottom, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .tellurionWindow()
        .onAppear { if picture == nil { setup.refreshIfStale(60) } }
    }

    // MARK: The list of pages

    private var list: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Settings").font(Tellurion.font(.heading, weight: .semibold)).foregroundColor(Tellurion.text)
                .padding(.horizontal, 8).padding(.bottom, 8)
            TextField("Find a feature", text: $query)
                .textFieldStyle(.plain).font(Tellurion.font(.label))
                .padding(.horizontal, 8).frame(height: 26)
                .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).fill(Tellurion.panel))
                .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).strokeBorder(Tellurion.line, lineWidth: 1))
                .padding(.bottom, 8)
                .disabled(picture != nil)
            pageRow(.general)
            pageRow(.look)
            Text("Features").font(Tellurion.font(.caption, weight: .semibold)).foregroundColor(Tellurion.dim)
                .padding(.horizontal, 8).padding(.top, 12).padding(.bottom, 2)
            ForEach(FeatureGroup.allCases) { group in
                // The Dark Side sits under a line of its own, apart from the other groups.
                if group == .darkSide {
                    Rectangle().fill(Tellurion.line).frame(height: 1).padding(.horizontal, 8).padding(.vertical, 6)
                }
                pageRow(.features(group))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.top, 34).padding(.bottom, 12)
    }

    private func pageRow(_ item: SettingsPage) -> some View {
        let selected = !searching && item == page
        let accent = item == .features(.darkSide) ? Tellurion.danger : Tellurion.gold
        return Button {
            guard picture == nil else { return }
            query = ""
            pageID = item.id
        } label: {
            HStack(spacing: 8) {
                Image(systemName: item.symbol).font(.system(size: 12, weight: .medium)).frame(width: 18)
                    .foregroundColor(selected ? accent : Tellurion.muted)
                Text(item.title).font(Tellurion.font(.label, weight: selected ? .semibold : .medium))
                    .foregroundColor(selected ? Tellurion.text : Tellurion.text.opacity(0.85)).lineLimit(1)
                Spacer(minLength: 4)
                if case .features(let group) = item {
                    Text("\(group.features.filter(isOn).count)/\(group.features.count)")
                        .font(Tellurion.font(.caption)).monospacedDigit().foregroundColor(Tellurion.dim)
                        .accessibilityLabel("\(group.features.filter(isOn).count) of \(group.features.count) on")
                }
            }
            .padding(.horizontal, 8).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).fill(selected ? Tellurion.raised : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: A page

    private func heading(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(Tellurion.font(.large, weight: .semibold)).foregroundColor(Tellurion.text)
            Text(detail).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var content: some View {
        if page != .features(.darkSide) { heading(page.title, page.detail) }
        switch page {
        case .general: general
        case .look: look
        case .features(.darkSide):
            DarkSideSettingsPage(isOn: isOn, set: setTool)
        case .features(let group):
            FeatureToggleList(features: group.features)
            if group == .models {
                SettingsMovedNote(text: "ARTEX Pentest is now under Dark Side, at the foot of the list, with the other security tools. Whether it is on did not change.",
                                  button: "Show Dark Side") {
                    if picture == nil { pageID = SettingsPage.features(.darkSide).id }
                }
                SmallJobsSettingsBlock()
            }
            if group == .agents { ProofsDownloadsBlock() }
        }
    }

    @ViewBuilder private var results: some View {
        let found = TellurionFeature.matching(query)
        heading("Features with \u{201C}\(query.trimmingCharacters(in: .whitespaces))\u{201D}", found.isEmpty ? "None. Try another word." : "\(found.count) found")
        ForEach(FeatureGroup.allCases.filter { group in found.contains { $0.group == group } }) { group in
            VStack(alignment: .leading, spacing: 8) {
                TellurionSectionLabel(group.title)
                if group == .darkSide {
                    // Found by search, a tool still says what it is for and what turning it off does.
                    DarkSideToolList(tools: DarkSide.tools.filter { found.contains($0.feature) }, isOn: isOn, set: setTool)
                } else {
                    FeatureToggleList(features: found.filter { $0.group == group })
                }
            }
        }
    }

    @ViewBuilder private var general: some View {
        VStack(alignment: .leading, spacing: 10) {
            TellurionSectionLabel("Edition")
            EditionPicker()
            Text("Decides what a new window is. Switching to Board opens a board; your open windows stay.")
                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
        }
        VStack(alignment: .leading, spacing: 10) {
            TellurionSectionLabel("Start from")
            FeaturePresetPicker()
            Text("Sets every feature at once. Each one has its own switch under Features.")
                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
        }
        VStack(alignment: .leading, spacing: 10) {
            TellurionSectionLabel("Agent setup")
            settingRow(agentTitle, "Hooks that let Claude Code and Codex report their status") {
                HStack(spacing: 8) {
                    Button("Check Setup…") { SetupCheckWindow.show() }
                    Button("Remove…") { HookRemoval.confirm() }
                }
            }
        }
        VStack(alignment: .leading, spacing: 10) {
            TellurionSectionLabel("Shortcuts")
            settingRow("Every shortcut", "Hold ⌃⌘ for a moment, or press ⌃⌘/") {
                Button("Show") { ShortcutSheet.shared.show(sticky: true) }
            }
        }
    }

    @ViewBuilder private var look: some View {
        VStack(alignment: .leading, spacing: 10) {
            TellurionSectionLabel("Design")
            settingRow("Design", designDetail) {
                Button("Open Design…") { DesignWindow.show() }
            }
            settingRow("Animation", "Status only keeps spinners and status lights, and stops the decoration") {
                Picker("", selection: Binding(get: { settings.motion }, set: { settings.motion = $0 })) {
                    ForEach(TellurionMotionLevel.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 200)
                .accessibilityLabel("Animation")
            }
            settingRow("Aurora", "Light behind the terminal that follows the tab's agents") {
                Toggle("", isOn: $aurora).toggleStyle(.switch).accessibilityLabel("Aurora")
            }
        }
        VStack(alignment: .leading, spacing: 10) {
            TellurionSectionLabel("Sidebar")
            settingRow("Compact rows", "One line per pane in the sidebar") {
                Toggle("", isOn: $condensed).toggleStyle(.switch).accessibilityLabel("Compact rows")
            }
            settingRow("Sidebar width", "\(Int(sidebarWidth)) points; you can also drag its edge") {
                Slider(value: $sidebarWidth, in: VerticalTabs.widthRange, step: 10).frame(width: 200)
                    .accessibilityLabel("Sidebar width")
            }
            Text("Right-click a project in the sidebar to give it its own icon and color.")
                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
        }
    }

    private var designDetail: String {
        let name = DesignStore.shared.design.name
        return DesignStore.shared.design.isStandardLook ? "Tellurion as shipped; templates, your own colors, font, window and logo"
            : "\(name): terminal colors, chrome, font, window and logo"
    }

    private var agentTitle: String {
        switch setup.worst {
        case .problem: return "Agent status: needs fixing"
        case .warning: return "Agent status: works, with warnings"
        default: return setup.checks.isEmpty ? "Agent status" : "Agent status: set up"
        }
    }

    private func settingRow<Control: View>(_ title: String, _ detail: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Tellurion.font(.body, weight: .semibold)).foregroundColor(Tellurion.text)
                Text(detail).font(Tellurion.font(.caption, weight: .regular)).foregroundColor(Tellurion.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            control()
        }
        .padding(10)
        .tellurionPanel()
    }
}

/// Says where something that used to be on this page is now, and leads there. It is not a
/// switch and changes no setting.
struct SettingsMovedNote: View {
    let text: String
    let button: String
    let show: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "arrow.turn.down.right").font(.system(size: 10, weight: .medium)).foregroundColor(Tellurion.dim)
                .accessibilityHidden(true)
            Text(text).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(button, action: show).buttonStyle(.link).font(Tellurion.font(.caption))
        }
        .padding(.horizontal, 10)
    }
}

/// Everything / Agent essentials / Just the sidebar.
struct FeaturePresetPicker: View {
    @ObservedObject private var settings = TellurionSettings.shared

    var body: some View {
        HStack(spacing: 8) {
            ForEach(TellurionPreset.allCases) { preset in
                let selected = settings.preset == preset
                Button { settings.apply(preset) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(preset.title).font(Tellurion.font(.label, weight: .semibold))
                            .foregroundColor(selected ? Tellurion.gold : Tellurion.text)
                        Text(preset.detail).font(Tellurion.font(.caption, weight: .regular)).foregroundColor(Tellurion.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                    }
                    // As tall as the tallest of the three, so their edges line up.
                    .frame(maxWidth: .infinity, minHeight: 52, maxHeight: .infinity, alignment: .topLeading)
                    .padding(10)
                    .tellurionPanel(active: selected)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A switch per feature, with what it does and its shortcut.
struct FeatureToggleList: View {
    @ObservedObject private var settings = TellurionSettings.shared
    var features = TellurionFeature.allCases

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(features.enumerated()), id: \.element) { index, feature in
                if index > 0 { Rectangle().fill(Tellurion.line.opacity(0.6)).frame(height: 1) }
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text(feature.title).font(Tellurion.font(.body, weight: .semibold)).foregroundColor(Tellurion.text)
                            if let key = feature.shortcut {
                                Text("⌃⌘\(key)").font(Tellurion.mono(.caption)).foregroundColor(Tellurion.dim)
                            }
                        }
                        Text(feature.detail).font(Tellurion.font(.caption, weight: .regular)).foregroundColor(Tellurion.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    if let window = feature.settingsWindow, settings.isOn(feature) {
                        Button("Open…", action: window.open).accessibilityLabel("Open \(feature.title)")
                    }
                    Toggle("", isOn: Binding(get: { settings.isOn(feature) }, set: { settings.set(feature, on: $0) }))
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .accessibilityLabel(feature.title)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
        }
        .tellurionPanel()
    }
}

/// Takes Tellurion's hooks back out of the agents' configs and ~/.zshrc.
enum HookRemoval {
    static func confirm() {
        let alert = NSAlert()
        alert.messageText = "Remove Tellurion's agent hooks?"
        alert.informativeText = """
        This takes Tellurion's entries out of ~/.claude/settings.json, ~/.codex/hooks.json, the \
        other agents' hook files and ~/.zshrc (each is backed up first). Your other hooks stay. The sidebar will no longer show \
        what agents are doing until you set it up again.
        """
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        // Return cancels: removing isn't something to do by accident.
        alert.buttons.first?.keyEquivalent = ""
        alert.buttons.last?.keyEquivalent = "\r"
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try HookInstaller.disconnect(.claude)
            try HookInstaller.disconnect(.codex)
            for agent in MoreAgent.allCases where HookInstaller.hasAnyHook(agent) {
                try HookInstaller.disconnect(agent)
            }
            try HookInstaller.removeShellIntegration()
        } catch {
            SetupChecks.shared.fixError = error.localizedDescription
        }
        SetupChecks.shared.refresh()
    }
}
#endif
