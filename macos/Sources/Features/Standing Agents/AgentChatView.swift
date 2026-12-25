#if os(macOS)
import AppKit
import SwiftUI

/// A standing agent's chat as a page of the window: who it is, what was said, and where you
/// write to it. Nothing here opens or switches a tab.
struct AgentChatPage: View {
    @ObservedObject private var chats = AgentChats.shared
    @ObservedObject private var model = ScheduledTasks.shared

    var body: some View {
        if let task = model.tasks.first(where: { $0.id == chats.showing && $0.isAgent }) {
            AgentChatPane(task: task, chat: chats.chat(for: task))
                .id(task.id)
        } else {
            Text("Pick an agent in the sidebar to chat with it.")
                .font(Tellurion.font(.body)).foregroundColor(Tellurion.muted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct AgentChatPane: View {
    let task: ScheduledTask
    @ObservedObject var chat: AgentChat
    @State private var draft = ""
    /// Files and folders that go with the next message.
    @State private var attached: [URL] = []
    @FocusState private var writing: Bool
    @AppStorage("ExtremeAgentChatPanel") private var panel = true
    /// What an empty chat offers to say first. Read from the agent's files when the chat
    /// is shown and when it empties, not each time a key is pressed.
    @State private var starters: [String] = []

    private static let column: CGFloat = 760
    private static let bottom = "bottom"

    /// The narrowest page the panel still fits beside the chat in.
    private static let roomForPanel: CGFloat = 780

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                conversation
                if panel && geometry.size.width >= Self.roomForPanel {
                    Rectangle().fill(Tellurion.line).frame(width: 1)
                    AgentChatPanel(task: task, chat: chat)
                }
            }
        }
        .background(Tellurion.ink)
        .onAppear {
            writing = true
            chat.read()
            draft = chat.draft
            attached = chat.draftFiles
            loadStarters()
            // A box that takes the keys with text in it selects all of it, and the next key
            // would replace what was kept: put the insertion point at its end instead.
            let kept = chat.draft
            guard !kept.isEmpty else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                for case let editor as NSTextView in NSApp.windows.compactMap(\.firstResponder) where editor.string == kept {
                    editor.setSelectedRange(NSRange(location: (kept as NSString).length, length: 0))
                }
            }
        }
        .onChange(of: draft) { chat.draft = $0 }
        .onDisappear { chat.keepDraft() }
        .onChange(of: attached) { chat.draftFiles = $0 }
        .onChange(of: chat.messages.isEmpty) { _ in loadStarters() }
        // Escape stops the turn, as it does in the agent's own terminal.
        .onExitCommand { if chat.busy { chat.stop() } }
    }

    private var conversation: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Tellurion.line).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if chat.messages.isEmpty && !chat.busy { empty }
                        ForEach(chat.messages) { message in
                            AgentChatRow(message: message, task: task,
                                         retry: AgentChat.canRetry(chat.messages, busy: chat.busy) && message.id == chat.messages.last?.id
                                            ? { chat.retry(to: task) } : nil)
                        }
                        if let turn = chat.turn { AgentChatLiveRow(turn: turn, task: task, started: chat.started, asking: !chat.asking.isEmpty) }
                        if let ask = chat.asking.first {
                            AgentAskCard(ask: ask, name: task.name, more: chat.asking.count - 1) { chat.answer(ask, $0) }.id(ask.id)
                        }
                        if let queued = chat.queued {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Spacer(minLength: 60)
                                VStack(alignment: .trailing, spacing: 3) {
                                    Text(queued).font(Tellurion.font(.body, weight: .regular)).foregroundColor(Tellurion.muted)
                                        .padding(.horizontal, 12).padding(.vertical, 8)
                                        .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous)
                                            .strokeBorder(Tellurion.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                                    HStack(spacing: 8) {
                                        Text(chat.busy ? "Goes when \(task.name) has answered" : "Not sent").foregroundColor(Tellurion.dim)
                                        if !chat.busy {
                                            Button("Send Now") {
                                                chat.sendQueued(to: task)
                                            }
                                            .buttonStyle(.plain).foregroundColor(Tellurion.gold)
                                        }
                                        Button("Drop") { chat.unqueue() }.buttonStyle(.plain).foregroundColor(Tellurion.muted)
                                    }
                                    .font(Tellurion.font(.caption))
                                }
                            }
                        }
                        Color.clear.frame(height: 1).id(Self.bottom)
                    }
                    .frame(maxWidth: Self.column, alignment: .leading)
                    .padding(.horizontal, 22).padding(.vertical, 18)
                    .frame(maxWidth: .infinity)
                }
                .onAppear { proxy.scrollTo(Self.bottom, anchor: .bottom) }
                .onChange(of: chat.messages.count) { _ in proxy.scrollTo(Self.bottom, anchor: .bottom) }
                .onChange(of: chat.turn) { _ in proxy.scrollTo(Self.bottom, anchor: .bottom) }
                .onChange(of: chat.asking) { _ in proxy.scrollTo(Self.bottom, anchor: .bottom) }
            }
            composer
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            AgentCharacterView(character: task.look, pixel: 2)
            VStack(alignment: .leading, spacing: 1) {
                Text(task.name).font(Tellurion.font(.body, weight: .semibold)).foregroundColor(Tellurion.text).lineLimit(1)
                let purpose = task.purpose.trimmingCharacters(in: .whitespacesAndNewlines)
                Text(purpose.isEmpty ? "Runs on \(engine)" : purpose)
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).lineLimit(1)
            }
            Spacer(minLength: 8)
            Menu {
                Button("New Chat") { chat.clear() }.disabled(chat.busy || chat.messages.isEmpty)
                if StartableAgent.named(task.agent) != nil {
                    Button("Chat in a Terminal Tab") { ScheduledTasks.shared.chat(task.id, inTab: true) }
                }
                Divider()
                Button("\(task.name)'s Page") { StandingAgentsWindow.show(folder: nil, agent: task.id) }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold)).foregroundColor(Tellurion.muted)
                    .frame(width: 26, height: 22).contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("New chat, a terminal chat, and the agent's page")
            .accessibilityLabel("More")
            Button { panel.toggle() } label: {
                Image(systemName: "sidebar.right").font(.system(size: 12)).foregroundColor(panel ? Tellurion.text : Tellurion.muted)
                    .frame(width: 26, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(panel ? "Hide what \(task.name) is doing, its memory and its files" : "Show what \(task.name) is doing, its memory and its files")
            .accessibilityLabel(panel ? "Hide the side panel" : "Show the side panel")
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
    }

    private var engine: String { AgentChatEngine(rawValue: task.agent)?.title ?? task.agent }

    private func loadStarters() {
        guard chat.messages.isEmpty else { return }
        starters = AgentChat.starters(for: task, purpose: StandingAgents.purpose(of: task),
                                      remembers: !StandingAgentCare.notes(in: StandingAgents.memory(of: task)).isEmpty)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Say something to \(task.name).").font(Tellurion.font(.heading, weight: .semibold)).foregroundColor(Tellurion.text)
            Text("It answers here, on your \(engine). What it does along the way is listed with each answer, and it keeps notes for next time.")
                .font(Tellurion.font(.body, weight: .regular)).foregroundColor(Tellurion.muted)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(starters, id: \.self) { starter in
                    Button { chat.send(starter, to: task) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold)).foregroundColor(Tellurion.gold)
                            Text(starter).font(Tellurion.font(.label, weight: .regular)).foregroundColor(Tellurion.text)
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.raised))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Send this to \(task.name)")
                }
            }
            .padding(.top, 10)
        }
        .padding(.top, 24)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let problem = chat.problem {
                Text(problem).font(Tellurion.font(.caption)).foregroundColor(Tellurion.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 8) {
                if !attached.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(attached, id: \.self) { file in
                            HStack(spacing: 4) {
                                Image(systemName: file.hasDirectoryPath ? "folder" : "doc").font(.system(size: 9))
                                Text(verbatim: file.lastPathComponent).lineLimit(1)
                                Button { attached.removeAll { $0 == file } } label: {
                                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                                }
                                .buttonStyle(.plain).accessibilityLabel("Remove \(file.lastPathComponent)")
                            }
                            .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                            .padding(.horizontal, 7).frame(height: 20)
                            .background(Capsule().fill(Tellurion.raised))
                            .help(file.path)
                        }
                    }
                }
                TextField("Ask \(task.name) anything", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(Tellurion.font(.body, weight: .regular))
                    .foregroundColor(Tellurion.text)
                    .lineLimit(1...8)
                    .focused($writing)
                    .onSubmit(send)
                    .accessibilityLabel("Message to \(task.name)")
                HStack(spacing: 10) {
                    Button(action: attach) {
                        Image(systemName: "paperclip").font(.system(size: 11)).foregroundColor(Tellurion.muted)
                            .frame(width: 18, height: 18).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(attached.count >= AgentChatTurn.mostFiles)
                    .help("Attach files or folders: \(task.name) is told where they are and may read them.")
                    .accessibilityLabel("Attach files")
                    Menu {
                        ForEach(AgentChatEngine.Access.allCases) { access in
                            Button {
                                chat.access = access
                            } label: {
                                Text(chat.access == access ? "✓ \(access.title)" : access.title)
                                Text(AgentChatEngine(rawValue: task.agent)?.detail(access) ?? access.detail)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: chat.access == .full ? "shield.slash" : "shield").font(.system(size: 10))
                            Text(chat.access.title)
                        }
                        .font(Tellurion.font(.caption))
                        .foregroundColor(chat.access == .full ? Tellurion.warn : Tellurion.muted)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help(AgentChatEngine(rawValue: task.agent)?.detail(chat.access) ?? chat.access.detail)
                    let own = AgentChatEngine(rawValue: task.agent)?.models ?? []
                    let models = own.isEmpty ? chat.offered.map { (id: $0.id, title: $0.title) } : own
                    if models.isEmpty {
                        Text(engine).font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim)
                    } else {
                        Menu {
                            Button(chat.model == nil ? "✓ \(engine)'s own choice" : "\(engine)'s own choice") { chat.model = nil }
                            Divider()
                            ForEach(models, id: \.id) { model in
                                Button(chat.model == model.id ? "✓ \(model.title)" : model.title) { chat.model = model.id }
                            }
                        } label: {
                            Text(models.first { $0.id == chat.model }.map { "\(engine) · \($0.title)" } ?? engine)
                                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                        }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .help("The model \(task.name) answers with in its chats. It takes effect with your next message.")
                    }
                    if chat.dollars >= 0.005 {
                        Text(String(format: "$%.2f so far", chat.dollars)).font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim)
                            .help("What this chat has used, at API prices")
                    }
                    Spacer(minLength: 4)
                    if chat.busy {
                        Button("Stop") { chat.stop() }.buttonStyle(TellurionButtonStyle())
                            .keyboardShortcut(".", modifiers: .command)
                            .help("Stops this turn (Escape). Return sends what you write as your next message when it has answered.")
                    } else {
                        Button("Send", action: send).buttonStyle(TellurionButtonStyle(prominent: true))
                            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attached.isEmpty)
                    }
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.panel))
            .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous)
                .stroke(writing ? Tellurion.lineStrong : Tellurion.line, lineWidth: 1))
        }
        .frame(maxWidth: Self.column)
        .padding(.horizontal, 22).padding(.bottom, 16).padding(.top, 6)
        .frame(maxWidth: .infinity)
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !attached.isEmpty else { return }
        if chat.busy {
            // It is working: what you wrote goes when it has answered.
            chat.queue(AgentChatTurn.message(text, files: attached), files: attached)
            clearDraft()
            return
        }
        let files = attached
        clearDraft()
        chat.send(text, to: task, files: files)
    }

    /// Empties the message box, and the chat's copy of it at once: the chat is saved as the
    /// message goes, before the box's change reaches it.
    private func clearDraft() {
        draft = ""
        attached = []
        chat.draft = ""
        chat.draftFiles = []
    }

    private func attach() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Attach"
        guard panel.runModal() == .OK else { return }
        add(panel.urls)
    }

    private func add(_ files: [URL]) {
        for file in files where !attached.contains(file) && attached.count < AgentChatTurn.mostFiles { attached.append(file) }
    }
}

/// One message: yours on the right, the agent's with what it did above what it said.
private struct AgentChatRow: View {
    let message: AgentChatMessage
    let task: ScheduledTask
    /// Asks again what the last message asked, when this reply stopped short.
    var retry: (() -> Void)?
    @State private var copied = false

    var body: some View {
        if message.role == .you {
            HStack {
                Spacer(minLength: 60)
                Text(message.text)
                    .font(Tellurion.font(.body, weight: .regular)).foregroundColor(Tellurion.text)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.raised))
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                AgentChatWorkLine(work: message.work, seconds: message.seconds, task: task, running: false)
                if !message.text.isEmpty { AgentChatText(text: message.text).equatable() }
                ForEach(message.noted, id: \.self) { note in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "bookmark").font(.system(size: 9)).foregroundColor(Tellurion.gold)
                        Text("Noted: \(note)").font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let id = message.proposal, let when = message.proposed {
                    AgentChatProposalCard(id: id, when: when, task: task)
                }
                if let problem = message.problem {
                    Text(problem).font(Tellurion.font(.caption)).foregroundColor(Tellurion.warn)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                HStack(spacing: 12) {
                    if !message.text.isEmpty {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(message.text, forType: .string)
                            copied = true
                        } label: {
                            Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        }
                        .help("Copy this reply as Markdown")
                    }
                    if let retry {
                        Button(action: retry) { Label("Try Again", systemImage: "arrow.clockwise") }
                            .help("Asks \(task.name) the same thing again, in place of this reply")
                    }
                }
                .buttonStyle(.plain).labelStyle(.titleAndIcon)
                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim)
            }
        }
    }
}

/// The automation a reply proposed: a card with the exact prompt until the user approves or
/// dismisses it, and one quiet line after that.
private struct AgentChatProposalCard: View {
    let id: UUID
    let when: String
    let task: ScheduledTask
    @ObservedObject private var model = ScheduledTasks.shared

    var body: some View {
        if let proposal = model.proposals[task.id], proposal.id == id {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("Needs you").font(Tellurion.font(.caption, weight: .semibold)).foregroundColor(Tellurion.gold)
                    Text("\(task.name) proposes an automation: \(when.lowercased())")
                        .font(Tellurion.font(.label, weight: .medium)).foregroundColor(Tellurion.text)
                }
                Text(verbatim: proposal.prompt).font(Tellurion.font(.label, weight: .regular)).foregroundColor(Tellurion.text.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Text(task.folder.isEmpty
                     ? "This is what it would be told each time. It needs a project to work in first, which you choose on its page."
                     : task.hasAutomation
                        ? "This is what it would be told each time, in \(task.project). It replaces the automation it has now."
                        : "This is what it would be told each time, in \(task.project). Nothing is scheduled until you approve.")
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if task.folder.isEmpty {
                        Button("Choose a Project…") { StandingAgentsWindow.show(folder: nil, agent: task.id) }
                            .buttonStyle(TellurionButtonStyle(prominent: true))
                    } else {
                        Button("Approve") {
                            // Anything that keeps it from being saved as it is goes to its page.
                            if model.approveProposal(of: task.id) != nil { StandingAgentsWindow.show(folder: nil, agent: task.id) }
                        }
                        .buttonStyle(TellurionButtonStyle(prominent: true))
                    }
                    Button("Not Now") { model.dismissProposal(of: task.id) }.buttonStyle(TellurionButtonStyle())
                }
            }
            .padding(12)
            .frame(maxWidth: 560, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card).fill(Tellurion.gold.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card).stroke(Tellurion.gold.opacity(0.35), lineWidth: 1))
            .accessibilityElement(children: .contain)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "clock").font(.system(size: 9)).foregroundColor(Tellurion.muted)
                Text("Proposed an automation: \(when.lowercased())").font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
            }
        }
    }
}

/// What the agent wants to do and may not without you: the exact command or change, and
/// your answer. It waits as long as it takes.
struct AgentAskCard: View {
    let ask: ProtocolAsk
    let name: String
    let more: Int
    let answer: (ProtocolAsk.Answer) -> Void
    @State private var tall: CGFloat?

    private static let tallest: CGFloat = 220

    /// The height before it has been measured.
    private static func guess(_ detail: String) -> CGFloat {
        CGFloat(detail.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { $0 + 1 + $1.count / 72 }) * 15 + 18
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("Needs you").font(Tellurion.font(.caption, weight: .semibold)).foregroundColor(Tellurion.gold)
                Text("\(name) wants to: \(ask.title)").font(Tellurion.font(.label, weight: .medium)).foregroundColor(Tellurion.text)
                    .fixedSize(horizontal: false, vertical: true)
                if more > 0 { Text("\(more) more after this").font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted) }
            }
            if let detail = ask.detail {
                ScrollView {
                    Text(verbatim: detail).font(Tellurion.mono(.label)).foregroundColor(Tellurion.text).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(9)
                        .background(GeometryReader { box in
                            Color.clear.onAppear { tall = box.size.height }.onChange(of: box.size.height) { tall = $0 }
                        })
                }
                .frame(height: min(tall ?? Self.guess(detail), Self.tallest))
                .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).fill(Tellurion.ink))
            }
            // What doesn't fit is said, so nobody allows a command whose end they never saw.
            if let detail = ask.detail, (tall ?? Self.guess(detail)) > Self.tallest {
                Text("There is more: \(detail.split(separator: "\n", omittingEmptySubsequences: false).count) lines in all. Scroll to read the rest.")
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.gold)
            }
            HStack(spacing: 8) {
                if ask.allow != nil {
                    Button("Allow Once") { answer(.once) }.buttonStyle(TellurionButtonStyle(prominent: true))
                    Button("Allow Until It Answers") { answer(.restOfTurn) }.buttonStyle(TellurionButtonStyle())
                        .help("Allows this and everything else it asks until this answer is done. The next message asks again.")
                }
                Button("Don't Allow") { answer(.no) }.buttonStyle(TellurionButtonStyle())
            }
        }
        .padding(12)
        .frame(maxWidth: 620, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card).fill(Tellurion.gold.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card).stroke(Tellurion.gold.opacity(0.35), lineWidth: 1))
        .accessibilityElement(children: .contain)
    }
}

/// The turn under way.
private struct AgentChatLiveRow: View {
    let turn: AgentChatTurn
    let task: ScheduledTask
    let started: Date?
    var asking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            AgentChatWorkLine(work: turn.work, seconds: nil, task: task, running: true, waiting: asking)
            let text = AgentChatTurn.shown(turn.text)
            if !text.isEmpty { AgentChatText(text: text, live: true).equatable() }
            if silent {
                Text("Nothing from \(StandingAgents.program(task.agent)) for a minute. If its model runs on this Mac or another, check that it's there. Stop ends the wait.")
                    .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        // Some programs try a model that isn't there again and again, and never say so.
        .task(id: waits) {
            silent = false
            guard waits, (try? await Task.sleep(nanoseconds: 60_000_000_000)) != nil else { return }
            silent = true
        }
    }

    @State private var silent = false
    private var waits: Bool { !asking && turn.work.isEmpty && turn.text.isEmpty }
}

/// The agent's face and how long it worked; a click lists what it did.
private struct AgentChatWorkLine: View {
    let work: [AgentChatWork]
    let seconds: Double?
    let task: ScheduledTask
    let running: Bool
    /// It has asked you something, and does nothing until you answer.
    var waiting = false
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { if !work.isEmpty { open.toggle() } } label: {
                HStack(spacing: 7) {
                    AgentCharacterView(character: task.look, pixel: 1.5)
                    Text(waiting ? "Waiting for you" : title).font(Tellurion.font(.label)).foregroundColor(running ? Tellurion.core : Tellurion.muted).lineLimit(1)
                    if !work.isEmpty {
                        Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 8, weight: .semibold))
                            .foregroundColor(Tellurion.dim)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(waiting ? "Waiting for you" : title)
            .accessibilityHint(work.isEmpty ? "" : "Lists what it did")
            if open {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(work) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: item.failed ? "xmark" : "checkmark").font(.system(size: 8, weight: .semibold))
                                .foregroundColor(item.failed ? Tellurion.warn : Tellurion.dim)
                            Text(item.text).font(Tellurion.mono(.caption)).foregroundColor(Tellurion.muted)
                                .lineLimit(2).textSelection(.enabled)
                        }
                    }
                }
                .padding(.leading, 25)
            }
        }
    }

    private var title: String {
        if running {
            return work.last.map { "Working · \($0.text)" } ?? "Thinking"
        }
        var parts = [task.name]
        if let seconds, seconds >= 1 { parts.append("worked for \(Self.length(seconds))") }
        if !work.isEmpty {
            let failed = work.filter(\.failed).count
            parts.append("\(work.count) step\(work.count == 1 ? "" : "s")" + (failed > 0 ? ", \(failed) failed" : ""))
        }
        return parts.joined(separator: " · ")
    }

    static func length(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded())
        return whole < 60 ? "\(whole)s" : "\(whole / 60)m \(whole % 60)s"
    }
}

/// What the agent wrote, as Markdown: paragraphs, headings, lists and code. It is laid out
/// again only when the text changes, and a finished reply's layout is kept for when it
/// scrolls back into view.
struct AgentChatText: View, Equatable {
    let text: String
    /// Still being written: its layout isn't worth keeping.
    var live = false

    static func == (lhs: AgentChatText, rhs: AgentChatText) -> Bool { lhs.text == rhs.text }

    private final class Parsed {
        let blocks: [Block]
        init(_ blocks: [Block]) { self.blocks = blocks }
    }

    private static let parsed: NSCache<NSString, Parsed> = {
        let cache = NSCache<NSString, Parsed>()
        cache.totalCostLimit = 4_000_000
        return cache
    }()

    private var blocks: [Block] {
        if live { return Self.blocks(of: text) }
        if let kept = Self.parsed.object(forKey: text as NSString) { return kept.blocks }
        let blocks = Self.blocks(of: text)
        Self.parsed.setObject(Parsed(blocks), forKey: text as NSString, cost: text.utf8.count)
        return blocks
    }

    /// Whether a link in a reply is opened when clicked: only a web page or an email
    /// address. A link to a file or to another app's own scheme, which the agent or a page
    /// it read could have written to run something, does nothing.
    static func mayOpen(_ url: URL) -> Bool {
        ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "")
    }

    enum Block: Equatable {
        case paragraph(String), heading(String, Int), item(String, String), code(String), rule
        /// Rows of cells, the heading row first; and a quoted passage.
        case table([[String]]), quote(String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .paragraph(let text):
                    Self.inline(text).font(Tellurion.font(.body, weight: .regular)).foregroundColor(Tellurion.text)
                        .lineSpacing(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                case .heading(let text, let level):
                    Self.inline(text).font(Tellurion.font(level <= 1 ? .title : level == 2 ? .heading : .body, weight: .semibold))
                        .foregroundColor(Tellurion.text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        .padding(.top, 2)
                case .item(let mark, let text):
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(mark).font(Tellurion.font(.body, weight: .regular)).foregroundColor(Tellurion.muted)
                            .frame(minWidth: 12, alignment: .trailing)
                        Self.inline(text).font(Tellurion.font(.body, weight: .regular)).foregroundColor(Tellurion.text)
                            .lineSpacing(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                case .code(let code):
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(code).font(Tellurion.mono(.label)).foregroundColor(Tellurion.text).textSelection(.enabled)
                            .padding(10)
                    }
                    .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).fill(Tellurion.panel))
                    .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).stroke(Tellurion.line, lineWidth: 1))
                case .rule:
                    Rectangle().fill(Tellurion.line).frame(height: 1)
                case .quote(let text):
                    Self.inline(text).font(Tellurion.font(.body, weight: .regular)).foregroundColor(Tellurion.text.opacity(0.8))
                        .lineSpacing(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        .padding(.leading, 10)
                        .overlay(alignment: .leading) { Rectangle().fill(Tellurion.lineStrong).frame(width: 2) }
                case .table(let rows):
                    ScrollView(.horizontal, showsIndicators: false) {
                        Grid(alignment: .topLeading, horizontalSpacing: 18, verticalSpacing: 6) {
                            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                                GridRow {
                                    ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                        Self.inline(cell).font(Tellurion.font(.label, weight: index == 0 ? .semibold : .regular))
                                            .foregroundColor(index == 0 ? Tellurion.muted : Tellurion.text)
                                            .frame(maxWidth: 320, alignment: .leading)
                                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                                    }
                                }
                                if index == 0 { Rectangle().fill(Tellurion.line).frame(height: 1) }
                            }
                        }
                        .padding(10)
                    }
                    .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).stroke(Tellurion.line, lineWidth: 1))
                }
            }
        }
        .environment(\.openURL, OpenURLAction { Self.mayOpen($0) ? .systemAction : .discarded })
    }

    /// Bold, italics, code and links inside a line; anything it can't read is shown as it is.
    static func inline(_ text: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard let attributed = try? AttributedString(markdown: text, options: options) else { return Text(text) }
        return Text(attributed)
    }

    static func blocks(of text: String) -> [Block] {
        var blocks: [Block] = []
        var paragraph: [String] = []
        var code: [String]?
        var table: [[String]] = []
        var quote: [String] = []
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            if !table.isEmpty { blocks.append(.table(table)) }
            if !quote.isEmpty { blocks.append(.quote(quote.joined(separator: "\n"))) }
            paragraph = []
            table = []
            quote = []
        }
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if let lines = code {
                    blocks.append(.code(lines.joined(separator: "\n")))
                    code = nil
                } else {
                    flush()
                    code = []
                }
                continue
            }
            if code != nil { code?.append(line); continue }
            if trimmed.isEmpty { flush(); continue }
            // A table: lines that begin with a bar. The line of dashes under the heading isn't a row.
            if trimmed.hasPrefix("|"), trimmed.count > 1 {
                if table.isEmpty { flush() }
                var cells = trimmed.dropFirst().split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                if trimmed.hasSuffix("|") { cells.removeLast() }
                let dashes = !cells.isEmpty && cells.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0 == "-" || $0 == ":" } }
                if !dashes { table.append(cells) }
                continue
            }
            if trimmed.hasPrefix(">") {
                if quote.isEmpty { flush() }
                quote.append(trimmed.dropFirst().trimmingCharacters(in: .whitespaces))
                continue
            }
            if !table.isEmpty || !quote.isEmpty { flush() }
            if trimmed == "---" || trimmed == "***" { flush(); blocks.append(.rule); continue }
            let hashes = trimmed.prefix { $0 == "#" }.count
            if (1...6).contains(hashes), trimmed.dropFirst(hashes).hasPrefix(" ") {
                flush()
                blocks.append(.heading(String(trimmed.dropFirst(hashes + 1)), hashes))
                continue
            }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
                flush()
                blocks.append(.item("•", String(trimmed.dropFirst(2))))
                continue
            }
            let digits = trimmed.prefix { $0.isNumber }
            if !digits.isEmpty, digits.count <= 3, trimmed.dropFirst(digits.count).hasPrefix(". ") {
                flush()
                blocks.append(.item("\(digits).", String(trimmed.dropFirst(digits.count + 2))))
                continue
            }
            paragraph.append(trimmed)
        }
        // A fence left open while the reply is still being written.
        if let lines = code { blocks.append(.code(lines.joined(separator: "\n"))) }
        flush()
        return blocks
    }
}
#endif
