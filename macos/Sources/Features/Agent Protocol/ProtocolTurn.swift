#if os(macOS)
import Foundation

/// A model a program offers for its chats.
struct AgentChatModel: Codable, Equatable, Identifiable {
    var id: String
    var title: String
}

/// One message to an agent that speaks the protocol, and everything until its answer is done.
struct ProtocolTurn {
    struct Ask {
        var text: String
        /// Who the agent is, for the first message of a conversation.
        var intro: String
        var session: String?
        var access: AgentChatEngine.Access
        var model: String?
        var folder: String
        /// Folders of what you attached, which it may read.
        var readable: [String] = []
        /// What the conversation had cost before this turn.
        var spent: Double = 0
    }

    /// What it's told and tells while it runs, on the thread it runs on.
    struct Events {
        var started: (ProtocolConnection) -> Void = { _ in }
        var progress: (AgentChatTurn) -> Void = { _ in }
        var models: ([AgentChatModel]) -> Void = { _ in }
        var asked: (ProtocolAsk) -> Void = { _ in }
    }

    static func run(_ agent: ProtocolAgent, tool: String, ask: Ask, events: Events) -> (turn: AgentChatTurn, error: String?) {
        guard FileManager.default.fileExists(atPath: ask.folder) else { return (AgentChatTurn(), "The agent's folder is gone.") }
        // A name that isn't a whole path would be looked for in the project.
        guard tool.hasPrefix("/") else { return (AgentChatTurn(), "\(agent.title) isn't installed.") }
        let connection: ProtocolConnection
        do {
            connection = try ProtocolConnection(tool: tool, arguments: agent.arguments, folder: ask.folder,
                                                environment: AgentChat.environment().merging(agent.environment(ask.access)) { $1 })
        } catch {
            return (AgentChatTurn(), "\(agent.title) couldn't be started: \(error.localizedDescription)")
        }
        defer { connection.end() }
        events.started(connection)
        let running = Running(agent: agent, ask: ask, events: events, connection: connection)
        do {
            try running.go()
            return (running.turn, nil)
        } catch let failure as ProtocolConnection.Failure where failure.code == ProtocolConnection.Failure.signIn {
            let how = agent.signIn.map { " Run `\($0)` in a terminal, then try again." } ?? ""
            return (running.turn, "\(agent.title) isn't signed in.\(how)")
        } catch {
            return (running.turn, "\(agent.title): \(error.localizedDescription)")
        }
    }

    private final class Running {
        let agent: ProtocolAgent
        let ask: Ask
        let events: Events
        let connection: ProtocolConnection
        var turn = AgentChatTurn()
        /// A conversation being picked up is told again first; none of that is new.
        private var listening = false
        private var shown = Date.distantPast
        private var options: [[String: Any]] = []

        init(agent: ProtocolAgent, ask: Ask, events: Events, connection: ProtocolConnection) {
            self.agent = agent
            self.ask = ask
            self.events = events
            self.connection = connection
        }

        func go() throws {
            connection.updated = { [unowned self] session, update in took(update, session) }
            connection.quiet = { [unowned self] in show() }
            connection.asked = { [unowned self] ask in
                if ask.isCovered(by: self.ask.access, folder: self.ask.folder, readable: self.ask.readable) {
                    connection.answer(ask.id, allow: true)
                } else {
                    // What it did up to here shows beside what it asks.
                    show()
                    events.asked(ask)
                }
            }
            let hello = try connection.call("initialize", [
                "protocolVersion": 1, "clientCapabilities": [String: Any](), "clientInfo": ["name": "tellurion", "title": "Tellurion", "version": "2"],
            ])
            guard (hello["protocolVersion"] as? NSNumber)?.intValue == 1 else {
                throw ProtocolConnection.Failure(message: "This version speaks a newer protocol than Tellurion does.")
            }
            let (session, fresh) = try open(hello["agentCapabilities"] as? [String: Any] ?? [:])
            turn.session = session
            connection.works(on: session)
            try choose(session)
            listening = true
            let text = fresh ? ask.intro + "\n\n" + ask.text : ask.text
            let done = try connection.call("session/prompt", ["sessionId": session, "prompt": [["type": "text", "text": text]]], limit: nil)
            turn.end(done["stopReason"] as? String, agent: agent.title, refused: connection.wasRefused)
        }

        /// Picks up the conversation, or starts one.
        private func open(_ can: [String: Any]) throws -> (session: String, fresh: Bool) {
            let place: [String: Any] = ["cwd": ask.folder, "mcpServers": [Any]()]
            let sessions = can["sessionCapabilities"] as? [String: Any] ?? [:]
            let method = sessions["resume"] is [String: Any] ? "session/resume" : can["loadSession"] as? Bool == true ? "session/load" : nil
            if let old = ask.session {
                if let method {
                    do {
                        setUp(try connection.call(method, place.merging(["sessionId": old]) { $1 }))
                        return (old, false)
                    } catch let failure as ProtocolConnection.Failure where failure.code != 0 && failure.code != ProtocolConnection.Failure.signIn {
                        turn.forgot = true
                    }
                } else {
                    turn.forgot = true
                }
            }
            let made = try connection.call("session/new", place)
            guard let id = made["sessionId"] as? String, AgentChatEngine.isSession(id) else {
                throw ProtocolConnection.Failure(message: "It didn't start a conversation.")
            }
            setUp(made)
            return (id, true)
        }

        private func setUp(_ reply: [String: Any]) {
            modes = ((reply["modes"] as? [String: Any])?["availableModes"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
            options = reply["configOptions"] as? [[String: Any]] ?? []
            let models = Self.models(in: options)
            if !models.isEmpty { events.models(models) }
        }

        private var modes: [String] = []

        static func models(in options: [[String: Any]]) -> [AgentChatModel] {
            guard let option = options.first(where: { $0["category"] as? String == "model" }) else { return [] }
            // Choices can come in groups.
            let choices = (option["options"] as? [[String: Any]] ?? []).flatMap { $0["options"] as? [[String: Any]] ?? [$0] }
            return choices.prefix(400).compactMap { choice in
                guard let id = choice["value"] as? String, !id.isEmpty, id.count < 200 else { return nil }
                return AgentChatModel(id: id, title: ScheduledGitHub.line(CheckOutput.clean(choice["name"] as? String ?? id), limit: 80))
            }
        }

        /// Its model, and the mode in which it asks. Being unable to make it ask ends the turn:
        /// the access you picked would mean nothing.
        private func choose(_ session: String) throws {
            if case .mode(let mode) = agent.asking, ask.access != .full {
                guard modes.contains(mode) else {
                    throw ProtocolConnection.Failure(message: "This version can't be made to ask first. Give it full access, or update it.")
                }
                _ = try connection.call("session/set_mode", ["sessionId": session, "modeId": mode])
            }
            guard let model = ask.model else { return }
            guard let option = options.first(where: { $0["category"] as? String == "model" }), let id = option["id"] as? String,
                  Self.models(in: options).contains(where: { $0.id == model }) else {
                throw ProtocolConnection.Failure(message: "It no longer offers \(model). Pick another model below.")
            }
            if option["currentValue"] as? String != model {
                _ = try connection.call("session/set_config_option", ["sessionId": session, "configId": id, "value": model])
            }
        }

        private func took(_ update: [String: Any], _ session: String) {
            guard listening, session == turn.session else { return }
            let before = turn.revision
            turn.take(update, call: (update["toolCallId"] as? String).flatMap { connection.calls[$0] } ?? [:], spent: ask.spent)
            guard turn.revision != before else { return }
            let next = shown.addingTimeInterval(AgentChatTurn.pause(size: turn.size))
            // What comes too soon after the last is shown a moment later, not when the agent
            // next says something: that can be minutes away.
            if next <= Date() { show() } else if connection.quietAt == nil { connection.quietAt = next }
        }

        private func show() {
            shown = Date()
            connection.quietAt = nil
            events.progress(turn)
        }
    }
}
#endif
