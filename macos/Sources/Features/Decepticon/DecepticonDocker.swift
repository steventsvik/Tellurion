#if os(macOS)
import Foundation

/// Whether Docker is on this Mac and answering, found out by looking: where its command and
/// app are kept, and whether anything listens on its socket. Nothing is run and nothing is
/// asked of Docker. It is a hint for the page and never stops anything: a Docker kept
/// somewhere this doesn't know of shows as `unknown`, and the page then says nothing.
enum DecepticonDocker {
    enum Standing: Equatable {
        /// Something listens on a Docker socket.
        case running
        /// Docker is installed, and nothing listens.
        case stopped
        /// No Docker command, app or socket was found.
        case missing
        /// Not looked for, or it is somewhere this can't see (another machine, say).
        case unknown
    }

    static let missingText = "Docker isn't on this Mac, as far as Tellurion can see. Decepticon runs everything in Docker containers: install Docker Desktop, or another Docker, before you start an engagement."
    static let stoppedText = "Docker isn't running. Start it before you start an engagement: Decepticon's services are containers."

    static func text(_ standing: Standing) -> String? {
        switch standing {
        case .missing: return missingText
        case .stopped: return stoppedText
        case .running, .unknown: return nil
        }
    }

    /// Where a Docker socket can be: the one `DOCKER_HOST` names, then Docker Desktop's and
    /// those of the other Dockers for the Mac.
    static func sockets(home: String, environment: [String: String]) -> [String] {
        var result: [String] = []
        if let host = environment["DOCKER_HOST"], host.hasPrefix("unix://") { result.append(String(host.dropFirst("unix://".count))) }
        return result + [
            home + "/.docker/run/docker.sock", "/var/run/docker.sock", home + "/.orbstack/run/docker.sock",
            home + "/.colima/default/docker.sock", home + "/.rd/docker.sock",
            home + "/.local/share/containers/podman/machine/podman.sock",
        ]
    }

    /// Where Docker's command or app is kept when it is installed.
    static func installs(home: String) -> [String] {
        [
            "/usr/local/bin/docker", "/opt/homebrew/bin/docker", home + "/.docker/bin/docker", "/Applications/Docker.app",
            "/Applications/OrbStack.app", home + "/.orbstack/bin/docker", "/Applications/Rancher Desktop.app", home + "/.rd/bin/docker",
            "/opt/homebrew/bin/colima", "/usr/local/bin/colima", "/opt/homebrew/bin/podman", "/usr/local/bin/podman", "/opt/podman/bin/podman",
        ]
    }

    /// The folders Docker's command, and the helpers it calls, are kept in. An app started
    /// from the Dock or Finder is given `/usr/bin:/bin:/usr/sbin:/sbin` and none of these, and
    /// Decepticon's launcher finds Docker by its name alone, so the launcher is given them
    /// (`DecepticonEnvironment.path`). Docker Desktop's own folder is last: its command is
    /// linked into one of the others, and its credential helper is only there.
    static func commandFolders(home: String) -> [String] {
        [
            "/usr/local/bin", "/opt/homebrew/bin", home + "/.docker/bin", home + "/.orbstack/bin", home + "/.rd/bin",
            "/Applications/Docker.app/Contents/Resources/bin",
        ]
    }

    /// Whether anything listens on the socket at `path`. It connects and hangs up at once.
    static func listens(_ path: String) -> Bool {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return false }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0
            }
        }
    }

    static func standing(home: String = NSHomeDirectoryForUser(NSUserName()) ?? NSHomeDirectory(),
                         environment: [String: String] = ProcessInfo.processInfo.environment,
                         exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
                         listens: (String) -> Bool = DecepticonDocker.listens) -> Standing {
        // A Docker on another machine, or reached some other way: not for this to judge.
        if let host = environment["DOCKER_HOST"], !host.isEmpty, !host.hasPrefix("unix://") { return .unknown }
        if sockets(home: home, environment: environment).contains(where: listens) { return .running }
        return installs(home: home).contains(where: exists) ? .stopped : .missing
    }
}
#endif
