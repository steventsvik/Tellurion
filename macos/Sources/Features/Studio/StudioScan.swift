#if os(macOS)
import AVFoundation
import CoreImage
import Foundation
import RealityKit

/// Photos of a real thing, made into a 3D model by macOS itself (Object Capture).
enum StudioScan {
    enum Detail: String, Codable, CaseIterable, Identifiable {
        case preview, reduced, medium, full

        var id: String { rawValue }
        var title: String {
            switch self {
            case .preview: return "Quick look"
            case .reduced: return "Light"
            case .medium: return "Good"
            case .full: return "Best"
            }
        }
    }

    struct Failure: LocalizedError {
        var errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    static let photos = ["jpg", "jpeg", "heic", "heif", "png", "tif", "tiff"]
    static let videos = ["mov", "mp4", "m4v"]
    static let least = 12
    static var isSupported: Bool { PhotogrammetrySession.isSupported }

    static func count(_ folder: URL) -> Int { list(folder).count }

    static func list(_ folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
            .filter { photos.contains($0.pathExtension.lowercased()) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// What to know about that many photos.
    static func advice(_ count: Int) -> String {
        switch count {
        case 0: return "Walk around the thing in even light and take 40 to 100 sharp photos, each showing most of what the last one did. A slow video works too."
        case ..<least: return "\(count) photos. It needs \(least) at the very least, and 40 or more to look good."
        case ..<40: return "\(count) photos. That can work for something small; 40 or more look better."
        default: return "\(count) photos."
        }
    }

    /// Copies photos in, and takes the sharpest stills out of videos.
    static func add(_ files: [URL], to folder: URL, stopped: () -> Bool = { false }) throws -> Int {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var added = 0, number = count(folder)
        func next(_ kind: String) -> URL {
            while true {
                number += 1
                let to = folder.appendingPathComponent(String(format: "%05d.%@", number, kind))
                if !FileManager.default.fileExists(atPath: to.path) { return to }
            }
        }
        var all: [URL] = []
        for file in files {
            var isFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder), isFolder.boolValue { all += list(file) } else { all.append(file) }
        }
        for file in all.prefix(1000) where !stopped() {
            let kind = file.pathExtension.lowercased()
            if photos.contains(kind) {
                guard let from = StudioStore.regular(file.resolvingSymlinksInPath(), most: 200_000_000) else { continue }
                try FileManager.default.copyItem(at: from, to: next(kind))
                added += 1
            } else if videos.contains(kind) {
                added += try stills(file, stopped: stopped) { next("jpg") }
            }
        }
        if stopped() { throw Failure("Stopped.") }
        if added == 0 { throw Failure("There were no photos or videos in that.") }
        return added
    }

    /// Up to 120 stills, evenly spread, each the sharpest of three close together.
    private static func stills(_ video: URL, stopped: () -> Bool, to next: () -> URL) throws -> Int {
        let asset = AVURLAsset(url: video), seconds = asset.duration.seconds
        guard seconds.isFinite, seconds > 1, !asset.tracks(withMediaType: .video).isEmpty else { throw Failure("\(video.lastPathComponent) couldn't be read.") }
        let taker = AVAssetImageGenerator(asset: asset)
        taker.appliesPreferredTrackTransform = true
        taker.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 60)
        taker.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 60)
        let count = min(120, max(Int(seconds * 3), 12)), gap = seconds / Double(count)
        var made = 0
        for index in 0..<count where !stopped() {
            try autoreleasepool {
                let found = [0.3, 0.5, 0.7].compactMap { try? taker.copyCGImage(at: CMTime(seconds: (Double(index) + $0) * gap, preferredTimescale: 600), actualTime: nil) }
                guard let best = found.max(by: { sharpness($0) < sharpness($1) }) else { return }
                try StudioImage.context.writeJPEGRepresentation(of: CIImage(cgImage: best), to: next(), colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                                options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.95])
                made += 1
            }
        }
        return made
    }

    /// How much neighbouring points differ: little in a blurred picture.
    static func sharpness(_ image: CGImage) -> Double {
        let side = 256
        var points = [UInt8](repeating: 0, count: side * side)
        guard let context = CGContext(data: &points, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return 0 }
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        var sum = 0.0
        for y in 1..<(side - 1) {
            for x in 1..<(side - 1) {
                let at = y * side + x
                let edge = 4 * Int(points[at]) - Int(points[at - 1]) - Int(points[at + 1]) - Int(points[at - side]) - Int(points[at + side])
                sum += Double(edge * edge)
            }
        }
        return sum / Double(side * side)
    }

    /// Builds the model. `session` is handed out so that it can be stopped.
    static func build(_ folder: URL, detail: Detail, to url: URL, started: (PhotogrammetrySession) -> Void, progress: @escaping (Double) -> Void) async throws -> String? {
        guard isSupported else { throw Failure("This Mac's graphics chip can't build models from photos.") }
        guard count(folder) >= least else { throw Failure(advice(count(folder))) }
        try? FileManager.default.removeItem(at: url)
        let session = try PhotogrammetrySession(input: folder)
        started(session)
        let level: PhotogrammetrySession.Request.Detail = detail == .preview ? .preview : detail == .reduced ? .reduced : detail == .medium ? .medium : .full
        try session.process(requests: [.modelFile(url: url, detail: level)])
        var skipped = 0, wrong: Error?
        for try await output in session.outputs {
            switch output {
            case .requestProgress(_, let done): progress(done)
            case .skippedSample, .invalidSample: skipped += 1
            case .requestError(_, let error): wrong = error
            case .processingCancelled: throw Failure("Stopped.")
            case .processingComplete:
                if wrong != nil || StudioStore.regular(url) == nil {
                    throw Failure("macOS couldn't build a model from these photos. More of them, sharper and overlapping more, usually helps.")
                }
                return skipped > 0 ? "\(skipped) photo\(skipped == 1 ? " wasn't" : "s weren't") used" : nil
            default: break
            }
        }
        throw Failure("It ended without a model.")
    }
}
#endif
