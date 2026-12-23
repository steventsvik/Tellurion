#if os(macOS)
import Foundation

/// Short names for agent tiles ("Otto", "Ada 2"), so you can tell them apart and @mention
/// them; Restart and Duplicate in a tile's title bar.
enum BoardAgentNames {
    static let pool = ["Ada", "Otto", "Cy", "Pip", "Dax", "Maya", "Rafa", "Nova", "Iris", "Kai", "Zoe", "Leo",
                       "Mila", "Ren", "Juno", "Bex", "Box", "Lux", "Tess", "Ivo"]
    static let key = "BoardAgentNames"

    /// On unless turned off in the board's menu.
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// The next name not used on this board: the pool first, then "Ada 2", "Otto 2", …
    static func next(taken: Set<String>) -> String {
        for round in 1... {
            for name in pool {
                let candidate = round == 1 ? name : "\(name) \(round)"
                if !taken.contains(candidate) { return candidate }
            }
        }
        return "Agent"
    }
}
#endif
