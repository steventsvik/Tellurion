#if os(macOS)
import AppKit
import ImageIO
import UniformTypeIdentifiers

#if TELLURION_TEST_HOOKS
/// Test-only: films the app's own windows, for judging motion and timing frame by frame.
/// An app may capture its own windows without Screen Recording permission, and what comes
/// back is what the window server composited, animations in flight included (which `snap`,
/// drawing the views again, can't show). Frames are the whole screen with only this app's
/// windows on it, at one pixel a point, written as `f-<milliseconds>.jpg`.
enum DemoFilm {
    private typealias Capture = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
    private static let capture: Capture? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray")
        .map { unsafeBitCast($0, to: Capture.self) }
    private static let frames = DispatchQueue(label: "tellurion.demo.film", qos: .userInitiated)
    private static let files = DispatchQueue(label: "tellurion.demo.film.files", qos: .utility)
    private static var timer: DispatchSourceTimer?

    /// Films for `seconds` at up to `rate` frames a second into `folder`. One film at a time.
    static func start(seconds: Double, folder: String, rate: Double = 60) {
        guard let capture, seconds > 0, seconds <= 30, let screen = NSScreen.main else {
            DemoDirector.note("film refused")
            return
        }
        let bounds = CGRect(origin: .zero, size: screen.frame.size)
        let url = URL(fileURLWithPath: folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let me = getpid()
        frames.async {
            timer?.cancel()
            let began = DispatchTime.now()
            var taken = 0
            let source = DispatchSource.makeTimerSource(queue: frames)
            source.schedule(deadline: .now(), repeating: 1 / rate, leeway: .milliseconds(1))
            source.setEventHandler {
                let elapsed = Double(DispatchTime.now().uptimeNanoseconds - began.uptimeNanoseconds) / 1e9
                guard elapsed < seconds else {
                    source.cancel()
                    timer = nil
                    files.async { DemoDirector.note("film done frames=\(taken) seconds=\(seconds) folder=\(folder)") }
                    return
                }
                guard let image = capture(bounds, windows(of: me), 1 << 4)?.takeRetainedValue() else { return }
                taken += 1
                let file = url.appendingPathComponent(String(format: "f-%06d.jpg", Int(elapsed * 1000)))
                files.async { write(image, to: file) }
            }
            timer = source
            source.resume()
        }
    }

    /// This app's windows that are on screen, as the list the capture call takes: the ids
    /// themselves in place of pointers.
    private static func windows(of pid: pid_t) -> CFArray {
        let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        var ids: [UnsafeRawPointer?] = all
            .filter { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid }
            .compactMap { $0[kCGWindowNumber as String] as? UInt }
            .map { UnsafeRawPointer(bitPattern: $0) }
        return CFArrayCreate(nil, &ids, ids.count, nil)
    }

    private static func write(_ image: CGImage, to file: URL) {
        guard let out = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        CGImageDestinationFinalize(out)
    }
}
#endif
#endif
