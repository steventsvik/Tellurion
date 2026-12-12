#if os(macOS)
import AppKit
import SwiftUI
import os

/// The icon and color you gave a project, from its header's menu in the sidebar. Kept in
/// the app's preferences by the project's folder; a project without one looks as before.
final class ProjectLooks: ObservableObject {
    static let shared = ProjectLooks()
    static let key = "TellurionProjectLooks"
    /// The folder every project wears until you pick something else.
    static let standardIcon = "folder.fill"

    struct Look: Equatable {
        var icon: String?
        var tint: Tint?
        var isPlain: Bool { icon == nil && tint == nil }
    }

    enum Tint: String, CaseIterable, Identifiable {
        case red, orange, yellow, green, cyan, blue, violet, pink

        var id: String { rawValue }
        var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

        var color: Color {
            switch self {
            case .red: return Color(red: 1.00, green: 0.42, blue: 0.40)
            case .orange: return Color(red: 1.00, green: 0.66, blue: 0.25)
            case .yellow: return Color(red: 0.98, green: 0.85, blue: 0.30)
            case .green: return Color(red: 0.35, green: 0.90, blue: 0.55)
            case .cyan: return Color(red: 0.20, green: 0.83, blue: 0.93)
            case .blue: return Color(red: 0.40, green: 0.60, blue: 1.00)
            case .violet: return Color(red: 0.62, green: 0.45, blue: 1.00)
            case .pink: return Color(red: 1.00, green: 0.45, blue: 0.70)
            }
        }

        /// A filled dot for a menu, which shows an image's own colors.
        var swatch: NSImage {
            let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
                NSColor(self.color).setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
                return true
            }
            image.isTemplate = false
            return image
        }
    }

    struct Icon: Identifiable, Equatable {
        let symbol: String
        let title: String
        var id: String { symbol }
    }

    /// What a project can wear. Only these are ever drawn, whatever the preferences hold.
    static let icons: [Icon] = [
        Icon(symbol: "globe", title: "Website"), Icon(symbol: "cart.fill", title: "Shop"),
        Icon(symbol: "iphone", title: "Phone app"), Icon(symbol: "desktopcomputer", title: "Desktop app"),
        Icon(symbol: "terminal.fill", title: "Command line"), Icon(symbol: "server.rack", title: "Server"),
        Icon(symbol: "cylinder.split.1x2.fill", title: "Database"), Icon(symbol: "cloud.fill", title: "Cloud"),
        Icon(symbol: "shippingbox.fill", title: "Package"), Icon(symbol: "cpu.fill", title: "Chip"),
        Icon(symbol: "wrench.and.screwdriver.fill", title: "Tools"), Icon(symbol: "hammer.fill", title: "Build"),
        Icon(symbol: "flask.fill", title: "Experiment"), Icon(symbol: "gamecontroller.fill", title: "Game"),
        Icon(symbol: "paintbrush.fill", title: "Design"), Icon(symbol: "book.fill", title: "Docs"),
        Icon(symbol: "chart.bar.fill", title: "Data"), Icon(symbol: "lock.fill", title: "Security"),
        Icon(symbol: "briefcase.fill", title: "Work"), Icon(symbol: "house.fill", title: "Home"),
        Icon(symbol: "bolt.fill", title: "Bolt"), Icon(symbol: "star.fill", title: "Star"),
        Icon(symbol: "heart.fill", title: "Heart"), Icon(symbol: "leaf.fill", title: "Leaf"),
    ]

    /// The most projects remembered; past it the ones set longest ago go.
    static let most = 300

    @Published private(set) var looks: [String: Look] = [:]
    private var order: [String] = []
    private let defaults: UserDefaults
    /// The colors by project, for `LocalhostProject.color`, which is asked from any thread.
    private static let tints = OSAllocatedUnfairLock(initialState: [String: Tint]())
    /// A folder as given to its project's id: `realpath` is too slow to ask on every draw.
    private static let ids = OSAllocatedUnfairLock(uncheckedState: BoundedCache<String, String>(limit: 256))

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        for entry in defaults.array(forKey: Self.key) as? [[String: String]] ?? [] {
            guard let id = entry["id"], looks[id] == nil else { continue }
            let look = Look(icon: entry["icon"].flatMap(Self.known), tint: entry["color"].flatMap(Tint.init(rawValue:)))
            guard !look.isPlain else { continue }
            looks[id] = look
            order.append(id)
        }
        if defaults === UserDefaults.standard { publish() }
    }

    private static func known(_ symbol: String) -> String? { icons.contains { $0.symbol == symbol } ? symbol : nil }

    func look(for id: String) -> Look { looks[id] ?? Look() }

    func setIcon(_ symbol: String?, for id: String) {
        var look = look(for: id)
        look.icon = symbol.flatMap(Self.known)
        set(look, for: id)
    }

    func setTint(_ tint: Tint?, for id: String) {
        var look = look(for: id)
        look.tint = tint
        set(look, for: id)
    }

    func reset(_ id: String) { set(Look(), for: id) }

    private func set(_ look: Look, for id: String) {
        guard look != self.look(for: id) else { return }
        order.removeAll { $0 == id }
        if look.isPlain {
            looks[id] = nil
        } else {
            looks[id] = look
            order.append(id)
            for old in order.prefix(max(0, order.count - Self.most)) { looks[old] = nil }
            order = Array(order.suffix(Self.most))
        }
        defaults.set(order.compactMap { id -> [String: String]? in
            guard let look = looks[id] else { return nil }
            var entry = ["id": id]
            entry["icon"] = look.icon
            entry["color"] = look.tint?.rawValue
            return entry
        }, forKey: Self.key)
        if defaults === UserDefaults.standard { publish() }
    }

    private func publish() {
        let chosen = looks.compactMapValues(\.tint)
        Self.tints.withLock { $0 = chosen }
    }

    /// The color chosen for the project in `root`, if one was. Safe from any thread.
    static func tint(root: String) -> Tint? {
        guard tints.withLock({ !$0.isEmpty }) else { return nil }
        let id = ids.withLockUnchecked { $0.peek(root) } ?? {
            let id = ProjectPath.canonical(root)
            ids.withLockUnchecked { $0[root] = id }
            return id
        }()
        return tints.withLock { $0[id] }
    }
}

/// A project's icon in its color, or the plain folder.
struct ProjectIcon: View {
    let look: ProjectLooks.Look

    var body: some View {
        Image(systemName: look.icon ?? ProjectLooks.standardIcon)
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(look.tint?.color ?? Tellurion.muted)
            .frame(width: 14)
            .accessibilityHidden(true)
    }
}

/// "Icon" and "Color" for a project's menu, with a tick on what it has now.
struct ProjectLookMenu: View {
    let id: String
    @ObservedObject private var looks = ProjectLooks.shared

    var body: some View {
        let look = looks.look(for: id)
        Picker("Icon", selection: Binding(get: { look.icon ?? "" }, set: { looks.setIcon($0.isEmpty ? nil : $0, for: id) })) {
            Label("Folder", systemImage: ProjectLooks.standardIcon).tag("")
            Divider()
            ForEach(ProjectLooks.icons) { Label($0.title, systemImage: $0.symbol).tag($0.symbol) }
        }
        .pickerStyle(.menu)
        Picker("Color", selection: Binding(get: { look.tint?.rawValue ?? "" },
                                           set: { looks.setTint(ProjectLooks.Tint(rawValue: $0), for: id) })) {
            Text("None").tag("")
            Divider()
            ForEach(ProjectLooks.Tint.allCases) { tint in
                Label { Text(tint.title) } icon: { Image(nsImage: tint.swatch) }.tag(tint.rawValue)
            }
        }
        .pickerStyle(.menu)
        if !look.isPlain {
            Button("Reset Icon and Color") { looks.reset(id) }
        }
    }
}
#endif
