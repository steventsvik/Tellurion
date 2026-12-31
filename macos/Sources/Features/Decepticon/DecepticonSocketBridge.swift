#if os(macOS)
import CryptoKit
import Foundation

/// Decepticon's control socket, passed into Colima's machine.
///
/// Decepticon's agent service mounts `~/.decepticon/run/ops.sock`, a socket its supervisor
/// listens on here on the Mac, and asks through it for the containers it needs. With Colima,
/// Docker runs in a Linux machine that sees the Mac's home folder as a shared folder, and a
/// shared folder carries no socket: Docker fails on that mount with "operation not
/// supported" and the service never starts.
///
/// So, only when the Docker in use is Colima's, and only before Tellurion brings Decepticon's
/// services up, two things are done over the SSH connection Colima itself sets up:
///
///  - a folder that exists only inside the machine is mounted over the machine's view of
///    `~/.decepticon/run` (with the machine's own `sudo`; the Mac's folder is untouched), and
///  - one `ssh` is left running that forwards `ops.sock` in that folder to the Mac's socket.
///
/// The folder and the socket are the machine's user's alone (0700, 0600), as the socket is
/// on the Mac. Nothing is installed in the machine and nothing of Colima's is changed; a
/// restart of the machine undoes both, and they are done again at the next start. Which
/// Docker is in use is read from files; nothing is run for any other Docker.
enum DecepticonSocketBridge {
    /// How to reach a Colima machine over SSH: the file Colima wrote for it, and its name there.
    struct Machine: Equatable {
        let config: String
        let host: String
    }

    /// Runs `/usr/bin/ssh` with these arguments and waits.
    typealias Runner = (_ arguments: [String], _ timeout: TimeInterval) -> ProcessRunner.Output

    // MARK: Which Docker

    /// The socket the `docker` command talks to in this environment, as the command itself
    /// decides: `DOCKER_HOST`, then the context `DOCKER_CONTEXT` or Docker's settings name,
    /// then the usual one. Nil for a Docker that isn't reached by a socket on this Mac.
    static func dockerSocket(environment: [String: String], home: String, read: (String) -> Data?) -> String? {
        if let host = environment["DOCKER_HOST"], !host.isEmpty {
            return host.hasPrefix("unix://") ? String(host.dropFirst("unix://".count)) : nil
        }
        let folder = environment["DOCKER_CONFIG"].flatMap { $0.isEmpty ? nil : $0 } ?? home + "/.docker"
        var context = environment["DOCKER_CONTEXT"] ?? ""
        if context.isEmpty, let data = read(folder + "/config.json"),
           let settings = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            context = settings["currentContext"] as? String ?? ""
        }
        guard !context.isEmpty, context != "default" else { return "/var/run/docker.sock" }
        let name = SHA256.hash(data: Data(context.utf8)).map { String(format: "%02x", $0) }.joined()
        guard let data = read(folder + "/contexts/meta/" + name + "/meta.json"),
              let meta = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let endpoints = meta["Endpoints"] as? [String: Any], let docker = endpoints["docker"] as? [String: Any],
              let host = docker["Host"] as? String, host.hasPrefix("unix://") else { return nil }
        return String(host.dropFirst("unix://".count))
    }

    /// The Colima machine behind a Docker socket, or nil when the socket isn't Colima's.
    /// Colima keeps a profile's socket at `<its folder>/<profile>/docker.sock` and the
    /// machine's SSH settings at `<its folder>/_lima/<machine>/ssh.config`; a socket with
    /// both is one of Colima's, wherever its folder is.
    static func machine(socket: String, exists: (String) -> Bool) -> Machine? {
        let file = URL(fileURLWithPath: socket).resolvingSymlinksInPath()
        guard file.lastPathComponent == "docker.sock" else { return nil }
        let profile = file.deletingLastPathComponent().lastPathComponent
        let folder = file.deletingLastPathComponent().deletingLastPathComponent().path
        guard !profile.isEmpty, profile.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." }) else { return nil }
        let name = profile == "default" ? "colima" : "colima-" + profile
        let config = folder + "/_lima/" + name + "/ssh.config"
        return exists(config) ? Machine(config: config, host: "lima-" + name) : nil
    }

    // MARK: What is run

    /// The folder inside the machine the socket is kept in: one for each Decepticon folder,
    /// so a test copy's doesn't meet the installed app's. In `/run`, which a restart empties.
    static func machineFolder(home: URL) -> String {
        let digest = SHA256.hash(data: Data(home.path.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
        return "/run/tellurion-decepticon-" + digest
    }

    /// The socket of the one `ssh` that forwards, by which it is asked about and stopped.
    static func control(root: URL = AgentTools.root) -> String {
        root.appendingPathComponent("decepticon-bridge.ctl").path
    }

    static let common = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=10"]

    static func checkArguments(_ machine: Machine, control: String) -> [String] {
        ["-F", machine.config, "-o", "ControlPath=" + control, "-O", "check", machine.host]
    }

    static func exitArguments(_ machine: Machine, control: String) -> [String] {
        ["-F", machine.config, "-o", "ControlPath=" + control, "-O", "exit", machine.host]
    }

    /// What is run in the machine before the forward: the folder, the mount, and whether the
    /// socket of a forward that is still up is there. Its last line is `ready` or `forward`.
    /// A socket left by a forward that ended is taken away, since the next can't replace it.
    static func prepareScript(run: String, folder: String, alive: Bool) -> String {
        """
        set -eu
        run=\(AgentTools.shellQuote(run))
        folder=\(AgentTools.shellQuote(folder))
        sudo -n mkdir -p "$folder"
        sudo -n chown "$(id -u):$(id -g)" "$folder"
        sudo -n chmod 700 "$folder"
        [ -d "$run" ] || sudo -n mkdir -p "$run"
        same() { [ "$(stat -c %d:%i "$folder")" = "$(stat -c %d:%i "$run")" ]; }
        same || sudo -n mount --bind "$folder" "$run"
        same
        if [ \(alive ? 1 : 0) = 1 ] && [ -S "$folder/ops.sock" ]; then echo ready; else rm -f "$folder/ops.sock"; echo forward; fi
        """
    }

    static func prepareArguments(_ machine: Machine, script: String) -> [String] {
        ["-F", machine.config] + common + [machine.host, script]
    }

    /// The `ssh` that stays: it forwards the machine's socket to the Mac's and does nothing
    /// else. It goes to the background once the forward is made, and fails if it can't be.
    static func forwardArguments(_ machine: Machine, control: String, folder: String, socket: String) -> [String] {
        ["-F", machine.config] + common + [
            "-o", "ControlMaster=yes", "-o", "ControlPath=" + control, "-o", "ControlPersist=no",
            "-o", "ExitOnForwardFailure=yes", "-o", "ServerAliveInterval=30", "-o", "ServerAliveCountMax=4",
            "-f", "-N", "-R", folder + "/ops.sock:" + socket, machine.host,
        ]
    }

    // MARK: Doing it

    nonisolated(unsafe) private static let lock = NSLock()

    static func problem(_ what: String, _ output: ProcessRunner.Output) -> String {
        let said = output.timedOut ? "It took too long." : DecepticonText.plain(String((output.errorText + " " + output.text).suffix(400)), limit: 200)
        let text = "Docker here is Colima, which can't pass Decepticon's control socket into its machine by itself, and \(what)"
        return said.isEmpty ? text + "." : text + ". " + said
    }

    /// Makes sure the socket is in the machine, when Docker is Colima. Nil: it is, or Docker
    /// isn't Colima and nothing was run. Otherwise what went wrong, for the page; the
    /// services would not start without it. Blocks: off the main thread.
    static func ensure(home: URL = DecepticonEnvironment.home,
                       environment: [String: String] = DecepticonEnvironment.process(),
                       userHome: String = NSHomeDirectoryForUser(NSUserName()) ?? NSHomeDirectory(),
                       control: String = DecepticonSocketBridge.control(),
                       read: (String) -> Data? = { FileManager.default.contents(atPath: $0) },
                       exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
                       run: Runner = DecepticonSocketBridge.ssh) -> String? {
        guard let docker = dockerSocket(environment: environment, home: userHome, read: read),
              let machine = machine(socket: docker, exists: exists) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        let folder = home.appendingPathComponent("run", isDirectory: true)
        let socket = folder.appendingPathComponent("ops.sock").path
        // `-R` takes "there:here", so neither may hold a colon.
        guard !socket.contains(":") else {
            return "Docker here is Colima, and Tellurion can't pass Decepticon's control socket into its machine from a folder with a colon in its name."
        }
        // Decepticon makes this folder at its first start; it has to be there to mount over.
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let there = machineFolder(home: home)
        let alive = run(checkArguments(machine, control: control), 15).ok
        let prepared = run(prepareArguments(machine, script: prepareScript(run: folder.path, folder: there, alive: alive)), 30)
        let word = prepared.text.split(whereSeparator: \.isNewline).last.map(String.init)
        guard prepared.ok, word == "ready" || word == "forward" else {
            return problem("Tellurion couldn't set it up there", prepared)
        }
        if word == "ready" { return nil }
        if alive { _ = run(exitArguments(machine, control: control), 15) }
        // What a forward that died left behind: with it there, the next would not be asked about.
        try? FileManager.default.removeItem(atPath: control)
        let forward = run(forwardArguments(machine, control: control, folder: there, socket: socket), 30)
        return forward.ok ? nil : problem("Tellurion couldn't forward it", forward)
    }

    /// Ends the forward, after the services stopped. The mount in the machine stays until
    /// the machine restarts: it is empty and in nobody's way. Blocks: off the main thread.
    static func stop(environment: [String: String] = DecepticonEnvironment.process(),
                     userHome: String = NSHomeDirectoryForUser(NSUserName()) ?? NSHomeDirectory(),
                     control: String = DecepticonSocketBridge.control(),
                     read: (String) -> Data? = { FileManager.default.contents(atPath: $0) },
                     exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
                     run: Runner = DecepticonSocketBridge.ssh) {
        guard exists(control), let docker = dockerSocket(environment: environment, home: userHome, read: read),
              let machine = machine(socket: docker, exists: exists) else { return }
        lock.lock()
        defer { lock.unlock() }
        _ = run(exitArguments(machine, control: control), 15)
    }

    /// The system's own `ssh`, with nothing of the app's environment but who the user is.
    static func ssh(_ arguments: [String], timeout: TimeInterval) -> ProcessRunner.Output {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        process.arguments = arguments
        let own = ProcessInfo.processInfo.environment
        var environment = ["PATH": DecepticonEnvironment.barePath]
        for name in ["HOME", "USER", "LOGNAME"] { environment[name] = own[name] }
        process.environment = environment
        return ProcessRunner.run(process, timeout: timeout, maxOutput: 1 << 16)
    }
}
#endif
