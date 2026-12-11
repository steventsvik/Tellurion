import Foundation
import Testing
@testable import Ghostty

/// Codex's first dev server in a project is asked about; "Always in This Project" is kept
/// for that project and what's inside it, and nothing wider.
struct LocalhostCodexConsentTests {
    @Test func anApprovalCoversTheProjectAndWhatIsInside() {
        let approved = ["/work/site"]
        #expect(LocalhostCodexConsent.covers(approved, folder: "/work/site"))
        #expect(LocalhostCodexConsent.covers(approved, folder: "/work/site/web"))
        #expect(!LocalhostCodexConsent.covers(approved, folder: "/work/site-two"))
        #expect(!LocalhostCodexConsent.covers(approved, folder: "/work"))
        #expect(!LocalhostCodexConsent.covers([], folder: "/work/site"))
    }

    @Test func theTopOfTheDiskNeverCoversEverything() {
        #expect(!LocalhostCodexConsent.covers(["/"], folder: "/work/site"))
        #expect(!LocalhostCodexConsent.covers([""], folder: "/work/site"))
    }

    @Test func approvingIsRememberedAndTheHomeFolderIsNot() throws {
        let name = "consent-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(name).path
        try FileManager.default.createDirectory(atPath: folder + "/web", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        #expect(!LocalhostCodexConsent.isApproved(folder, defaults: defaults))
        LocalhostCodexConsent.approve(folder, defaults: defaults)
        #expect(LocalhostCodexConsent.isApproved(folder, defaults: defaults))
        #expect(LocalhostCodexConsent.isApproved(folder + "/web", defaults: defaults))
        LocalhostCodexConsent.approve(NSHomeDirectory(), defaults: defaults)
        #expect(!LocalhostCodexConsent.isApproved(NSHomeDirectory(), defaults: defaults))
    }
}
