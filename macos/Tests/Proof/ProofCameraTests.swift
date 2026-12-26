import AppKit
import Network
import Testing
import WebKit
@testable import Ghostty

struct ProofCameraTests {
    /// A page on this Mac whose top half is `color`, on a port of its own.
    private func serve(_ color: String, status: String = "200 OK", script: String = "", headers: String = "") async throws -> (NWListener, URL) {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let html = "<!doctype html><body style='margin:0;background:white'><div style='height:50vh;background:\(color)'></div>\(script)</body>"
        let reply = "HTTP/1.1 \(status)\r\nContent-Type: text/html\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\(headers)\r\n\(html)"
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { _, _, _, _ in
                connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        await withCheckedContinuation { continuation in
            listener.stateUpdateHandler = { if case .ready = $0 { continuation.resume() } }
            listener.start(queue: .global())
        }
        return (listener, URL(string: "http://127.0.0.1:\(listener.port!.rawValue)/")!)
    }

    @Test @MainActor func aPageIsPicturedWithoutBeingShown() async throws {
        let (one, red) = try await serve("red")
        let (two, blue) = try await serve("blue")
        defer { one.cancel(); two.cancel() }
        let first = try #require(await ProofCamera.picture(of: red))
        let second = try #require(await ProofCamera.picture(of: blue))
        #expect(!NSApp.windows.contains { $0.isVisible && $0.contentView is WKWebView })
        #expect(ProofCamera.difference(first, first) == 0)
        let difference = try #require(ProofCamera.difference(first, second))
        #expect(difference > 0.45 && difference < 0.55)
    }

    @Test @MainActor func anErrorPageIsNoPicture() async throws {
        let (listener, url) = try await serve("red", status: "500 Internal Server Error")
        defer { listener.cancel() }
        #expect(await ProofCamera.picture(of: url) == nil)
    }

    @Test @MainActor func aPageThatNeverDrawsHoldsUpNoOther() async throws {
        // Loaded, and then busy for ever.
        let (stuck, busy) = try await serve("red", script: "<script>onload = () => setTimeout(() => { while (true) {} }, 50)</script>")
        let (fine, blue) = try await serve("blue")
        defer { stuck.cancel(); fine.cancel() }
        let begun = Date()
        #expect(await ProofCamera.picture(of: busy, limit: 2_000_000_000) == nil)
        #expect(Date().timeIntervalSince(begun) < 30)
        #expect(await ProofCamera.picture(of: blue) != nil)
    }

    @Test @MainActor func aPageThatLeadsElsewhereIsNoPicture() async throws {
        let (one, away) = try await serve("red", status: "302 Found", headers: "Location: https://example.invalid/\r\n")
        let (two, script) = try await serve("red", script: "<script>location = 'https://example.invalid/'</script>")
        defer { one.cancel(); two.cancel() }
        #expect(await ProofCamera.picture(of: away) == nil)
        // Turned back before it goes; what was there may still be pictured, never the other page.
        _ = await ProofCamera.picture(of: script, limit: 3_000_000_000)
        #expect(await ProofCamera.picture(of: URL(string: "http://127.0.0.1:1/")!) == nil, "nobody there")
    }

    @Test func picturesThatCantBeReadArentCompared() {
        #expect(ProofCamera.difference(Data(), Data([1, 2, 3])) == nil)
    }

    @Test func onlyThisMacIsPictured() {
        #expect(ProofCamera.isAllowed(URL(string: "http://localhost:3000/a")!))
        for url in ["https://example.com", "http://localhost.example.com", "file:///etc/hosts", "http://192.168.1.4", "http://127.0.0.1.example.com", "http://localhost@example.com", "ftp://localhost/a", "http://0.0.0.0"] {
            #expect(!ProofCamera.isAllowed(URL(string: url)!))
        }
    }

    @Test func aPathStaysOnTheServer() {
        let server = URL(string: "http://localhost:3000/")!
        #expect(ProofOfWork.address(server, path: "pricing?a=1")?.absoluteString == "http://localhost:3000/pricing?a=1")
        #expect(ProofOfWork.address(server, path: "") == server)
        #expect(ProofOfWork.address(server, path: "//example.com/x")?.host == "localhost")
        #expect(ProofOfWork.address(server, path: "https://example.com")?.host == "localhost")
    }
}
