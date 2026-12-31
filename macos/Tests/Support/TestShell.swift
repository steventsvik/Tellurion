import Foundation

/// A shell command for a test to run: `/bin/sh -c <script>`, not yet started.
enum TestShell {
    static func process(_ script: String) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        return process
    }
}
