#if os(macOS)
import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum StudioExport {
    @MainActor static func save(_ file: URL, named name: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name.replacingOccurrences(of: "/", with: "-") + "." + file.pathExtension
        panel.allowedContentTypes = [UTType(filenameExtension: file.pathExtension)].compactMap { $0 }
        guard panel.runModal() == .OK, let to = panel.url else { return }
        Task {
            do { try await Task.detached { try copy(file, to: to) }.value } catch { Studio.shared.problem = "It couldn't be saved: \(error.localizedDescription)" }
        }
    }

    /// Copies a file over whatever has that name, without reading it into memory: a film can be
    /// gigabytes. What was there stays until the copy is whole.
    static func copy(_ file: URL, to: URL) throws {
        let new = to.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: new) }
        try FileManager.default.copyItem(at: file, to: new)
        guard rename(new.path, to.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}

/// A picture from disk, read off the main thread at about the size it's shown.
struct StudioPicture: View {
    let url: URL?
    let longest: CGFloat
    var fit = false
    var symbol = "photo"
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: fit ? .fit : .fill)
            } else if url == nil {
                Image(systemName: symbol).font(.system(size: 13)).foregroundColor(Tellurion.dim)
            }
        }
        .task(id: url) {
            guard let url else { return image = nil }
            let longest = longest
            let read = await Task.detached { Self.small(url, longest) }.value
            // Another was asked for meanwhile: this one would take its place.
            if !Task.isCancelled { image = read }
        }
    }

    /// Small pictures already read. Making one means reading all of a render or a photo, and a
    /// row being scrolled asks for the same ones over and over.
    private static let kept: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 32_000_000
        return cache
    }()
    static let mostKept: CGFloat = 300

    /// Where small pictures are kept, and how one is read. The app's is the cache above, which
    /// may let go of anything it holds when memory is short; a test brings its own, to see
    /// what is asked of it.
    struct Keeping {
        var find: (NSString) -> CGImage? = { StudioPicture.kept.object(forKey: $0) }
        var keep: (CGImage, NSString, Int) -> Void = { StudioPicture.kept.setObject($0, forKey: $1, cost: $2) }
        var read: (URL, CGFloat) -> CGImage? = StudioPicture.read
    }

    static func small(_ url: URL, _ longest: CGFloat, keeping: Keeping = Keeping()) -> CGImage? {
        guard longest <= mostKept else { return keeping.read(url, longest) }
        let changed = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        let key = "\(Int(longest)) \(changed?.timeIntervalSince1970 ?? 0) \(url.path)" as NSString
        if let found = keeping.find(key) { return found }
        guard let made = keeping.read(url, longest) else { return nil }
        keeping.keep(made, key, made.bytesPerRow * made.height)
        return made
    }

    static func read(_ url: URL, _ longest: CGFloat) -> CGImage? {
        if StudioAsset.Media.of(url) == .video {
            let taker = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            taker.appliesPreferredTrackTransform = true
            taker.maximumSize = CGSize(width: longest, height: longest)
            return try? taker.copyCGImage(at: CMTime(value: 1, timescale: 2), actualTime: nil)
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                               kCGImageSourceThumbnailMaxPixelSize: longest] as [CFString: Any] as CFDictionary)
    }
}
#endif
