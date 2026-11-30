#if os(macOS)
import AppKit
import SwiftUI

/// An orchestrator's controls, as a popover: which of your CLIs its brain runs, on which
/// model, and which agents it may start by itself.
struct OrchestratorControlsPanel: View {
    @ObservedObject var brain: OrchestratorBrain
    let controls: OrchestratorControls?
    let setEngine: (HeadlessAgent.Engine) -> Void
    let change: ((inout OrchestratorControls) -> Void) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            thinking
            Rectangle().fill(Tellurion.line).frame(height: 1)
            starting
        }
        .padding(14)
        .frame(width: 300, alignment: .leading)
    }

    // MARK: What it thinks with

    @ViewBuilder
    private var thinking: some View {
        title("Thinks with")
        if let engines = brain.engines, let engine = brain.engine {
            if engines.count > 1 {
                Picker("Thinks with", selection: Binding(get: { engine }, set: setEngine)) {
                    ForEach(engines) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            } else {
                Text(engine.title).font(Tellurion.font(12)).foregroundColor(Tellurion.text)
            }
            HStack(spacing: 8) {
                Text("Model").font(Tellurion.font(12)).foregroundColor(Tellurion.muted)
                Spacer(minLength: 4)
                modelMenu(engine)
            }
        } else {
            Text(brain.engines == nil ? "Looking for Claude Code and Codex…" : "Install Claude Code or Codex")
                .font(Tellurion.font(12)).foregroundColor(Tellurion.muted)
        }
    }

    private func modelMenu(_ engine: HeadlessAgent.Engine) -> some View {
        let chosen = controls?.model(for: engine)
        return Menu(OrchestratorModels.title(chosen, engine: engine, codex: brain.codexModels).capitalizedFirst) {
            ForEach(OrchestratorModels.options(for: engine, codex: brain.codexModels, chosen: chosen)) { option in
                Button {
                    change { $0.setModel(option.model, for: engine) }
                } label: {
                    if option.isOn { Label(option.title, systemImage: "checkmark") } else { Text(option.title) }
                }
            }
            Divider()
            Button("Other…") {
                OrchestratorModelPrompt.ask(engine: engine, current: chosen) { name in change { $0.setModel(name, for: engine) } }
            }
        }
        .fixedSize()
        .help("The model \(engine.title) runs for this orchestrator's own thinking")
    }

    // MARK: What it may start

    @ViewBuilder
    private var starting: some View {
        title("May start by itself")
        if brain.engines == nil {
            Text("Looking for agents…").font(Tellurion.font(12)).foregroundColor(Tellurion.muted)
        } else {
            let all = brain.installed.map(\.binary) + [OrchestratorControls.shell]
            VStack(alignment: .leading, spacing: 6) {
                ForEach(brain.installed) { agent in
                    row(agent.kind.displayName, detail: OrchestratorControls.maker(of: agent.kind), name: agent.binary, all: all)
                }
                row("Plain terminal", detail: nil, name: OrchestratorControls.shell, all: all)
            }
            Text("This is what the orchestrator may open on its own. You can still start anything yourself.")
                .font(Tellurion.font(11)).foregroundColor(Tellurion.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ name: String, detail: String?, name program: String, all: [String]) -> some View {
        Toggle(isOn: Binding(get: { controls?.mayStart(program) ?? true },
                             set: { allowed in change { $0.setMayStart(allowed, program, among: all) } })) {
            HStack(spacing: 6) {
                Text(name).font(Tellurion.font(12)).foregroundColor(Tellurion.text)
                if let detail { Text(detail).font(Tellurion.font(11)).foregroundColor(Tellurion.dim) }
            }
        }
        .toggleStyle(.checkbox)
    }

    private func title(_ text: String) -> some View {
        Text(text).font(Tellurion.font(11, weight: .semibold)).foregroundColor(Tellurion.muted)
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// Asks for a model by name, for one that isn't listed.
enum OrchestratorModelPrompt {
    static func ask(engine: HeadlessAgent.Engine, current: String?, done: @escaping (String?) -> Void) {
        let alert = NSAlert()
        alert.messageText = "Model"
        alert.informativeText = "The model's name, as \(engine.title) takes it after --model. Leave it empty for the usual one."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 250, height: 24))
        field.stringValue = current ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: "Set Model")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .alertFirstButtonReturn else { return }
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty { return done(nil) }
            guard OrchestratorControls.isModelName(name) else {
                NSSound.beep()
                return
            }
            done(name)
        }
        if let window = NSApp.keyWindow {
            alert.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(alert.runModal())
        }
    }
}

/// The same controls as menu items, for an orchestrator card's menu on a board.
enum OrchestratorControlsMenu {
    static func items(brain: OrchestratorBrain, controls: OrchestratorControls?,
                      change: @escaping ((inout OrchestratorControls) -> Void) -> Void) -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        if let engine = brain.engine {
            let chosen = controls?.model(for: engine)
            let model = NSMenuItem(title: "Model", action: nil, keyEquivalent: "")
            let menu = NSMenu()
            for option in OrchestratorModels.options(for: engine, codex: brain.codexModels, chosen: chosen) {
                let entry = ClosureMenuItem(option.title, image: nil) { change { $0.setModel(option.model, for: engine) } }
                entry.state = option.isOn ? .on : .off
                menu.addItem(entry)
            }
            menu.addItem(.separator())
            menu.addItem(ClosureMenuItem("Other…", image: nil) {
                OrchestratorModelPrompt.ask(engine: engine, current: chosen) { name in change { $0.setModel(name, for: engine) } }
            })
            model.submenu = menu
            items.append(model)
        }
        guard brain.engines != nil else { return items }
        let starts = NSMenuItem(title: "May Start by Itself", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        let all = brain.installed.map(\.binary) + [OrchestratorControls.shell]
        func add(_ title: String, _ program: String) {
            let allowed = controls?.mayStart(program) ?? true
            let entry = ClosureMenuItem(title, image: nil) { change { $0.setMayStart(!allowed, program, among: all) } }
            entry.state = allowed ? .on : .off
            menu.addItem(entry)
        }
        for agent in brain.installed {
            add(agent.kind.displayName + (OrchestratorControls.maker(of: agent.kind).map { " (\($0))" } ?? ""), agent.binary)
        }
        add("Plain Terminal", OrchestratorControls.shell)
        starts.submenu = menu
        items.append(starts)
        return items
    }
}
#endif
