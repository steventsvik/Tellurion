#if os(macOS)
import Foundation

extension BoardController {
    /// Pauses or resumes tiles (all of them when `ids` is nil). Paused tiles show it in their
    /// title bar; closing one continues it first so it can quit.
    func setPaused(_ paused: Bool, _ ids: [UUID]? = nil) {
        let targets = Set(ids ?? model.surfaces.map(\.id)).intersection(model.surfaces.map(\.id))
        let changing = paused ? targets.subtracting(model.paused) : targets.intersection(model.paused)
        guard !changing.isEmpty else { return }
        if paused { model.paused.formUnion(changing) } else { model.paused.subtract(changing) }
        BoardPause.queue.async { BoardPause.set(paused, surfaces: changing) }
    }
}
#endif
