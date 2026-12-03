import Foundation
import Testing
@testable import Ghostty

/// The head of a request to Apple's model, read before anything is known about the sender.
struct AppleModelServerTests {
    private func head(_ lines: String...) -> String {
        (["POST /v1/chat/completions HTTP/1.1"] + lines).joined(separator: "\r\n")
    }

    @Test func theBodyLengthIsNeverOneThatCrashes() {
        #expect(AppleModelServer.bodyLength(head("Content-Length: 42")) == 42)
        #expect(AppleModelServer.bodyLength(head("content-length:7")) == 7)
        #expect(AppleModelServer.bodyLength(head("Host: x")) == 0)
        #expect(AppleModelServer.bodyLength(head("Content-Length:")) == 0)
        #expect(AppleModelServer.bodyLength(head("Content-Length:   ")) == 0)
        #expect(AppleModelServer.bodyLength(head("Content-Length: -1")) == 0)
        #expect(AppleModelServer.bodyLength(head("Content-Length: -9223372036854775808")) == 0)
        #expect(AppleModelServer.bodyLength(head("Content-Length: abc")) == 0)
        #expect(AppleModelServer.bodyLength(head("Content-Length: 12:34")) == 0)
        #expect(AppleModelServer.bodyLength(head("Content-Length: 9223372036854775807")) == 1_048_576)
        #expect(AppleModelServer.bodyLength(head("Content-Length: 99999999999999999999999999")) == 0)
        #expect(AppleModelServer.bodyLength("") == 0)
        // Taking that much of a body never traps.
        let body = Data("hello".utf8)
        for value in ["", "-5", "abc", "3", "9223372036854775807"] {
            #expect(body.prefix(AppleModelServer.bodyLength(head("Content-Length: \(value)"))).count <= body.count)
        }
    }

    @Test func onlyThisLaunchsKeyIsAccepted() {
        #expect(AppleModelServer.authorized(head("Authorization: Bearer k1"), key: "k1"))
        #expect(AppleModelServer.authorized(head("Host: x", "authorization:Bearer k1"), key: "k1"))
        #expect(!AppleModelServer.authorized(head("Authorization: Bearer k2"), key: "k1"))
        #expect(!AppleModelServer.authorized(head("Authorization: Bearer"), key: "k1"))
        #expect(!AppleModelServer.authorized(head("Authorization:"), key: "k1"))
        #expect(!AppleModelServer.authorized(head("Host: x"), key: "k1"))
        #expect(!AppleModelServer.authorized("", key: "k1"))
        // The request line isn't a header.
        #expect(!AppleModelServer.authorized("Authorization: Bearer k1", key: "k1"))
    }

    // MARK: The files saying where the local servers listen

    @Test func anAddressFileNamesTheTellurionThatWroteIt() throws {
        let data = try AppleModelServer.addressFile(port: 4242, token: "tok")
        let info = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(info["port"] as? Int == 4242)
        #expect(info["token"] as? String == "tok")
        #expect(info["pid"] as? Int == Int(ProcessInfo.processInfo.processIdentifier))
        // `tellurion` reads it with sed: no spaces, and the number right after its name.
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text.contains("\"pid\":\(ProcessInfo.processInfo.processIdentifier),"))
        #expect(text.contains("\"port\":4242,"))
        #expect(text.contains("\"token\":\"tok\""))
    }

    @Test func aFileIsStaleUnlessAnotherRunningTellurionWroteIt() {
        let running: (Int32) -> Bool = { $0 == 700 }
        func stale(_ text: String?) -> Bool {
            AppleModelServer.isStale(text.map { Data($0.utf8) }, own: 500, isRunning: running)
        }
        // Left by a launch that crashed: its process is gone.
        #expect(stale(#"{"pid":600,"port":4242,"token":"tok"}"#))
        // Written before files named their process.
        #expect(stale(#"{"port":4242,"token":"tok"}"#))
        // This launch hasn't written anything yet, so its own number is an old one come round again.
        #expect(stale(#"{"pid":500,"port":4242,"token":"tok"}"#))
        #expect(stale(#"{"pid":1,"port":4242,"token":"tok"}"#))
        #expect(stale(#"{"pid":0,"port":4242,"token":"tok"}"#))
        #expect(stale(#"{"pid":-700,"port":4242,"token":"tok"}"#))
        #expect(stale(#"{"pid":"700","port":4242,"token":"tok"}"#))
        #expect(stale(#"{"pid":99999999999999,"port":4242,"token":"tok"}"#))
        #expect(stale("not json"))
        #expect(stale(""))
        #expect(stale(nil))
        // A second copy opened beside a running one leaves the first one's file alone.
        #expect(!stale(#"{"pid":700,"port":4242,"token":"tok"}"#))
    }

    @Test func staleAddressFilesAreRemovedAtLaunch() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("addresses-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let crashed = folder.appendingPathComponent("venice-proxy.json")
        let old = folder.appendingPathComponent("apple-model.json")
        let live = folder.appendingPathComponent("live.json")
        let missing = folder.appendingPathComponent("missing.json")
        try Data(#"{"pid":600,"port":4242,"token":"tok"}"#.utf8).write(to: crashed)
        try Data(#"{"port":4343,"token":"tok"}"#.utf8).write(to: old)
        try Data(#"{"pid":700,"port":4444,"token":"tok"}"#.utf8).write(to: live)
        AppleModelServer.forgetStaleAddresses(in: [crashed, old, live, missing], own: 500, isRunning: { $0 == 700 })
        #expect(!FileManager.default.fileExists(atPath: crashed.path))
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(FileManager.default.fileExists(atPath: live.path))
    }
}
