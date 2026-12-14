#if os(macOS)
import SwiftUI

/// A starting point for a new agent: what it is for, already written. Everything about it
/// can be changed before and after the agent is made.
enum AgentTemplate: String, CaseIterable, Identifiable {
    case reviewer, ciWatcher, triager, bugs, dependencies, security, releaseReady, releaseNotes, researcher

    var id: String { rawValue }

    var title: String {
        switch self {
        case .reviewer: return "Code reviewer"
        case .ciWatcher: return "CI watcher"
        case .triager: return "Issue triager"
        case .bugs: return "Bug investigator"
        case .dependencies: return "Dependency keeper"
        case .security: return "Security checker"
        case .releaseReady: return "Release checker"
        case .releaseNotes: return "Release notes writer"
        case .researcher: return "Researcher"
        }
    }

    /// Who it is and what it does, in the words the agent is given.
    var purpose: String {
        switch self {
        case .reviewer:
            return "Reviews open pull requests and recent changes for bugs and risky edits, says what needs a second look and why, and never merges anything itself."
        case .ciWatcher:
            return "Watches CI. When a run fails it finds the cause, hands a fix to a worker on its own branch, and tells me what broke and what it did."
        case .triager:
            return "Reads new issues, asks for what is missing, points out duplicates, and tells me which ones are worth doing first and why."
        case .bugs:
            return "Investigates bugs: reproduces the problem, finds where it comes from and since when, and tells me the cause and the smallest fix before changing anything."
        case .security:
            return "Checks the project for security problems: secrets in the code, risky dependencies and unsafe handling of input, and tells me what it found, how sure it is and how to fix it."
        case .releaseReady:
            return "Tells me whether the project is ready to release: what changed since the last release, what is failing or unfinished, and what should be fixed first."
        case .dependencies:
            return "Keeps dependencies current: checks what is out of date or has a security notice, updates in small steps on a branch, and runs the tests before telling me."
        case .releaseNotes:
            return "Writes release notes from what changed since the last release, for the people who use the product, in plain words."
        case .researcher:
            return "Looks things up before I decide: reads the code and the documentation, compares the options, and gives me a recommendation with what it checked."
        }
    }

    /// What it does first, the moment it is made: one small, real piece of its job.
    var first: String {
        switch self {
        case .reviewer: return "Look at the open pull requests and the changes of the last few days, and tell me the three things most worth a second look, and why."
        case .ciWatcher: return "Look at the last CI runs. Tell me which failed, what the cause of each looks like, and which one you would fix first."
        case .triager: return "Read the open issues. Tell me which are duplicates, which are missing what is needed to act on them, and the three worth doing first."
        case .bugs: return "Find the most recent bug report or failing test, try to reproduce it, and tell me where it comes from and the smallest fix."
        case .dependencies: return "List the dependencies that are out of date or have a security notice, and say which you would update first and what could break."
        case .security: return "Look through the project for secrets in the code, risky dependencies and unsafe handling of input, and tell me the three findings that matter most."
        case .releaseReady: return "Compare the project with its last release and tell me whether it is ready for the next one: what changed, what is failing, what is unfinished."
        case .releaseNotes: return "Draft release notes for what changed since the last release, in plain words for the people who use the product."
        case .researcher: return "Read this project's code and documentation and tell me, in a few lines, what it does, how it is built and what you would look into first."
        }
    }

    /// When it proposes to come back to that by itself, as an agent may ask for it
    /// (`AutomationProposal.trigger(from:)`), or nil for one that works when asked.
    var when: String? {
        switch self {
        case .reviewer, .triager: return "weekdays 09:00"
        case .ciWatcher: return "every 2"
        case .dependencies, .security: return "daily 08:00"
        case .releaseReady: return "weekdays 16:00"
        case .bugs, .releaseNotes, .researcher: return nil
        }
    }

    /// What picking it brings, besides the agent itself.
    var comesWith: String {
        guard let when, let trigger = AutomationProposal.trigger(from: when) else {
            return "No schedule: it works when you ask it."
        }
        return "A proposal to do it \(trigger.summary().lowercased()), which you approve or not."
    }

    /// The first message of its chat: the first piece of work and, with a schedule, the
    /// proposal to keep doing it.
    var opening: String {
        var text = first + " If you have no project to look at yet, ask me which folder to work in."
        if let when {
            text += " When you have shown me the result, propose coming back to it by yourself (\(when))."
        }
        return text
    }
}

/// The templates, on the agents' page: what each does first and what it comes with.
struct AgentTemplateGallery: View {
    let use: (AgentTemplate) -> Void
    @State private var picked: AgentTemplate?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TellurionSectionLabel("Start from a template")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 320), spacing: 8, alignment: .top)], alignment: .leading, spacing: 8) {
                ForEach(AgentTemplate.allCases) { template in
                    let shape = RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous)
                    Button { picked = picked == template ? nil : template } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(template.title).font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text)
                            Text(template.purpose).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                                .lineLimit(2).multilineTextAlignment(.leading)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, minHeight: 58, alignment: .topLeading)
                        .background(shape.fill(Tellurion.raised))
                        .overlay(shape.strokeBorder(picked == template ? Tellurion.gold.opacity(0.6) : Tellurion.line, lineWidth: 1))
                        .contentShape(shape)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(picked == template ? .isSelected : [])
                }
            }
            if let picked {
                VStack(alignment: .leading, spacing: 8) {
                    Text(picked.title).font(Tellurion.font(.body, weight: .semibold)).foregroundColor(Tellurion.text)
                    Text(picked.purpose).font(Tellurion.font(.label, weight: .regular)).foregroundColor(Tellurion.text.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                    detail("What it does first", picked.first)
                    detail("Comes with", picked.comesWith)
                    Button("Use Template") { use(picked) }.buttonStyle(TellurionButtonStyle(prominent: true))
                        .help("Opens the form with this filled in. Its first chat starts with the first piece of work.")
                        .padding(.top, 2)
                }
                .padding(12)
                .frame(maxWidth: 640, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.panel))
                .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).strokeBorder(Tellurion.line, lineWidth: 1))
            }
        }
    }

    private func detail(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(Tellurion.font(.caption, weight: .semibold)).foregroundColor(Tellurion.muted)
            Text(text).font(Tellurion.font(.label, weight: .regular)).foregroundColor(Tellurion.text.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One agent on the agents' page.
struct StandingAgentCard: View {
    let agent: ScheduledTask
    let status: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous)
        HStack(spacing: 12) {
            AgentCharacterView(character: agent.look, pixel: 3).opacity(agent.enabled || !agent.hasAutomation ? 1 : 0.45)
            VStack(alignment: .leading, spacing: 3) {
                Text(agent.name).font(Tellurion.font(.body, weight: .semibold)).foregroundColor(Tellurion.text)
                Text(agent.purpose).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).lineLimit(2)
                Text("\(agent.trigger.summary()) in \(agent.project)").font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim)
            }
            Spacer(minLength: 8)
            Text(status).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
        }
        .padding(12)
        .background(shape.fill(Tellurion.raised))
        .overlay(shape.strokeBorder(Tellurion.line, lineWidth: 1))
        .contentShape(shape)
    }
}
#endif
