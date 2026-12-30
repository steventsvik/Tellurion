#if os(macOS)
import AppKit
import SwiftUI

/// The New Engagement form: the one way an engagement starts.
struct DecepticonNewEngagement: View {
    @ObservedObject var model: DecepticonWorkspace

    var body: some View {
        // Running services are not in the way of the button: pressing it asks about them.
        let problems = model.launchProblems(stoppingServices: true)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("New Engagement")
                    .font(Tellurion.font(.large, weight: .semibold))
                    .foregroundColor(Tellurion.text)
                group("Target") {
                    field("Name", "payments-lab", text: $model.form.name)
                    field("Target", "https://staging.example.com", text: $model.form.target)
                    field("Also in scope", "Hosts, addresses or ranges, separated by commas", text: $model.form.alsoInScope)
                    field("Out of scope", "Hosts, addresses or ranges it must not touch", text: $model.form.outOfScope)
                    field("Goal", "What the engagement is for", text: $model.form.goal)
                    note("Network targets only: web addresses, hosts, addresses and ranges.")
                }
                group("What you authorize") {
                    if model.form.targets.isEmpty {
                        note("Nothing yet: give a target above.")
                    } else {
                        scopeList("In scope", model.form.targets)
                        scopeList("Out of scope", model.form.exclusions.isEmpty ? ["Nothing listed"] : model.form.exclusions)
                    }
                    note("This list, entry for entry, is the scope Tellurion writes into the engagement's folder before anything starts, and Decepticon refuses what is outside it. A web address counts as its host, on every port; a host is that host and not its subdomains. Decepticon also looks a host up in public certificate records, which adds nothing to this list. The scope can't be changed afterwards.")
                }
                group("Limits") {
                    HStack(spacing: 18) {
                        number("Spending cap for this engagement (USD)", value: $model.form.cap)
                        number("Cap per agent (USD)", value: $model.form.perAgentCap)
                        number("Time limit (hours)", value: $model.form.hours)
                    }
                    note("Decepticon warns at 70% of the cap and stops at it. Its own count may be lower than the real cost.")
                    note(DecepticonLaunch.capNote)
                    note("The time limit counts from Launch, starting the services included, and is written into the scope: when it is up Decepticon refuses every further action for this engagement, with Tellurion closed too, and Tellurion stops the run if it is open. To go on after that, make a new engagement.")
                    Toggle("Ask me before high-impact actions", isOn: Binding(get: { model.form.askBefore }, set: setAskBefore))
                        .font(Tellurion.font(.label))
                        .foregroundColor(Tellurion.text)
                    note(DecepticonLaunch.approvalNote)
                    Toggle("Send usage data to Decepticon's makers", isOn: $model.form.telemetry)
                        .font(Tellurion.font(.label))
                        .foregroundColor(Tellurion.text)
                }
                Toggle(DecepticonLaunch.authorizationBox, isOn: $model.form.authorized)
                    .font(Tellurion.font(.label, weight: .semibold))
                    .foregroundColor(Tellurion.text)
                if let problem = problems.first {
                    Text(problem).font(Tellurion.font(.label)).foregroundColor(Tellurion.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    Button("Launch") { launch() }
                        .buttonStyle(TellurionButtonStyle(prominent: true))
                        .disabled(!problems.isEmpty || model.launchStep != nil)
                    if let step = model.launchStep {
                        ProgressView().controlSize(.small)
                        Text(step).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        if model.downloading {
                            Button("Stop Download") { model.stopDownload() }
                                .buttonStyle(TellurionButtonStyle())
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
        }
    }

    /// Services that run may be in use, from the console for one: a launch stops them only
    /// after the user said so. Cancel is the default answer.
    private func launch() {
        guard model.servicesInUse else { return model.launch() }
        let alert = NSAlert()
        alert.messageText = "Stop Decepticon's services to start this engagement?"
        alert.informativeText = "They are running, perhaps for another engagement. They start again with this engagement's limits; whatever is running in them now stops."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Stop and Launch")
        if alert.runModal() == .alertSecondButtonReturn { model.launch(stoppingServices: true) }
    }

    /// Switching approval off asks first; Keep Asking is the default answer.
    private func setAskBefore(_ on: Bool) {
        guard !on else { return model.form.setAskBefore(true) }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Run without asking?"
        alert.informativeText = DecepticonLaunch.approvalOffQuestion
        alert.addButton(withTitle: "Keep Asking")
        alert.addButton(withTitle: "Turn Off")
        if alert.runModal() == .alertSecondButtonReturn { model.form.setAskBefore(false, confirmed: true) }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            TellurionSectionLabel(title)
            content()
        }
        .padding(14)
        .tellurionPanel()
    }

    private func field(_ title: String, _ prompt: String, text: Binding<String>) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                .frame(width: 96, alignment: .leading)
            TextField(prompt, text: text)
                .textFieldStyle(.roundedBorder)
                .font(Tellurion.font(.label))
        }
    }

    private func number(_ title: String, value: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
            TextField("", value: value, format: .number)
                .textFieldStyle(.roundedBorder)
                .frame(width: 90)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func scopeList(_ title: String, _ items: [String]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                .frame(width: 96, alignment: .leading)
            Text(items.joined(separator: "\n")).font(Tellurion.mono(.caption)).foregroundColor(Tellurion.text)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }
}

/// Before a saved engagement is opened or continued: its scope as Decepticon enforces it,
/// and the same box as on the form, unticked every time.
struct DecepticonOpenSheet: View {
    let opening: DecepticonWorkspace.Opening
    @ObservedObject var model: DecepticonWorkspace
    @State private var authorized = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(opening.continuing ? "Continue “\(opening.name)”?" : "Open “\(opening.name)”?")
                .font(Tellurion.font(.heading, weight: .semibold))
                .foregroundColor(Tellurion.text)
            if let scope = opening.scope {
                list("In scope", DecepticonScope.shown(scope.targets, ignored: scope.ignoredTargets))
                list("Out of scope", scope.exclusions.isEmpty && scope.ignoredExclusions.isEmpty ? ["Nothing listed"]
                    : DecepticonScope.shown(scope.exclusions, ignored: scope.ignoredExclusions))
                if scope.hasIgnored {
                    Text(DecepticonScope.ignoredNote)
                        .font(Tellurion.font(.label)).foregroundColor(Tellurion.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !opening.lacking.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(opening.lacking, id: \.self) { line in
                            Text(line).font(Tellurion.font(.label)).foregroundColor(Tellurion.warn)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text("Decepticon's services are then restarted so they read this. Whatever is running in them stops.")
                            .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !scope.authorized() {
                    Text(DecepticonWorkspace.timeOver(opening.name))
                        .font(Tellurion.font(.label)).foregroundColor(Tellurion.warn)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    if let until = scope.until() {
                        Text("Its scope authorizes testing until \(until.formatted(date: .abbreviated, time: .shortened)). After that Decepticon refuses every action for it.")
                            .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text("Tellurion lists its approval requests and stops its run after \(DecepticonLaunch.defaultHours) hours, or when that time ends if it is sooner, if Tellurion is open then.")
                        .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Toggle(DecepticonLaunch.authorizationBox, isOn: $authorized)
                        .font(Tellurion.font(.label, weight: .semibold))
                        .foregroundColor(Tellurion.text)
                }
            } else {
                Text("This engagement has no scope file Tellurion can read (plan/roe.json), so it can't be opened from here. Make a new engagement.")
                    .font(Tellurion.font(.label))
                    .foregroundColor(Tellurion.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { model.opening = nil }
                    .keyboardShortcut(.cancelAction)
                if opening.scope?.authorized() == true {
                    Button(opening.continuing ? "Continue" : "Open") { model.open(opening, authorized: authorized) }
                        .buttonStyle(TellurionButtonStyle(prominent: true))
                        .disabled(!authorized)
                }
            }
        }
        .padding(20)
        .frame(width: 520)
        .background(Tellurion.panel)
    }

    private func list(_ title: String, _ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(Tellurion.font(.caption, weight: .semibold)).foregroundColor(Tellurion.muted)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        Text(item).font(Tellurion.mono(.caption)).foregroundColor(Tellurion.text)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 140)
        }
    }
}
#endif
