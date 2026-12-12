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

    @Test func anOddRecordIsReadSafelyOrNotAtAll() throws {
        func parse(_ fields: String) -> SimulatorAttachment? {
            SimulatorAttachment.parse(Data(#"{"root": "/work/shop", "udid": "\#(udid)"\#(fields)}"#.utf8))
        }
        // The name is only shown, so it's made showable instead of refused.
        #expect(parse("")?.name == "Simulator")
        #expect(parse(#", "name": """#)?.name == "Simulator")
        #expect(parse(#", "name": "  \n ""#)?.name == "Simulator")
        #expect(parse(#", "name": 7"#)?.name == "Simulator")
        #expect(parse(#", "name": "iPad\u001b[31m \u202eorP""#)?.name == "iPad[31m orP")
        #expect(parse(#", "name": "\#(String(repeating: "n", count: 500))""#)?.name.count == 60)
        // The id goes to a command: lower case is fine, anything around it is not.
        #expect(SimulatorAttachment.parse(Data(#"{"root": "/w", "udid": "\#(udid.lowercased())"}"#.utf8)) != nil)
        for bad in [" " + udid, udid + "\\n", udid + " --type=png", "booted", ""] {
            #expect(SimulatorAttachment.parse(Data(#"{"root": "/w", "udid": "\#(bad)"}"#.utf8)) == nil, "\(bad)")
        }
        #expect(SimulatorAttachment.parse(Data(#"{"root": 5, "udid": "\#(udid)"}"#.utf8)) == nil)
        #expect(SimulatorAttachment.parse(Data(#"[{"root": "/w", "udid": "\#(udid)"}]"#.utf8)) == nil)
        #expect(SimulatorAttachment.parse(Data()) == nil)
        #expect(parse(#", "pad": "\#(String(repeating: "x", count: 5000))""#) == nil)
    }

    @Test func foldersAreComparedAsTheDiskHasThem() throws {
        let files = FileManager.default
        let base = files.temporaryDirectory.appendingPathComponent("sim-" + UUID().uuidString).path
        defer { try? files.removeItem(atPath: base) }
        for folder in ["sim", "shop"] { try files.createDirectory(atPath: base + "/" + folder, withIntermediateDirectories: true) }
        try files.createSymbolicLink(atPath: base + "/alias", withDestinationPath: base + "/shop")
        try Data(#"{"root": "\#(base)/alias", "udid": "\#(udid)"}"#.utf8).write(to: URL(fileURLWithPath: base + "/sim/a.json"))
        // A record that isn't a record, a folder with a record's name, and a file that isn't JSON by name.
        try files.createDirectory(atPath: base + "/sim/folder.json", withIntermediateDirectories: true)
        try Data(#"{"root": "\#(base)/shop", "udid": "nope"}"#.utf8).write(to: URL(fileURLWithPath: base + "/sim/0.json"))
        try Data(#"{"root": "\#(base)/shop", "udid": "\#(udid)"}"#.utf8).write(to: URL(fileURLWithPath: base + "/sim/z.txt"))
        #expect(SimulatorAttachment.find(for: base + "/shop", in: base + "/sim")?.udid == udid)
        #expect(SimulatorAttachment.find(for: base + "/alias", in: base + "/sim")?.udid == udid)
        // The project's folder is gone: nothing matches, nothing crashes.
        try files.removeItem(atPath: base + "/shop")
        #expect(SimulatorAttachment.find(for: base + "/other", in: base + "/sim") == nil)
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
