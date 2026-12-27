#if os(macOS)
import AppKit
import Combine
import GhosttyKit
import os

/// Lets a paired phone use this Mac's terminal: it lists the tabs with their agents' status,
/// mirrors a tab's screen live, and types into it.
///
/// Security, in layers:
/// - The device token is what protects it. Everything past pairing needs one: a socket
///   must send it first, within a few seconds, and is closed if it sends anything else.
///   Pairing takes a one-time code from the QR on the Mac, valid for 10 minutes. Tokens
///   are stored hashed and revocable.
/// - The server listens on 127.0.0.1 only. Phones reach it through `tailscale serve`, which
///   is private to the user's tailnet (never Funnel) and adds the caller's Tailscale login.
/// - The `tailscale serve` entry is there only while the server is: it's made when the server
///   starts and removed at quit, when phone access is turned off, and when the port can't be
///   had. Left behind, it would forward a phone (and the token it sends first) to whichever
///   program on this Mac took the port next.
/// - Requests must carry the Mac owner's Tailscale login, which turns away other people on
///   a shared tailnet. It doesn't stop a program on this Mac, which can connect to the port
///   directly and write that header itself; such a program still has no device token.
/// - It's off until the user turns it on, and shows who's connected.
final class PhoneServer: ObservableObject {
    static let shared = PhoneServer()

    static let enabledKey = "PhoneAccessEnabled"
    /// The local port `tailscale serve` forwards to.
    static let localPort: UInt16 = TestHooks.phonePort ?? 47_811
    /// Test copies can talk to it from this Mac without Tailscale (TELLURION_PHONE_DEV=1).
    /// Always false in a release: the switch only exists in builds with the test hooks.
    static let devMode = TestHooks.phoneDev

    @Published private(set) var running = false
    /// The HTTPS port `tailscale serve` uses for it, once set up.
    @Published private(set) var servePort: Int?
    @Published private(set) var error: String?
    /// Phones connected right now, by device id.
    @Published private(set) var connected: [String: Int] = [:]

    private var http: PhoneHTTPServer?
    private var clients: [ObjectIdentifier: Client] = [:]
    private var screenTimer: Timer?
    private var tabsTimer: Timer?
    private static let log = StoredFile.logger("Phone")
    /// How long a new socket has to send its device token.
    static let helloDeadline: TimeInterval = 5
    /// Each watched surface's last screen, so an unchanged one costs a comparison.
    private var screens: [UUID: ScreenCache] = [:]
    private var screenSerial = 0
    /// What the last tabs message was built from, and the message.
    private var lastTabStates: [TabState] = []
    private var lastTabsMessage = ""
    private var tabsBuilt = Date.distantPast
    /// Terminal windows that have closed. AppKit can keep a closed tab's window (and its
    /// terminal) around for a while; the phone shouldn't see it.
    private let closedWindows = NSHashTable<NSWindow>.weakObjects()
    private var closeObserver: NSObjectProtocol?
    /// Publishing on the tailnet at launch: one try at a time, and how long until the next.
    private var publishing = false
    private var publishRetry: TimeInterval = 15
    private var tailscaleWatch: AnyCancellable?

    private init() {
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil,
                                                               queue: .main) { [weak self] note in
            if let window = note.object as? NSWindow { self?.closedWindows.add(window) }
        }
    }

    /// Classic windows and boards that are open now.
    var openControllers: [BaseTerminalController] {
        TerminalWindows.all.filter { controller in
            guard let window = controller.window else { return false }
            return !closedWindows.contains(window)
        }
    }

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    /// The address phones use, when it's set up.
    var url: URL? {
        if Self.devMode { return URL(string: "http://127.0.0.1:\(Self.localPort)/") }
        guard let host = TailscaleMonitor.shared.status.dnsName, let port = servePort else { return nil }
        return URL(string: port == 443 ? "https://\(host)/" : "https://\(host):\(port)/")
    }

    /// Starts the server at launch if the user left phone access on.
    func startIfEnabled() {
        guard TellurionSettings.isOn(.phone) else { removeEntry(); return }
        // A test copy in dev mode serves on this Mac only, without touching Tailscale.
        if Self.devMode {
            start()
            servePort = Int(Self.localPort)
            // Tests pair without the window: TELLURION_PHONE_DEV_CODE is the pairing code.
            if let code = TestHooks.phonePairingCode {
                PhoneDevices.shared.useTestPairingCode(code)
            }
            return
        }
        // Test copies only: TELLURION_PHONE_TEST=on|off presses Turn on / Turn off at launch.
        if Bundle.main.bundleIdentifier == "com.steventsvik.ghostty-extreme.test",
           let test = TestHooks.phoneSwitch {
            if test == "on" { turnOn() } else if test == "off" { turnOff() }
            return
        }
        guard Self.isEnabled else { removeEntry(); return }
        start()
        publish()
        // Tailscale may come up after Tellurion does.
        tailscaleWatch = TailscaleMonitor.shared.$status.map(\.state).removeDuplicates()
            .filter { $0 == .running }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.publish() }
    }

    /// At quit: nothing will be listening, so the `tailscale serve` entry goes. The next
    /// launch makes it again if phone access was left on.
    func quitting() {
        guard !Self.devMode else { return }
        TailscaleMonitor.shared.unserveAtQuit(localPort: Self.localPort)
    }

    /// Nothing is listening: the entry Tellurion made, if it's still there (a launch that
    /// crashed leaves it), goes. Someone who never used phone access has none, and Tailscale
    /// isn't looked at.
    private func removeEntry() {
        guard !Self.devMode, TailscaleMonitor.madePort != nil else { return }
        TailscaleMonitor.shared.unserve(localPort: Self.localPort)
    }

    /// Puts `tailscale serve` in front of the server at launch, asking nothing of the user.
    /// If Tailscale isn't there to take it yet, tries again later, less and less often.
    private func publish() {
        guard running, servePort == nil, !publishing, Self.isEnabled, !Self.devMode else { return }
        publishing = true
        TailscaleMonitor.shared.serve(localPort: Self.localPort, opensLinks: false) { [weak self] result in
            guard let self else { return }
            self.publishing = false
            // Turned off in the meantime: that removed the entry, and this is no news.
            guard self.running, PhoneServer.isEnabled else { return }
            switch result {
            case .success(let port):
                self.servePort = port
                self.publishRetry = 15
            case .failure:
                let delay = self.publishRetry
                self.publishRetry = min(delay * 2, 600)
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.publish() }
            }
        }
    }

    // MARK: On and off

    /// Turns phone access on: the local server, then `tailscale serve` in front of it.
    func turnOn() {
        UserDefaults.standard.set(true, forKey: Self.enabledKey)
        start()
        // Without the server there's nothing to put on the tailnet (`start` says why).
        guard running else { return }
        TailscaleMonitor.shared.serve(localPort: Self.localPort) { [weak self] result in
            switch result {
            case .success(let port): self?.servePort = port
            case .failure(let message): self?.error = message
            }
        }
    }

    /// Turns it off: disconnects every phone, stops the server and removes the
    /// `tailscale serve` entry.
    func turnOff() {
        UserDefaults.standard.set(false, forKey: Self.enabledKey)
        stop()
        TailscaleMonitor.shared.unserve(localPort: Self.localPort)
        servePort = nil
        PhoneDevices.shared.cancelPairing()
    }

    private func start() {
        guard http == nil else { return }
        let server = PhoneHTTPServer(port: Self.localPort)
        server.handleRequest = { [weak self] in self?.handle($0) ?? .text("Gone", status: 503) }
        server.acceptSocket = { [weak self] request, socket in self?.accept(request, socket) ?? false }
        do {
            try server.start()
            http = server
            running = true
            error = nil
        } catch {
            self.error = "Couldn't listen on port \(Self.localPort): \(error.localizedDescription)"
            Self.log.error("Couldn't listen on port \(Self.localPort): \(error.localizedDescription, privacy: .public)")
            // Another program has the port. Phones mustn't be forwarded to it.
            removeEntry()
            servePort = nil
        }
    }

    private func stop() {
        for client in clients.values { client.socket.close() }
        clients = [:]
        connected = [:]
        http?.stop()
        http = nil
        running = false
        updateTimers()
    }

    func disconnect(device id: String) {
        for client in clients.values where client.device?.id == id { client.socket.close() }
    }

    // MARK: Who's asking

    /// The Tailscale login on a request, when it came through `tailscale serve` from the
    /// Mac owner's own account. Nil means turn it away.
    private func caller(_ request: PhoneHTTPServer.Request) -> String? {
        let login = request.headers["tailscale-user-login"]
        if let login, let owner = TailscaleMonitor.shared.status.loginName, login.caseInsensitiveCompare(owner) == .orderedSame {
            return login
        }
        if Self.devMode, login == nil { return "dev" }
        return nil
    }

    // MARK: HTTP

    private func handle(_ request: PhoneHTTPServer.Request) -> PhoneHTTPServer.Response {
        guard caller(request) != nil else {
            return .text("This Tellurion only answers its owner's Tailscale devices.", status: 403)
        }
        // The glasses app's own paths (pairing, and nothing at all while glasses are off).
        if let response = GlassesHTTP.response(for: request) { return response }
        switch (request.method, request.path) {
        case ("POST", "/api/pair"):
            return pair(request)
        case ("GET", "/api/ping"):
            return .json(["ok": true])
        case ("GET", _):
            return PhoneWebFiles.response(for: request.path)
        default:
            return .text("Not found", status: 404)
        }
    }

    private func pair(_ request: PhoneHTTPServer.Request) -> PhoneHTTPServer.Response {
        guard let body = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any],
              let code = body["code"] as? String else { return .json(["error": "Missing code"], status: 400) }
        let name = body["name"] as? String ?? "Phone"
        switch PhoneDevices.shared.pair(code: code, name: name, login: request.headers["tailscale-user-login"]) {
        case .paired(let token, let device):
            return .json(["token": token, "device": device.id, "mac": Host.current().localizedName ?? "Mac"])
        case .invalid:
            return .json(["error": "That pairing code isn't valid any more. Show a new one on your Mac."], status: 401)
        case .locked:
            return .json(["error": "Too many wrong codes. Show a new one on your Mac."], status: 429)
        }
    }

    // MARK: WebSocket

    private final class Client {
        let socket: PhoneSocket
        var device: PhoneDevice?
        /// The surface it's watching.
        var watching: UUID?
        /// The serial of the screen it was last sent (see `ScreenCache`); 0 for none.
        var lastScreen = 0
        var lastTabs = ""
        /// Connected on the glasses' path: it speaks the glasses' messages only (see `GlassesServer`).
        let glasses: Bool
        /// The glasses' protocol version, from their hello.
        var glassesVersion = 1
        init(socket: PhoneSocket, glasses: Bool) {
            self.socket = socket
            self.glasses = glasses
        }
    }

    private func accept(_ request: PhoneHTTPServer.Request, _ socket: PhoneSocket) -> Bool {
        // The phone's path keeps its own-origin rule. The glasses' path takes any origin while
        // glasses are on: the packaged app runs from the Even app's origin.
        guard caller(request) != nil,
              GlassesRoutes.acceptsSocket(path: request.path, phoneOriginOK: originAllowed(request.headers["origin"]),
                                          glassesOn: TellurionSettings.isOn(.glasses)) else { return false }
        let client = Client(socket: socket, glasses: request.path == GlassesRoutes.socket)
        let id = ObjectIdentifier(client)
        clients[id] = client
        socket.onMessage = { [weak self, weak client] text in
            guard let self, let client else { return }
            self.receive(text, from: client)
        }
        socket.onBinary = { [weak self, weak client] data in
            guard let self, let client else { return }
            self.receive(data, from: client)
        }
        socket.onClose = { [weak self] in self?.dropClient(id) }
        // It has a few seconds to say who it is.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.helloDeadline) { [weak client] in
            if let client, client.device == nil { client.socket.close() }
        }
        return true
    }

    /// Browsers send their page's origin; it must be this server's own address.
    private func originAllowed(_ origin: String?) -> Bool {
        guard let origin else { return true }
        if Self.devMode, origin.hasPrefix("http://127.0.0.1:") || origin.hasPrefix("http://localhost:") { return true }
        guard let url else { return false }
        let own = url.absoluteString.hasSuffix("/") ? String(url.absoluteString.dropLast()) : url.absoluteString
        return origin.caseInsensitiveCompare(own) == .orderedSame
    }

    private func dropClient(_ id: ObjectIdentifier) {
        GlassesServer.shared.dropped(id)
        guard let client = clients.removeValue(forKey: id) else { return }
        if let device = client.device {
            connected[device.id, default: 1] -= 1
            if connected[device.id] ?? 0 <= 0 { connected.removeValue(forKey: device.id) }
        }
        updateTimers()
    }

    /// A binary message: the glasses' sound. Before the device has said who it is, it's
    /// turned away like anything else that isn't its token.
    private func receive(_ data: Data, from client: Client) {
        guard client.device != nil else {
            receive("", from: client)
            return
        }
        if client.glasses { GlassesServer.shared.receiveAudio(data, from: ObjectIdentifier(client)) }
    }

    private func receive(_ text: String, from client: Client) {
        let message = (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:]
        let type = message["t"] as? String

        guard let device = client.device else {
            // The first message must be the device's token; anything else closes the socket.
            // Each kind of token only works on its own path: glasses never type keys, and a
            // phone's token doesn't open the glasses' socket, which takes any origin.
            guard type == "hello", let token = message["token"] as? String,
                  let device = PhoneDevices.shared.device(for: token), client.glasses == device.isGlasses else {
                client.socket.send(Self.json(["t": "error", "code": "unpaired", "message": "This phone isn't paired any more."]))
                client.socket.close()
                return
            }
            client.device = device
            client.glassesVersion = message["v"] as? Int ?? 1
            connected[device.id, default: 0] += 1
            PhoneDevices.shared.touch(device.id)
            client.socket.send(Self.json(["t": "hello", "mac": Host.current().localizedName ?? "Mac", "device": device.name,
                                          "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
                                          "v": GlassesServer.version, "glasses": TellurionSettings.isOn(.glasses)]))
            if !client.glasses {
                client.lastTabs = tabsMessage()
                client.socket.send(client.lastTabs)
            }
            updateTimers()
            return
        }
        PhoneDevices.shared.touch(device.id)
        guard let type else { return }
        if client.glasses {
            if type == "ping" { client.socket.send(Self.json(["t": "pong"])); return }
            let socket = client.socket
            GlassesServer.shared.receive(message, from: .init(id: ObjectIdentifier(client), device: device,
                                                              version: client.glassesVersion, send: { socket.send($0) }, isBackedUp: { socket.isBackedUp },
                                                              close: { socket.close() }))
            return
        }

        switch type {
        case "watch":
            client.watching = (message["id"] as? String).flatMap(UUID.init(uuidString:))
            client.lastScreen = 0
            updateTimers()
            pushScreens()
        case "unwatch":
            client.watching = nil
            updateTimers()
        case "text":
            guard let surface = surface(message["id"]), let text = message["text"] as? String, !text.isEmpty else { return }
            // Messages arrive on the main queue.
            MainActor.assumeIsolated { Self.type(text, on: surface) }
        case "key":
            guard let surface = surface(message["id"]), let key = message["key"] as? String else { return }
            let mods = message["mods"] as? [String] ?? []
            MainActor.assumeIsolated { Self.press(key, mods: mods, on: surface) }
        case "ping":
            client.socket.send(Self.json(["t": "pong"]))
        case "unpair":
            // The phone asked to be forgotten. It's told whether it was, before it's cut off.
            if !PhoneDevices.shared.remove(device.id, beforeLeaving: { client.socket.send(Self.unpaired(saved: $0)) }) {
                Self.log.error("A phone asked to be forgotten, and the list couldn't be saved")
            }
        default:
            break
        }
    }

    /// The answer to a phone that asked to be forgotten: it's off the list, and whether that
    /// was saved.
    static func unpaired(saved: Bool) -> String { json(["t": "unpaired", "saved": saved]) }

    // MARK: Tabs

    private func surface(_ id: Any?) -> Ghostty.SurfaceView? {
        guard let text = id as? String, let uuid = UUID(uuidString: text) else { return nil }
        for controller in openControllers {
            if let match = controller.surfaceTree.first(where: { $0.id == uuid }) { return match }
        }
        return nil
    }

    /// What a tab's entry in the tabs message is built from. Cheap to gather and compare,
    /// so an unchanged list isn't rebuilt.
    private struct TabState: Equatable {
        var id: UUID
        var title: String
        var pwd: String?
        var focused: Bool
        var localhost: String?
        var agent: VerticalTabAgentKind?
        var activity: String?
        var task: String?
        var detail: String?
    }

    private func tabStates() -> [TabState] {
        var states: [TabState] = []
        let key = TerminalWindows.controller(of: NSApp.keyWindow)
        for controller in openControllers {
            for surface in controller.surfaceTree {
                let server = LocalhostSessions.shared.session(for: surface)
                let info = VerticalTabsAgents.shared.info(for: surface)
                states.append(TabState(
                    id: surface.id,
                    title: TerminalWindows.title(of: surface, in: controller as? BoardController) ?? surface.title,
                    pwd: surface.pwd,
                    focused: controller === key && controller.focusedSurface === surface,
                    localhost: server.map { $0.url?.absoluteString ?? "" },
                    agent: info?.kind,
                    activity: info.map { Self.activity($0.activity) },
                    task: info?.task.map { String($0.prefix(200)) },
                    detail: info?.detail.map { String($0.prefix(200)) }))
            }
        }
        return states
    }

    /// The tabs message. Rebuilt when a tab changed, and every half minute regardless (a
    /// tab's project comes from the folders on disk).
    private func tabsMessage() -> String {
        let states = tabStates()
        if states == lastTabStates, !lastTabsMessage.isEmpty, Date().timeIntervalSince(tabsBuilt) < 30 { return lastTabsMessage }
        let home = NSHomeDirectory()
        let tabs: [[String: Any]] = states.map { state in
            var tab: [String: Any] = [
                "id": state.id.uuidString,
                "title": state.title,
                "pwd": state.pwd.map { $0.replacingOccurrences(of: home, with: "~") } ?? "",
                "focused": state.focused,
            ]
            if let pwd = state.pwd { tab["project"] = LocalhostProject(folder: pwd).name }
            if let localhost = state.localhost { tab["localhost"] = localhost }
            if let agent = state.agent {
                tab["agent"] = agent.rawValue
                tab["agentName"] = agent.displayName
                tab["activity"] = state.activity ?? ""
                if let task = state.task { tab["task"] = task }
                if let detail = state.detail { tab["detail"] = detail }
            }
            return tab
        }
        lastTabStates = states
        lastTabsMessage = Self.json(["t": "tabs", "tabs": tabs])
        tabsBuilt = Date()
        return lastTabsMessage
    }

    private static func activity(_ activity: VerticalTabAgentActivity) -> String {
        switch activity {
        case .ready: return "ready"
        case .working: return "working"
        case .needsPermission: return "permission"
        case .needsInput: return "input"
        case .done: return "done"
        case .failed: return "failed"
        }
    }

    // MARK: Screens

    private func updateTimers() {
        let authed = clients.values.contains { $0.device != nil && !$0.glasses }
        let watching = clients.values.contains { $0.watching != nil }
        if watching, screenTimer == nil {
            // 10 times a second, sent only when the screen changed.
            let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.pushScreens() }
            timer.tolerance = 0.03
            RunLoop.main.add(timer, forMode: .common)
            screenTimer = timer
        } else if !watching {
            screenTimer?.invalidate()
            screenTimer = nil
        }
        if authed, tabsTimer == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.pushTabs() }
            timer.tolerance = 0.3
            RunLoop.main.add(timer, forMode: .common)
            tabsTimer = timer
        } else if !authed {
            tabsTimer?.invalidate()
            tabsTimer = nil
        }
    }

    /// The screen's text without the second set of control characters (U+0080 to U+009F).
    /// The page's terminal reads those as the start of commands, and a link's address
    /// printed in a terminal can carry them through.
    static func withoutC1(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { (0x80...0x9F).contains($0.value) }) else { return text }
        return String(String.UnicodeScalarView(text.unicodeScalars.filter { !(0x80...0x9F).contains($0.value) }))
    }

    private func pushTabs() {
        let message = tabsMessage()
        for client in clients.values where client.device != nil && !client.glasses && client.lastTabs != message {
            client.lastTabs = message
            client.socket.send(message)
        }
    }

    /// A surface's screen as it was last read: the raw text and the numbers beside it, the
    /// message built from them, and a serial that changes when they do.
    private struct ScreenCache {
        var text: Data
        var numbers: [UInt32]
        var message: String
        var serial: Int
    }

    private func pushScreens() {
        var read: Set<UUID> = []
        for client in clients.values {
            guard let id = client.watching, !client.socket.isBackedUp else { continue }
            // Each surface is read once a tick, however many phones watch it.
            if read.insert(id).inserted {
                guard let surface = surface(id.uuidString) else { continue }
                refreshScreen(surface)
            }
            guard let screen = screens[id], screen.serial != client.lastScreen else { continue }
            client.lastScreen = screen.serial
            client.socket.send(screen.message)
        }
        let watched = Set(clients.values.compactMap(\.watching))
        if screens.count > watched.count { screens = screens.filter { watched.contains($0.key) } }
    }

    /// Reads the surface's screen and, only if it changed since the last read, builds its
    /// message: the raw bytes are compared first, so a still screen makes no text or JSON.
    private func refreshScreen(_ surface: Ghostty.SurfaceView) {
        guard let cSurface = surface.surface else { return }
        var mirror = ghostty_mirror_s()
        guard ghostty_surface_read_mirror(cSurface, &mirror) else { return }
        defer { ghostty_surface_free_mirror(&mirror) }
        let length = mirror.text == nil ? 0 : Int(mirror.text_len)
        let numbers: [UInt32] = [
            UInt32(mirror.cols), UInt32(mirror.rows), UInt32(mirror.cursor_x), UInt32(mirror.cursor_y),
            mirror.cursor_visible ? 1 : 0, mirror.alternate ? 1 : 0, mirror.background, mirror.foreground,
        ]
        if let cached = screens[surface.id], cached.numbers == numbers, cached.text.count == length {
            let same = length == 0 || cached.text.withUnsafeBytes { memcmp($0.baseAddress, mirror.text, length) == 0 }
            if same { return }
        }
        let text = mirror.text.map { Data(bytes: $0, count: length) } ?? Data()
        let message = Self.json([
            "t": "screen", "id": surface.id.uuidString, "vt": Self.withoutC1(String(decoding: text, as: UTF8.self)),
            "cols": Int(mirror.cols), "rows": Int(mirror.rows),
            "x": Int(mirror.cursor_x), "y": Int(mirror.cursor_y), "cursor": mirror.cursor_visible,
            "alt": mirror.alternate,
            "bg": String(format: "#%06x", mirror.background), "fg": String(format: "#%06x", mirror.foreground),
        ])
        screenSerial += 1
        screens[surface.id] = ScreenCache(text: text, numbers: numbers, message: message, serial: screenSerial)
    }

    // MARK: Keys

    /// Presses a key in the surface: "enter", "tab", "escape", "backspace", "arrowUp"… or a
    /// letter, digit or space with modifiers ("c" with ["ctrl"] for Ctrl-C, "1" to pick the
    /// first option in an agent's menu).
    @MainActor
    private static func press(_ name: String, mods names: [String], on surface: Ghostty.SurfaceView) {
        guard let model = surface.surfaceModel, let key = key(named: name) else { return }
        var mods: Ghostty.Input.Mods = []
        if names.contains("ctrl") { mods.insert(.ctrl) }
        if names.contains("alt") { mods.insert(.alt) }
        if names.contains("shift") { mods.insert(.shift) }
        let text: String?
        switch key {
        case .enter: text = "\r"
        case .tab: text = "\t"
        case .escape: text = "\u{1b}"
        case .backspace: text = "\u{7f}"
        default: text = mods.isEmpty && name.count == 1 ? name : nil
        }
        let codepoint = name.count == 1 ? name.lowercased().unicodeScalars.first!.value : 0
        model.sendKeyEvent(.init(key: key, action: .press, text: mods.contains(.ctrl) ? nil : text,
                                 mods: mods, unshiftedCodepoint: codepoint))
        model.sendKeyEvent(.init(key: key, action: .release, mods: mods, unshiftedCodepoint: codepoint))
    }

    /// Types text the way a keyboard would, so programs see keystrokes rather than a paste
    /// (vim runs ":q!" instead of inserting it). Several lines, long text and characters a
    /// US keyboard doesn't have go in as a paste.
    @MainActor
    private static func type(_ text: String, on surface: Ghostty.SurfaceView) {
        guard let model = surface.surfaceModel else { return }
        if text.contains(where: \.isNewline) || text.count > 300 {
            model.sendText(text)
            return
        }
        var pending = ""
        for char in text {
            guard let (key, shift) = usKey(for: char) else {
                pending.append(char)
                continue
            }
            if !pending.isEmpty { model.sendText(pending); pending = "" }
            let mods: Ghostty.Input.Mods = shift ? [.shift] : []
            let unshifted = shift ? (usUnshifted[key] ?? char) : char
            let codepoint = unshifted.unicodeScalars.first?.value ?? 0
            model.sendKeyEvent(.init(key: key, action: .press, text: String(char), mods: mods, consumedMods: mods,
                                     unshiftedCodepoint: codepoint))
            model.sendKeyEvent(.init(key: key, action: .release, mods: mods, unshiftedCodepoint: codepoint))
        }
        if !pending.isEmpty { model.sendText(pending) }
    }

    private static let usShifted: [Character: Character] = [
        "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0",
        "_": "-", "+": "=", "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "<": ",", ">": ".", "?": "/", "~": "`",
    ]

    private static let usPunctuation: [Character: Ghostty.Input.Key] = [
        "-": .minus, "=": .equal, "[": .bracketLeft, "]": .bracketRight, "\\": .backslash, ";": .semicolon,
        "'": .quote, ",": .comma, ".": .period, "/": .slash, "`": .backquote, " ": .space,
    ]

    /// The unshifted character on each key, for shifted punctuation.
    private static let usUnshifted: [Ghostty.Input.Key: Character] = {
        var map: [Ghostty.Input.Key: Character] = [:]
        for (char, key) in usPunctuation { map[key] = char }
        for digit in "0123456789" { if let key = Ghostty.Input.Key(rawValue: "digit\(digit)") { map[key] = digit } }
        return map
    }()

    /// The key and Shift state that types a character on a US keyboard.
    private static func usKey(for char: Character) -> (Ghostty.Input.Key, Bool)? {
        guard char.isASCII else { return nil }
        if char.isLetter, let key = Ghostty.Input.Key(rawValue: char.lowercased()) { return (key, char.isUppercase) }
        if char.isNumber, let key = Ghostty.Input.Key(rawValue: "digit\(char)") { return (key, false) }
        if let key = usPunctuation[char] { return (key, false) }
        if let base = usShifted[char], let found = usKey(for: base) { return (found.0, true) }
        return nil
    }

    private static func key(named name: String) -> Ghostty.Input.Key? {
        guard name.count == 1, let char = name.first, char.isASCII else { return Ghostty.Input.Key(rawValue: name) }
        if char.isLetter { return Ghostty.Input.Key(rawValue: name.lowercased()) }
        if char.isNumber { return Ghostty.Input.Key(rawValue: "digit" + name) }
        if char == " " { return .space }
        return nil
    }

    /// Sorted keys, so the same content always gives the same text (messages are only sent
    /// when the text changed).
    private static func json(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}

/// The phone web app's files, from the app bundle.
enum PhoneWebFiles {
    private static let base = Bundle.main.resourceURL!.appendingPathComponent("PhoneWeb", isDirectory: true)

    static func response(for path: String) -> PhoneHTTPServer.Response {
        // A folder's address is its index page ("/glasses/").
        let relative = path == "/" ? "index.html" : String(path.drop { $0 == "/" }) + (path.hasSuffix("/") ? "index.html" : "")
        // Only plain names inside the folder.
        guard !relative.contains(".."), !relative.contains("\\"),
              relative.range(of: "^[A-Za-z0-9._/-]+\\z", options: .regularExpression) != nil else {
            return .text("Not found", status: 404)
        }
        let file = base.appendingPathComponent(relative)
        guard file.standardizedFileURL.path.hasPrefix(base.standardizedFileURL.path + "/"),
              let data = try? Data(contentsOf: file) else {
            return .text("Not found", status: 404)
        }
        var response = PhoneHTTPServer.Response(status: 200, body: data)
        response.headers["Content-Type"] = contentType(file.pathExtension)
        response.headers["Cache-Control"] = "no-cache"
        response.headers["X-Frame-Options"] = "DENY"
        response.headers["Content-Security-Policy"] =
            "default-src 'self'; connect-src 'self' wss:; img-src 'self' data:; style-src 'self' 'unsafe-inline'; frame-ancestors 'none'"
        return response
    }

    private static func contentType(_ ext: String) -> String {
        switch ext {
        case "html": return "text/html; charset=utf-8"
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json", "webmanifest": return "application/manifest+json"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "woff2": return "font/woff2"
        default: return "application/octet-stream"
        }
    }
}
#endif
