import Foundation
import Testing

@testable import Ghostty

/// The scope file Tellurion writes for a new engagement, against what release 2.2.2 writes
/// and reads.
struct DecepticonScopeFileTests {
    private static func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text) ?? .distantPast }

    /// `plan/roe.json` as 2.2.2's launcher writes it for a new engagement (two spaces, a
    /// last newline), from its `direct_scope.go`.
    private static let launchers = """
    {
      "engagement_name": "acme-web",
      "machine_enforcement": {
        "in_scope": [
          "app.example.com",
          "10.0.0.0/24"
        ],
        "out_of_scope": [
          "admin.example.com"
        ],
        "authorized_windows": [
          {
            "start": "2026-12-29T10:00:00Z",
            "end": "2027-01-05T10:00:00Z"
          }
        ]
      }
    }

    """

    @Test func theFileIsByteForByteWhatTheLauncherWrites() throws {
        let data = try #require(DecepticonScope.document(name: "acme-web", targets: ["app.example.com", "10.0.0.0/24"],
                                                         exclusions: ["admin.example.com"],
                                                         from: Self.date("2026-12-29T10:00:00Z"), until: Self.date("2027-01-05T10:00:00Z")))
        #expect(String(decoding: data, as: UTF8.self) == Self.launchers)
        // Nothing out of scope is an empty list, as the launcher writes it, not a missing key.
        let none = try #require(DecepticonScope.document(name: "lab", targets: ["a.example.com"], exclusions: [],
                                                         from: Self.date("2026-12-29T10:00:00Z"), until: Self.date("2026-12-29T12:00:00Z")))
        #expect(String(decoding: none, as: UTF8.self).contains("    \"out_of_scope\": [],\n"))
        #expect(try JSONSerialization.jsonObject(with: none) is [String: Any])
    }

    @Test func nothingIsWrittenThatCouldBreakOutOfItsString() {
        let from = Self.date("2026-12-29T10:00:00Z"), until = Self.date("2026-12-29T12:00:00Z")
        for bad in ["a\"b.example.com", "a\\b", "a b", "a\nb", "*.example.com", "", "ü.example.com"] {
            #expect(DecepticonScope.document(name: "lab", targets: [bad], exclusions: [], from: from, until: until) == nil, "\(bad)")
            #expect(DecepticonScope.document(name: "lab", targets: ["a.example.com"], exclusions: [bad], from: from, until: until) == nil)
        }
        #expect(DecepticonScope.document(name: "../lab", targets: ["a.example.com"], exclusions: [], from: from, until: until) == nil)
        #expect(DecepticonScope.document(name: "lab", targets: [], exclusions: [], from: from, until: until) == nil)
        #expect(DecepticonScope.document(name: "lab", targets: ["a.example.com"], exclusions: [], from: until, until: from) == nil)
    }

    private func mode(_ url: URL) throws -> Int {
        (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int ?? 0) & 0o777
    }

    @Test func itIsMadePrivateAndReadBackAsWhatWasGiven() throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        try FileManager.default.createDirectory(at: fake.home, withIntermediateDirectories: true)
        let now = DecepticonFake.fixedNow
        let written = try DecepticonScope.create(name: "lab", targets: ["staging.example.com", "10.0.0.0/24"],
                                                 exclusions: ["payments.example.com"], hours: 2, home: fake.home, now: now)
        // As 2.2.2 makes them: folders 0700, the file 0600.
        let root = fake.home.appendingPathComponent("workspace/lab")
        #expect(try mode(fake.home.appendingPathComponent("workspace")) == 0o700)
        #expect(try mode(root) == 0o700)
        #expect(try mode(root.appendingPathComponent("plan")) == 0o700)
        #expect(try mode(root.appendingPathComponent("plan/roe.json")) == 0o600)
        #expect(written.madeFolder)
        #expect(written.until == now.addingTimeInterval(7200))
        #expect(DecepticonScope.holds(written, name: "lab", home: fake.home))
        // What Decepticon enforces is the list given, entry for entry, in its order.
        let scope = try #require(DecepticonScope.read(name: "lab", home: fake.home))
        #expect(scope.targets == ["staging.example.com", "10.0.0.0/24"])
        #expect(scope.exclusions == ["payments.example.com"])
        // The time limit is in the file: it holds with Tellurion closed.
        #expect(scope.windows == [DateInterval(start: now.addingTimeInterval(-DecepticonScope.clockSlack), end: now.addingTimeInterval(7200))])
        #expect(scope.authorized(at: now) && scope.authorized(at: now.addingTimeInterval(7199)))
        #expect(!scope.authorized(at: now.addingTimeInterval(7200)))
        #expect(scope.until(at: now) == now.addingTimeInterval(7200))
        #expect(scope.until(at: now.addingTimeInterval(8000)) == nil)
    }

    @Test func anExistingScopeIsNeverWrittenOver() throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        try FileManager.default.createDirectory(at: fake.home, withIntermediateDirectories: true)
        let first = try DecepticonScope.create(name: "lab", targets: ["a.example.com"], exclusions: [], hours: 1, home: fake.home,
                                               now: DecepticonFake.fixedNow)
        #expect(throws: (any Error).self) {
            try DecepticonScope.create(name: "lab", targets: ["b.example.com"], exclusions: [], hours: 1, home: fake.home)
        }
        #expect(DecepticonScope.holds(first, name: "lab", home: fake.home))
        // A folder with anything in it is someone's engagement: not Tellurion's to add a scope to.
        let other = fake.home.appendingPathComponent("workspace/other/findings")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        #expect(throws: (any Error).self) {
            try DecepticonScope.create(name: "other", targets: ["b.example.com"], exclusions: [], hours: 1, home: fake.home)
        }
        #expect(!DecepticonScope.exists(name: "other", home: fake.home))
        #expect(DecepticonScope.taken(name: "other", home: fake.home))
        // An empty one, as a failed launch of an earlier build left, is taken up and made private.
        let empty = fake.home.appendingPathComponent("workspace/empty")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        #expect(!DecepticonScope.taken(name: "empty", home: fake.home))
        let third = try DecepticonScope.create(name: "empty", targets: ["b.example.com"], exclusions: [], hours: 1, home: fake.home)
        #expect(!third.madeFolder)
        #expect(try mode(empty) == 0o700)
    }

    @Test func nothingIsWrittenThroughALink() throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        let elsewhere = fake.root.appendingPathComponent("elsewhere")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: fake.home.appendingPathComponent("workspace"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: fake.home.appendingPathComponent("workspace/linked"), withDestinationURL: elsewhere)
        #expect(throws: (any Error).self) {
            try DecepticonScope.create(name: "linked", targets: ["a.example.com"], exclusions: [], hours: 1, home: fake.home)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path).isEmpty)
        // The workspace folder itself as a link.
        let second = try DecepticonFake()
        defer { second.remove() }
        try FileManager.default.createDirectory(at: second.home, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: second.home.appendingPathComponent("workspace"), withDestinationURL: elsewhere)
        #expect(throws: (any Error).self) {
            try DecepticonScope.create(name: "lab", targets: ["a.example.com"], exclusions: [], hours: 1, home: second.home)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path).isEmpty)
    }

    @Test func whatAFailedLaunchMadeIsTakenAwayOnlyWhileItIsStillThat() throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        try FileManager.default.createDirectory(at: fake.home, withIntermediateDirectories: true)
        func make(_ name: String) throws -> DecepticonScope.Written {
            try DecepticonScope.create(name: name, targets: ["a.example.com"], exclusions: [], hours: 1, home: fake.home)
        }
        func there(_ path: String) -> Bool { FileManager.default.fileExists(atPath: fake.home.appendingPathComponent(path).path) }
        // Untouched: gone, and the name is free again.
        DecepticonScope.discard(try make("gone"), name: "gone", home: fake.home)
        #expect(!there("workspace/gone"))
        // Something else in the folder by now: all of it stays.
        let kept = try make("kept")
        try "x".write(to: fake.home.appendingPathComponent("workspace/kept/notes.txt"), atomically: true, encoding: .utf8)
        DecepticonScope.discard(kept, name: "kept", home: fake.home)
        #expect(there("workspace/kept/plan/roe.json") && there("workspace/kept/notes.txt"))
        // The file is no longer what was written: it stays.
        let changed = try make("changed")
        try "{}".write(to: fake.home.appendingPathComponent("workspace/changed/plan/roe.json"), atomically: true, encoding: .utf8)
        #expect(!DecepticonScope.holds(changed, name: "changed", home: fake.home))
        DecepticonScope.discard(changed, name: "changed", home: fake.home)
        #expect(there("workspace/changed/plan/roe.json"))
        // A folder that was there before the launch is not Tellurion's to remove.
        try FileManager.default.createDirectory(at: fake.home.appendingPathComponent("workspace/before"), withIntermediateDirectories: true)
        DecepticonScope.discard(try make("before"), name: "before", home: fake.home)
        #expect(there("workspace/before") && !there("workspace/before/plan"))
    }

    /// Release 2.2.2's own cases for how a target becomes a scope entry
    /// (`decepticon-core/tests/testdata/roe-target-vectors.json`). Where Tellurion takes a
    /// target it writes what 2.2.2 would; what it doesn't take, it refuses outright.
    @Test func targetsAreWrittenAsTheReleaseWritesThem() {
        let same: [(String, String)] = [
            ("elice.io", "elice.io"), ("api.elice.io", "api.elice.io"),
            ("https://elice.io/login?x=1", "elice.io"),
            ("10.0.0.5/24", "10.0.0.0/24"),
            ("elice.io:8443", "elice.io"),
            ("App.ELICE.io", "app.elice.io"),
        ]
        for (typed, written) in same {
            #expect(DecepticonLaunch.networkTarget(typed) == written, "\(typed)")
        }
        // 2.2.2 would reduce or keep these; Tellurion asks for them to be typed plainly.
        for refused in ["//elice.io/path", "git@github.com:org/repo.git", "[2001:db8::1]:8443", "ELICE.io.", "*.elice.io",
                        "*.", "elice..io", "*..elice.io", "lms.elice.io redash.elice.io"] {
            #expect(DecepticonLaunch.networkTarget(refused) == nil, "\(refused)")
        }
        // "elice.io, api.elice.io" in one field is two entries, as 2.2.2 splits it.
        var form = DecepticonFake.form()
        form.target = "elice.io, api.elice.io"
        form.alsoInScope = "ELICE.io\n10.0.0.5/24"
        #expect(form.targets == ["elice.io", "api.elice.io", "10.0.0.0/24"])
    }

    @Test func aRangeIsWrittenByItsNetworksAddress() {
        #expect(DecepticonLaunch.canonicalRange("10.0.0.5/24") == "10.0.0.0/24")
        #expect(DecepticonLaunch.canonicalRange("192.168.1.77/32") == "192.168.1.77/32")
        #expect(DecepticonLaunch.canonicalRange("172.16.99.1/12") == "172.16.0.0/12")
        #expect(DecepticonLaunch.canonicalRange("10.1.2.3/0") == "0.0.0.0/0")
        #expect(DecepticonLaunch.canonicalRange("2001:DB8::5/32") == "2001:db8::/32")
        #expect(DecepticonLaunch.networkTarget("2001:db8:0:1::9/64") == "2001:db8:0:1::/64")
        #expect(DecepticonLaunch.canonicalRange("10.0.0.5/33") == nil)
        #expect(DecepticonLaunch.canonicalRange("example.com/24") == nil)
    }

    @Test func entriesWrittenAsObjectsAreShownToo() throws {
        // 2.2.2 reads an entry as a string or as {"target": …, "type": …}.
        let text = #"{"machine_enforcement":{"in_scope":["a.example.com",{"target":"10.0.0.0/8","type":"cidr"}],"out_of_scope":[{"target":"b.example.com"}]}}"#
        let scope = try #require(DecepticonScope.parse(Data(text.utf8)))
        #expect(scope.targets == ["a.example.com", "10.0.0.0/8"])
        #expect(scope.exclusions == ["b.example.com"])
        #expect(scope.windows.isEmpty && scope.authorized())
    }

    @Test func anEntryTheReleaseSkipsIsShownAsNotEnforced() throws {
        // 2.2.2's _parse_rules takes a string or an object with a "target"; any other object
        // is skipped without a word. A hand-written file with both kinds:
        let text = #"{"machine_enforcement":{"in_scope":["a.example.com",{"pattern":"*.example.org","kind":"domain-glob"}],"out_of_scope":[{"pattern":"admin.example.com"},{"target":"b.example.com"},{"target":null,"pattern":"c.example.com"}]}}"#
        let scope = try #require(DecepticonScope.parse(Data(text.utf8)))
        // What counts is what 2.2.2 reads; the rest is kept, and shown marked.
        #expect(scope.targets == ["a.example.com"] && scope.exclusions == ["b.example.com"])
        #expect(scope.ignoredTargets == ["*.example.org"])
        #expect(scope.ignoredExclusions == ["admin.example.com", "c.example.com"])
        #expect(scope.hasIgnored)
        #expect(DecepticonScope.shown(scope.exclusions, ignored: scope.ignoredExclusions) == [
            "b.example.com", "admin.example.com  (Not enforced by Decepticon 2.2.2)", "c.example.com  (Not enforced by Decepticon 2.2.2)",
        ])
        #expect(DecepticonScope.ignoredNote.contains("an exclusion written that way does not hold"))
        // A target in a form 2.2.2 skips is no target: with only such, there is no scope.
        #expect(DecepticonScope.parse(Data(#"{"machine_enforcement":{"in_scope":[{"pattern":"a.example.com"}]}}"#.utf8)) == nil)
        // An object's "target" is what 2.2.2 uses, whatever else it holds; one that isn't text is refused.
        let both = try #require(DecepticonScope.parse(Data(#"{"machine_enforcement":{"in_scope":[{"target":"a.example.com","pattern":"z.example.com"}]}}"#.utf8)))
        #expect(both.targets == ["a.example.com"] && !both.hasIgnored)
        #expect(DecepticonScope.parse(Data(#"{"machine_enforcement":{"in_scope":["a.example.com",{"target":5,"pattern":"z.example.com"}]}}"#.utf8)) == nil)
        // A file that changes only in such an entry is still a changed scope.
        let other = try #require(DecepticonScope.parse(Data(text.replacingOccurrences(of: "admin.", with: "ops.").utf8)))
        #expect(other != scope)
        // Reading changes nothing in the file.
        let fake = try DecepticonFake()
        defer { fake.remove() }
        let file = fake.home.appendingPathComponent("workspace/lab/plan/roe.json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        #expect(DecepticonScope.read(name: "lab", home: fake.home) == scope)
        #expect(try Data(contentsOf: file) == Data(text.utf8))
    }

    @Test func whatTellurionWritesHasNoEntryTheReleaseSkips() throws {
        let data = try #require(DecepticonScope.document(name: "lab", targets: ["a.example.com", "10.0.0.0/24"], exclusions: ["b.example.com"],
                                                         from: Date(timeIntervalSince1970: 1_798_538_400), until: Date(timeIntervalSince1970: 1_798_545_600)))
        let rules = try #require((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["machine_enforcement"] as? [String: Any])
        // Every entry is a plain string, the first of the two forms 2.2.2 reads.
        #expect(rules["in_scope"] as? [String] == ["a.example.com", "10.0.0.0/24"])
        #expect(rules["out_of_scope"] as? [String] == ["b.example.com"])
        #expect(!String(decoding: data, as: UTF8.self).contains("\"pattern\""))
        let scope = try #require(DecepticonScope.parse(data))
        #expect(!scope.hasIgnored && scope.targets == ["a.example.com", "10.0.0.0/24"] && scope.exclusions == ["b.example.com"])
    }

    @Test func onlyWindowsTheReleaseWouldCountAreCounted() throws {
        let text = """
        {"machine_enforcement":{"in_scope":["a.example.com"],"authorized_windows":[
          {"start":"2026-12-29T10:00:00Z","end":"2026-12-29T12:00:00Z"},
          ["2026-12-30T10:00:00+00:00","2026-12-30T11:00:00+00:00"],
          {"start":"2026-12-29T12:00:00Z","end":"2026-12-29T10:00:00Z"},
          {"start":"soon","end":"later"}, 7]}}
        """
        let scope = try #require(DecepticonScope.parse(Data(text.utf8)))
        #expect(scope.windows.count == 2)
        #expect(scope.authorized(at: Self.date("2026-12-29T11:00:00Z")))
        #expect(!scope.authorized(at: Self.date("2026-12-29T12:00:00Z")))
        #expect(scope.authorized(at: Self.date("2026-12-30T10:30:00Z")))
        #expect(scope.until(at: Self.date("2026-12-30T10:30:00Z")) == Self.date("2026-12-30T11:00:00Z"))
    }
}
