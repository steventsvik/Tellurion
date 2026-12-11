import Foundation
import Testing
@testable import Ghostty

/// Taking the phone server off the tailnet (TailscaleMonitor.removal): the entry Tellurion
/// made goes whenever nothing of Tellurion's listens, and nothing else the user serves does.
struct TailscaleServeTests {
    private let phone = "http://127.0.0.1:47811"

    /// `tailscale serve status --json`, with these paths on each HTTPS port.
    private func status(_ ports: [Int: [String: String]]) throws -> TailscaleMonitor.ServeConfig {
        var tcp: [String: Any] = [:]
        var web: [String: Any] = [:]
        for (port, paths) in ports {
            tcp["\(port)"] = ["HTTPS": true]
            web["studio.example.ts.net:\(port)"] = ["Handlers": paths.mapValues { ["Proxy": $0] }]
        }
        let data = try JSONSerialization.data(withJSONObject: ["TCP": tcp, "Web": web])
        return try #require(TailscaleMonitor.ServeConfig(json: String(decoding: data, as: UTF8.self)))
    }

    @Test func theStatusIsReadPortByPort() throws {
        let config = try status([443: ["/": "http://127.0.0.1:3000/"], 8443: ["/": phone, "/docs": "http://127.0.0.1:9000"]])
        #expect(config.used == [443, 8443])
        #expect(config.roots == [443: "http://127.0.0.1:3000", 8443: phone])
        #expect(config.paths == [443: 1, 8443: 2])
        #expect(config.port(forwardingTo: phone) == 8443)
        #expect(config.port(forwardingTo: "http://127.0.0.1:1") == nil)
        // Nothing served at all is still an answer; no answer isn't.
        #expect(TailscaleMonitor.ServeConfig(json: "{}") == TailscaleMonitor.ServeConfig())
        #expect(TailscaleMonitor.ServeConfig(json: "") == nil)
        #expect(TailscaleMonitor.ServeConfig(json: "failed to connect to local Tailscale service") == nil)
    }

    @Test func theEntryTellurionMadeIsRemoved() throws {
        let config = try status([443: ["/": phone]])
        #expect(TailscaleMonitor.removal(of: 443, localPort: 47811, in: config) == ["serve", "--https=443", "off"])
        // With a trailing slash, as Tailscale may write it.
        let slashed = try status([8443: ["/": phone + "/"]])
        #expect(TailscaleMonitor.removal(of: 8443, localPort: 47811, in: slashed) == ["serve", "--https=8443", "off"])
    }

    @Test func whatTheUserServesIsNeverRemoved() throws {
        // Their own site, on the port Tellurion once used.
        let theirs = try status([443: ["/": "http://127.0.0.1:3000"]])
        #expect(TailscaleMonitor.removal(of: 443, localPort: 47811, in: theirs) == nil)
        // Tellurion's entry is on 8443; their 443 stays whatever it forwards to.
        let both = try status([443: ["/": "http://127.0.0.1:3000"], 8443: ["/": phone]])
        #expect(TailscaleMonitor.removal(of: 443, localPort: 47811, in: both) == nil)
        #expect(TailscaleMonitor.removal(of: 8443, localPort: 47811, in: both) == ["serve", "--https=8443", "off"])
        // An entry of theirs that goes to the same place: only the port Tellurion made is named,
        // and a port it never made (or made and saw replaced) names nothing.
        let twice = try status([443: ["/": phone], 10443: ["/": phone]])
        #expect(TailscaleMonitor.removal(of: 10443, localPort: 47811, in: twice) == ["serve", "--https=10443", "off"])
        #expect(TailscaleMonitor.removal(of: 8443, localPort: 47811, in: twice) == nil)
        // A path of theirs beside Tellurion's on the same port: only Tellurion's goes.
        let shared = try status([443: ["/": phone, "/docs": "http://127.0.0.1:9000"]])
        #expect(TailscaleMonitor.removal(of: 443, localPort: 47811, in: shared) == ["serve", "--https=443", "--set-path=/", "off"])
        // Only a path of theirs, nothing at "/".
        let pathOnly = try status([443: ["/docs": phone]])
        #expect(TailscaleMonitor.removal(of: 443, localPort: 47811, in: pathOnly) == nil)
        // Another port of this Mac isn't the phone server.
        let other = try status([443: ["/": "http://127.0.0.1:47812"]])
        #expect(TailscaleMonitor.removal(of: 443, localPort: 47811, in: other) == nil)
        // Nothing served.
        #expect(TailscaleMonitor.removal(of: 443, localPort: 47811, in: TailscaleMonitor.ServeConfig()) == nil)
    }
}
