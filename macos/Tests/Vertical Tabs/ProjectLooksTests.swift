import Foundation
import Testing

@testable import Ghostty

struct ProjectLooksTests {
    private func store() -> (ProjectLooks, UserDefaults, String) {
        let name = "looks-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        return (ProjectLooks(defaults: defaults), defaults, name)
    }

    @Test func anIconAndColorAreKeptAndComeBack() {
        let (looks, defaults, name) = store()
        defer { defaults.removePersistentDomain(forName: name) }
        looks.setIcon("cart.fill", for: "/work/shop")
        looks.setTint(.pink, for: "/work/shop")
        #expect(looks.look(for: "/work/shop") == .init(icon: "cart.fill", tint: .pink))
        #expect(looks.look(for: "/work/other").isPlain)
        #expect(ProjectLooks(defaults: defaults).look(for: "/work/shop") == .init(icon: "cart.fill", tint: .pink))
        looks.reset("/work/shop")
        #expect(looks.looks.isEmpty)
        #expect(ProjectLooks(defaults: defaults).looks.isEmpty)
    }

    @Test func onlyAnIconOnTheListIsEverKept() {
        let (looks, defaults, name) = store()
        defer { defaults.removePersistentDomain(forName: name) }
        looks.setIcon("trash.fill", for: "/work/shop")
        #expect(looks.looks.isEmpty)
        defaults.set([["id": "/a", "icon": "trash.fill", "color": "mauve"], ["id": "/b", "icon": "globe"]], forKey: ProjectLooks.key)
        let read = ProjectLooks(defaults: defaults)
        #expect(read.looks == ["/b": .init(icon: "globe", tint: nil)])
    }

    @Test func theOldestGoWhenThereAreTooMany() {
        let (looks, defaults, name) = store()
        defer { defaults.removePersistentDomain(forName: name) }
        for index in 0...ProjectLooks.most { looks.setTint(.blue, for: "/p/\(index)") }
        #expect(looks.looks.count == ProjectLooks.most)
        #expect(looks.look(for: "/p/0").isPlain)
        #expect(looks.look(for: "/p/\(ProjectLooks.most)").tint == .blue)
    }
}
