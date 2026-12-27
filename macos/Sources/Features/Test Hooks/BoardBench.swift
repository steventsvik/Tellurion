#if os(macOS)
import AppKit

#if TELLURION_TEST_HOOKS
/// Test-only: `TELLURION_TEST_BENCH=<file>` measures what the board costs, on a timed script like
/// `BoardTest`'s (`<seconds since launch> <action> [args]`; actions it doesn't know are left to
/// that one, so both can play the same file). Results go to TELLURION_TEST_LOG. Times are CPU
/// time, what the thread or the app really used, so other work on the Mac hardly moves them.
///
///     cpu <label>                CPU time so far (main thread, whole app) and the memory footprint
///     dragloop <n> <dx> <dy> <steps>   drag tile n's title bar there and back, one step a frame
///     savebench <times>          a save with nothing new, and a save after a move
///     listbench <times>          listing the boards right after a save
///     closeall                   Close All Windows
///     leaveboards                what switching to Classic does to the boards, without its window
///     sketches                   the sketches Shortcuts can see, and whether waiting ones export
///     agenttick <times>          say tile 1's agent changed, that many times, 50 ms apart
@MainActor
enum BoardBench {
    private static var started = false

    static func startIfRequested() {
        guard !started, let path = TestHooks.value("TELLURION_TEST_BENCH"),
              let script = try? String(contentsOfFile: path, encoding: .utf8) else { return }
        started = true
        for line in script.split(separator: "\n") {
            let parts = line.split(separator: " ").map(String.init)
            guard parts.count >= 2, let time = Double(parts[0]) else { continue }
            DispatchQueue.main.asyncAfter(deadline: .now() + time) {
                MainActor.assumeIsolated {
                    guard let controller = BoardController.front else { return }
                    let args = Array(parts.dropFirst(2)), tiles = controller.model.surfaces
                    let tile = args.first.flatMap { Int($0) }.flatMap { tiles.indices.contains($0 - 1) ? tiles[$0 - 1] : nil }
                    run(parts[1], args, on: controller, tile: tile)
                }
            }
        }
    }

    static func run(_ action: String, _ args: [String], on controller: BoardController, tile: Ghostty.SurfaceView?) {
        let times = Int(args.first ?? "") ?? 20
        switch action {
        case "cpu":
            report(args.first ?? "")
        case "dragloop":
            guard args.count == 4, let tile, let dx = Double(args[1]), let dy = Double(args[2]), let steps = Int(args[3]) else { return }
            drag(tile, by: CGSize(width: dx, height: dy), steps: steps, on: controller)
        case "savebench":
            let same = milliseconds { for _ in 0..<times { controller.saveNow() } }
            let changed = milliseconds {
                for step in 0..<times {
                    if let id = controller.model.surfaces.first?.id, let frame = controller.model.frames[id] {
                        controller.move(id: id, to: frame.offsetBy(dx: step.isMultiple(of: 2) ? 1 : -1, dy: 0))
                    }
                    controller.saveNow()
                }
            }
            DemoDirector.note(String(format: "bench save unchanged=%.2f ms changed=%.2f ms", same / Double(times), changed / Double(times)))
        case "listbench":
            var total = 0.0
            for _ in 0..<times {
                if let id = controller.model.surfaces.first?.id, let frame = controller.model.frames[id] {
                    controller.move(id: id, to: frame.offsetBy(dx: 1, dy: 0))
                }
                controller.saveNow()
                total += milliseconds { _ = BoardStore.all() }
            }
            DemoDirector.note(String(format: "bench list after save=%.2f ms", total / Double(times)))
        case "agenttick":
            guard let surface = controller.model.surfaces.first else { return }
            for step in 0..<times {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05 * Double(step)) {
                    NotificationCenter.default.post(name: VerticalTabsAgents.didChange, object: surface)
                }
            }
        case "closeall":
            (NSApp.delegate as? AppDelegate)?.closeAllWindows(nil)
        case "leaveboards":
            _ = Board.leave(BoardController.all)
        case "sketches":
            let waiting = SketchQuery.waiting().map { "\($0.board.name)/\($0.sketch.title) \(BoardController.export($0.sketch, appearance: nil)?.pathExtension ?? "failed")" }
            DemoDirector.note("bench sketches live=\(SketchQuery.open().count) waiting=[\(waiting.joined(separator: ", "))]")
        default:
            break
        }
    }

    /// The title bar's own mouse handlers, called a frame apart: no window has to be in front, and
    /// the pointer isn't moved.
    private static func drag(_ tile: Ghostty.SurfaceView, by delta: CGSize, steps: Int, on controller: BoardController) {
        guard let window = controller.window, let frame = controller.model.frames[tile.id],
              let document = controller.canvas?.documentView,
              let node = document.subviews.compactMap({ $0 as? BoardTileView }).first(where: { $0.surface === tile }) else { return }
        let start = document.convert(CGPoint(x: frame.midX, y: frame.minY + 12), to: nil)
        func event(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        guard let down = event(.leftMouseDown, start) else { return }
        node.mouseDown(with: down)
        let main = threadTime(), app = processTime()
        for step in 1...steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(step) / 60) {
                // There and back, so the tile ends where it was.
                let t = 1 - abs(CGFloat(step) / CGFloat(steps) * 2 - 1)
                let point = CGPoint(x: start.x + delta.width * t, y: start.y + delta.height * t)
                if let move = event(.leftMouseDragged, point) { node.mouseDragged(with: move) }
                guard step == steps else { return }
                // After what the last step set off.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    DemoDirector.note(String(format: "bench drag steps=%d main=%.2f ms/step app=%.2f ms/step", steps,
                                             (threadTime() - main) / Double(steps), (processTime() - app) / Double(steps)))
                    if let up = event(.leftMouseUp, point) { node.mouseUp(with: up) }
                }
            }
        }
    }

    private static func report(_ label: String) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let got = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        let memory = got == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
        DemoDirector.note(String(format: "bench cpu %@ at=%.2f s main=%.1f ms app=%.1f ms memory=%.0f MB", label,
                                 ProcessInfo.processInfo.systemUptime, threadTime(), processTime(), memory))
    }

    private static func milliseconds(_ body: () -> Void) -> Double {
        let start = threadTime()
        body()
        return threadTime() - start
    }

    private static func threadTime() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6 }
    private static func processTime() -> Double { Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1e6 }
}
#else
/// Release builds have no bench; see `TestHooks`.
@MainActor
enum BoardBench {
    static func startIfRequested() {}
}
#endif
#endif
