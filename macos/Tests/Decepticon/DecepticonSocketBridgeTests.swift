import Foundation
import Testing

@testable import Ghostty

/// Decepticon's control socket and Colima: which Docker is in use, read from files, and what
/// is run over SSH to put the socket in Colima's machine. No `ssh` is run here: a stand-in
/// records what would be.
struct DecepticonSocketBridgeTests {
    private let userHome = "/Users/someone"
    /// The folder Docker keeps the context named "colima" in: the SHA-256 of its name.
    private let colimaContext = "f24fd3749c1368328e2b149bec149cb6795619f244c5b584e844961215dadd16"

    private func files(context: String?, host: String?) -> (String) -> Data? {
        { path in
            if path == userHome + "/.docker/config.json", let context {
                return Data("{\"currentContext\":\"\(context)\",\"auths\":{}}".utf8)
            }
            if path == userHome + "/.docker/contexts/meta/" + colimaContext + "/meta.json", let host {
                return Data("{\"Name\":\"colima\",\"Endpoints\":{\"docker\":{\"Host\":\"\(host)\"}}}".utf8)
            }
            return nil
        }
    }

    private var colimaSocket: String { userHome + "/.colima/default/docker.sock" }
    private var colimaConfig: String { userHome + "/.colima/_lima/colima/ssh.config" }

    // MARK: Which Docker

    @Test func theSocketIsTheOneDockerItselfWouldUse() {
        let none: (String) -> Data? = { _ in nil }
        // DOCKER_HOST comes first; one that isn't a socket here is no socket.
        #expect(DecepticonSocketBridge.dockerSocket(environment: ["DOCKER_HOST": "unix:///tmp/d.sock"], home: userHome, read: none) == "/tmp/d.sock")
        #expect(DecepticonSocketBridge.dockerSocket(environment: ["DOCKER_HOST": "tcp://10.0.0.2:2375"], home: userHome, read: none) == nil)
        // No settings, or the default context: the usual socket.
        #expect(DecepticonSocketBridge.dockerSocket(environment: [:], home: userHome, read: none) == "/var/run/docker.sock")
        #expect(DecepticonSocketBridge.dockerSocket(environment: [:], home: userHome,
                                                    read: files(context: "default", host: nil)) == "/var/run/docker.sock")
        // The context Docker's settings name, or the one DOCKER_CONTEXT does.
        let colima = files(context: "colima", host: "unix://" + colimaSocket)
        #expect(DecepticonSocketBridge.dockerSocket(environment: [:], home: userHome, read: colima) == colimaSocket)
        #expect(DecepticonSocketBridge.dockerSocket(environment: ["DOCKER_CONTEXT": "colima"], home: userHome,
                                                    read: files(context: "desktop-linux", host: "unix://" + colimaSocket)) == colimaSocket)
        // A context whose record is missing, or that is another machine: none.
        #expect(DecepticonSocketBridge.dockerSocket(environment: [:], home: userHome, read: files(context: "colima", host: nil)) == nil)
        #expect(DecepticonSocketBridge.dockerSocket(environment: [:], home: userHome,
                                                    read: files(context: "colima", host: "ssh://someone@server")) == nil)
    }

    @Test func onlyColimasSocketHasAMachine() {
        let all: (String) -> Bool = { _ in true }
        #expect(DecepticonSocketBridge.machine(socket: colimaSocket, exists: all)
            == .init(config: colimaConfig, host: "lima-colima"))
        // A profile is a machine of its own.
        #expect(DecepticonSocketBridge.machine(socket: userHome + "/.colima/work/docker.sock", exists: all)
            == .init(config: userHome + "/.colima/_lima/colima-work/ssh.config", host: "lima-colima-work"))
        // Docker Desktop, OrbStack and the usual socket have no such file beside them.
        let onlyColima: (String) -> Bool = { $0 == colimaConfig }
        for other in [userHome + "/.docker/run/docker.sock", userHome + "/.orbstack/run/docker.sock", "/var/run/docker.sock"] {
            #expect(DecepticonSocketBridge.machine(socket: other, exists: onlyColima) == nil)
        }
        // Colima that has never started a machine.
        #expect(DecepticonSocketBridge.machine(socket: colimaSocket, exists: { _ in false }) == nil)
    }

    // MARK: What is run

    @Test func theScriptQuotesTheFolderAndSaysWhatIsLeftToDo() {
        let script = DecepticonSocketBridge.prepareScript(run: "/Users/o'neil/.decepticon/run", folder: "/run/tellurion-decepticon-0a1b2c3d", alive: false)
        #expect(script.contains("run='/Users/o'\\''neil/.decepticon/run'"))
        #expect(script.contains("sudo -n mount --bind \"$folder\" \"$run\""))
        #expect(script.contains("chmod 700"))
        // A forward that isn't up: its socket, if one was left, is never called ready.
        #expect(script.contains("if [ 0 = 1 ]"))
        #expect(DecepticonSocketBridge.prepareScript(run: "/r", folder: "/f", alive: true).contains("if [ 1 = 1 ]"))
    }

    @Test func eachDecepticonFolderHasItsOwnFolderInTheMachine() {
        let installed = DecepticonSocketBridge.machineFolder(home: URL(fileURLWithPath: "/Users/someone/.decepticon"))
        let testCopy = DecepticonSocketBridge.machineFolder(home: URL(fileURLWithPath: "/tmp/test-home/.decepticon"))
        #expect(installed != testCopy)
        #expect(installed.hasPrefix("/run/tellurion-decepticon-") && installed.count == "/run/tellurion-decepticon-".count + 8)
    }

    @Test func theForwardGoesFromTheMachinesSocketToTheMacs() {
        let machine = DecepticonSocketBridge.Machine(config: colimaConfig, host: "lima-colima")
        let arguments = DecepticonSocketBridge.forwardArguments(machine, control: "/c/bridge.ctl", folder: "/run/t", socket: "/Users/someone/.decepticon/run/ops.sock")
        #expect(arguments.suffix(3) == ["-R", "/run/t/ops.sock:/Users/someone/.decepticon/run/ops.sock", "lima-colima"])
        #expect(arguments.prefix(2) == ["-F", colimaConfig])
        // It fails when the forward can't be made, and is the one asked about by its socket.
        #expect(arguments.contains("ExitOnForwardFailure=yes") && arguments.contains("ControlPath=/c/bridge.ctl"))
        #expect(arguments.contains("-N") && arguments.contains("-f"))
    }

    // MARK: Doing it

    /// Records what `ssh` would be run with, and answers as told for each kind of call.
    private final class Recorder: @unchecked Sendable {
        var calls: [[String]] = []
        var alive = false
        var prepared = ProcessRunner.Output(status: 0, stdout: Data("forward\n".utf8), stderr: Data())
        var forwarded = ProcessRunner.Output(status: 0, stdout: Data(), stderr: Data())

        func run(_ arguments: [String], _ timeout: TimeInterval) -> ProcessRunner.Output {
            calls.append(arguments)
            if arguments.contains("check") { return .init(status: alive ? 0 : 255, stdout: Data(), stderr: Data()) }
            if arguments.contains("exit") { return .init(status: 0, stdout: Data(), stderr: Data()) }
            return arguments.contains("-R") ? forwarded : prepared
        }

        var kinds: [String] {
            calls.map { $0.contains("check") ? "check" : $0.contains("exit") ? "exit" : $0.contains("-R") ? "forward" : "prepare" }
        }
    }

    private func ensure(_ recorder: Recorder, context: String? = "colima", home: URL) -> String? {
        DecepticonSocketBridge.ensure(home: home, environment: [:], userHome: userHome,
                                      control: home.appendingPathComponent("bridge.ctl").path,
                                      read: files(context: context, host: "unix://" + colimaSocket),
                                      exists: { $0 == colimaConfig }, run: recorder.run)
    }

    private func withHome(_ body: (URL) throws -> Void) rethrows {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("bridge-\(UUID().uuidString)/.decepticon")
        defer { try? FileManager.default.removeItem(at: home.deletingLastPathComponent()) }
        try body(home)
    }

    @Test func anotherDockerRunsNothing() {
        withHome { home in
            let recorder = Recorder()
            #expect(ensure(recorder, context: nil, home: home) == nil)
            #expect(recorder.calls.isEmpty)
            // Nor is Decepticon's folder made for it.
            #expect(!FileManager.default.fileExists(atPath: home.path))
        }
    }

    @Test func withColimaTheFolderIsSetUpAndTheSocketForwarded() {
        withHome { home in
            let recorder = Recorder()
            #expect(ensure(recorder, home: home) == nil)
            #expect(recorder.kinds == ["check", "prepare", "forward"])
            let run = home.appendingPathComponent("run").path
            #expect(recorder.calls[1].last?.contains("run=" + AgentTools.shellQuote(run)) == true)
            #expect(recorder.calls[2].contains(DecepticonSocketBridge.machineFolder(home: home) + "/ops.sock:" + run + "/ops.sock"))
            // The folder the mount goes over is there, and private.
            let mode = try? FileManager.default.attributesOfItem(atPath: run)[.posixPermissions] as? Int
            #expect(mode == 0o700)
        }
    }

    @Test func aForwardThatIsUpIsLeftAlone() {
        withHome { home in
            let recorder = Recorder()
            recorder.alive = true
            recorder.prepared = .init(status: 0, stdout: Data("ready\n".utf8), stderr: Data())
            #expect(ensure(recorder, home: home) == nil)
            // Replacing its socket would cut off the service that has it mounted.
            #expect(recorder.kinds == ["check", "prepare"])
        }
    }

    @Test func aForwardWhoseSocketIsGoneIsEndedAndMadeAgain() {
        withHome { home in
            let recorder = Recorder()
            recorder.alive = true
            #expect(ensure(recorder, home: home) == nil)
            #expect(recorder.kinds == ["check", "prepare", "exit", "forward"])
        }
    }

    @Test func whatFailsIsSaidAndNothingMoreIsRun() {
        withHome { home in
            let recorder = Recorder()
            recorder.prepared = .init(status: 1, stdout: Data(), stderr: Data("sudo: a password is required\n".utf8))
            let problem = ensure(recorder, home: home)
            #expect(problem?.contains("Colima") == true && problem?.contains("a password is required") == true)
            #expect(recorder.kinds == ["check", "prepare"])

            let other = Recorder()
            other.forwarded = .init(status: 255, stdout: Data(), stderr: Data("Error: remote port forwarding failed\n".utf8))
            #expect(ensure(other, home: home)?.contains("remote port forwarding failed") == true)
            // An answer that is neither word is a failure too.
            let odd = Recorder()
            odd.prepared = .init(status: 0, stdout: Data("hello\n".utf8), stderr: Data())
            #expect(ensure(odd, home: home) != nil)
            #expect(odd.kinds == ["check", "prepare"])
        }
    }

    @Test func stoppingEndsOnlyAForwardThatWasMade() {
        let recorder = Recorder()
        let read = files(context: "colima", host: "unix://" + colimaSocket)
        DecepticonSocketBridge.stop(environment: [:], userHome: userHome, control: "/c/bridge.ctl", read: read,
                                    exists: { $0 == colimaConfig }, run: recorder.run)
        #expect(recorder.calls.isEmpty)
        DecepticonSocketBridge.stop(environment: [:], userHome: userHome, control: "/c/bridge.ctl", read: read,
                                    exists: { [colimaConfig] in $0 == colimaConfig || $0 == "/c/bridge.ctl" }, run: recorder.run)
        #expect(recorder.kinds == ["exit"])
    }
}
