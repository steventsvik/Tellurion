import Foundation
import Testing
@testable import Ghostty

struct SimulatorPaneTests {
    private let udid = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"

    @Test func onlyASimulatorsIdPasses() {
        #expect(SimulatorAttachment.isUDID(udid))
        #expect(!SimulatorAttachment.isUDID("booted"))
        #expect(!SimulatorAttachment.isUDID(udid + " --help"))
        #expect(!SimulatorAttachment.isUDID("AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEE; rm"))
        #expect(!SimulatorAttachment.isUDID(""))
    }

    @Test func aRecordIsReadAndABadOneIsNot() throws {
        let good = Data(#"{"root": "/work/shop", "udid": "\#(udid)", "name": "iPhone 16 (iOS 18.2)\nmore"}"#.utf8)
        let found = try #require(SimulatorAttachment.parse(good))
        #expect(found.root == "/work/shop")
        #expect(found.udid == udid)
        #expect(found.name == "iPhone 16 (iOS 18.2)more")
        #expect(SimulatorAttachment.parse(Data(#"{"root": "/work/shop", "udid": "-x"}"#.utf8)) == nil)
        #expect(SimulatorAttachment.parse(Data(#"{"root": "shop", "udid": "\#(udid)"}"#.utf8)) == nil)
        #expect(SimulatorAttachment.parse(Data("nonsense".utf8)) == nil)
    }

    @Test func aProjectFindsItsOwnDevice() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("sim-" + UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: base) }
        for folder in ["sim", "shop", "ledger"] { try FileManager.default.createDirectory(atPath: base + "/" + folder, withIntermediateDirectories: true) }
        try Data(#"{"root": "\#(base)/shop", "udid": "\#(udid)", "name": "iPhone 16"}"#.utf8).write(to: URL(fileURLWithPath: base + "/sim/a.json"))
        try Data("junk".utf8).write(to: URL(fileURLWithPath: base + "/sim/b.json"))
        #expect(SimulatorAttachment.find(for: base + "/shop", in: base + "/sim")?.udid == udid)
        #expect(SimulatorAttachment.find(for: base + "/shop/", in: base + "/sim")?.udid == udid)
        #expect(SimulatorAttachment.find(for: base + "/ledger", in: base + "/sim") == nil)
        #expect(SimulatorAttachment.find(for: base + "/shop", in: base + "/nowhere") == nil)
    }

    @Test func thePaneAsksOnlyForAPicture() {
        #expect(SimulatorPane.screenshotArguments(udid: udid, to: "/tmp/x.jpg") == ["simctl", "io", udid, "screenshot", "--type=jpeg", "/tmp/x.jpg"])
        #expect(WindowLayout.standard.contains(.simulator))
        #expect(LayoutBox.simulator.feature == .simulator)
    }
}
