#if os(macOS)
import AVFoundation
import AppKit
import CoreImage

/// A piece of a film: a picture or a clip, for some seconds, with words over it if you like.
struct StudioClip: Codable, Equatable, Identifiable {
    enum Motion: String, Codable, CaseIterable, Identifiable {
        case still, closer, away, left, right

        var id: String { rawValue }
        var title: String {
            switch self {
            case .still: return "Still"
            case .closer: return "Move closer"
            case .away: return "Move away"
            case .left: return "Drift left"
            case .right: return "Drift right"
            }
        }
    }

    var id = UUID()
    /// Its name in the project's files.
    var file: String
    var video = false
    /// Where in a clip it starts, and how long it's shown.
    var start = 0.0
    var length = 4.0
    var words = ""
    var motion = Motion.closer
    var sound = true
}

struct StudioCut: Codable, Equatable {
    var clips: [StudioClip] = []
    /// A sound in the project's files.
    var music: String?
    var musicVolume = 0.6
    /// Seconds each piece melts into the next.
    var fade = 0.5

    /// When each piece begins, with the fades taken off.
    var starts: [Double] {
        var time = 0.0
        return clips.indices.map { index in
            defer { time += clips[index].length - overlap(after: index) }
            return time
        }
    }

    var length: Double { (starts.last ?? 0) + (clips.last?.length ?? 0) }

    /// Whether it would make the same film: the pieces' own ids don't count.
    func isSame(as other: StudioCut?) -> Bool {
        guard var other, other.clips.count == clips.count else { return false }
        for index in clips.indices { other.clips[index].id = clips[index].id }
        return other == self
    }

    /// How long a piece and the next are both on screen: never over half of either.
    func overlap(after index: Int) -> Double {
        guard clips.indices.contains(index), clips.indices.contains(index + 1) else { return 0 }
        return max(0, min(fade, clips[index].length / 2, clips[index + 1].length / 2))
    }
}

/// Makes the film: every frame is drawn here from its pieces, and the sound mixed beside it.
enum StudioFilm {
    static let perSecond: Int32 = 30
    static let longest = 600.0

    struct Failure: LocalizedError {
        var errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    static func write(_ cut: StudioCut, files: URL, size: (width: Int, height: Int), to url: URL, stopped: @escaping () -> Bool = { false },
                      progress: (Double) -> Void = { _ in }) throws {
        guard !cut.clips.isEmpty else { throw Failure("Add a picture or a clip first.") }
        guard cut.length <= longest, cut.length > 0 else { throw Failure("A film here can be up to \(Int(longest / 60)) minutes.") }
        let frame = CGRect(x: 0, y: 0, width: size.width, height: size.height), starts = cut.starts
        for clip in cut.clips where !StudioStore.isPlain(clip.file) || StudioStore.regular(files.appendingPathComponent(clip.file)) == nil {
            throw Failure("\(clip.file) isn't there any more. Take it out of the film.")
        }
        // Each is open only while it's on screen: two hundred camera pictures at once are gigabytes.
        var sources = [Source?](repeating: nil, count: cut.clips.count)
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        defer { if writer.status == .writing { writer.cancelWriting() } }
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
                                                                           AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: size.width * size.height * 6]])
        video.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height,
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ])
        writer.add(video)
        let mix = try sound(cut, files: files)
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000])
        audio.expectsMediaDataInRealTime = false
        if mix != nil { writer.add(audio) }
        guard writer.startWriting() else { throw writer.error ?? Failure("The film couldn't be started.") }
        writer.startSession(atSourceTime: .zero)
        func ready(_ input: AVAssetWriterInput) throws {
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? Failure("The film couldn't be written.") }
                if stopped() { break }
                usleep(4000)
            }
            if stopped() { throw Failure("Stopped.") }
        }
        let frames = max(Int((cut.length * Double(perSecond)).rounded()), 1)
        var heard = -1.0, silent = mix == nil
        /// Sound goes in just ahead of the pictures: the writer waits for both.
        func listen(to time: Double) throws {
            while !silent, heard < time {
                guard let next = mix?.output.copyNextSampleBuffer() else {
                    silent = true
                    audio.markAsFinished()
                    return
                }
                heard = CMSampleBufferGetPresentationTimeStamp(next).seconds
                try ready(audio)
                if !audio.append(next) { throw writer.error ?? Failure("The sound couldn't be written.") }
            }
        }
        for index in 0..<frames {
            try autoreleasepool {
                let time = Double(index) / Double(perSecond)
                try listen(to: time + 1)
                try ready(video)
                var picture = CIImage(color: .black).cropped(to: frame)
                for (number, clip) in cut.clips.enumerated() where time >= starts[number] {
                    guard time < starts[number] + clip.length else { sources[number] = nil; continue }
                    let source = try sources[number] ?? Source(clip, file: files.appendingPathComponent(clip.file), frame: frame)
                    sources[number] = source
                    let into = time - starts[number], melt = number > 0 ? cut.overlap(after: number - 1) : 0
                    guard let layer = source.picture(at: into) else { continue }
                    picture = melt > 0 && into < melt ? layer.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: into / melt)]).composited(over: picture)
                        : layer.composited(over: picture)
                }
                guard let pool = adaptor.pixelBufferPool else { throw Failure("The film couldn't be written.") }
                var buffer: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
                guard let buffer else { throw Failure("The film couldn't be written.") }
                StudioImage.context.render(picture, to: buffer, bounds: frame, colorSpace: CGColorSpace(name: CGColorSpace.itur_709))
                guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: perSecond)) else { throw writer.error ?? Failure("The film couldn't be written.") }
            }
            if index % 15 == 0 { progress(Double(index) / Double(frames)) }
        }
        video.markAsFinished()
        try listen(to: .infinity)
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        if writer.status != .completed { throw writer.error ?? Failure("The film couldn't be finished.") }
    }

    // MARK: Pictures

    private final class Source {
        let clip: StudioClip
        let frame: CGRect
        private var still: CIImage?
        private var words: CIImage?
        private var reader: AVAssetReader?
        private var output: AVAssetReaderTrackOutput?
        private var now: CIImage?
        private var next: (time: Double, image: CIImage)?
        private var turn = CGAffineTransform.identity
        private var over = false

        init(_ clip: StudioClip, file: URL, frame: CGRect) throws {
            self.clip = clip
            self.frame = frame
            words = StudioFilm.words(clip.words, in: frame)
            if clip.video {
                let asset = AVURLAsset(url: file)
                guard let track = asset.tracks(withMediaType: .video).first else { throw Failure("\(clip.file) has no pictures in it.") }
                turn = track.preferredTransform
                let reader = try AVAssetReader(asset: asset)
                let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
                output.alwaysCopiesSampleData = false
                reader.add(output)
                reader.timeRange = CMTimeRange(start: CMTime(seconds: max(clip.start, 0), preferredTimescale: 600), duration: CMTime(seconds: clip.length + 0.5, preferredTimescale: 600))
                guard reader.startReading() else { throw reader.error ?? Failure("\(clip.file) couldn't be read.") }
                self.reader = reader
                self.output = output
            } else {
                // No larger than the closest it gets: a camera's picture is many times the frame.
                let image = try StudioImage.load(file), scale = min(1, max(frame.width / image.extent.width, frame.height / image.extent.height) * 1.2)
                let small = scale < 1 ? image.transformed(by: .init(scaleX: scale, y: scale)) : image
                still = StudioImage.context.createCGImage(small, from: small.extent).map { CIImage(cgImage: $0) } ?? small
            }
        }

        func picture(at time: Double) -> CIImage? {
            guard let image = still ?? film(at: time) else { return nil }
            var placed = place(image, at: min(max(time / max(clip.length, 0.01), 0), 1))
            if let words {
                // In after a moment, and out before the end.
                let loud = min(max((time - 0.2) / 0.4, 0), 1) * min(max((clip.length - 0.2 - time) / 0.4, 0), 1)
                if loud > 0 { placed = words.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: loud)]).composited(over: placed) }
            }
            return placed
        }

        private func film(at time: Double) -> CIImage? {
            let time = time + max(clip.start, 0) + 0.001
            while !over, next == nil || next!.time <= time {
                if let next { now = next.image }
                guard let sample = output?.copyNextSampleBuffer() else { over = true; next = nil; break }
                guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
                var image = CIImage(cvPixelBuffer: buffer)
                if !turn.isIdentity {
                    // A track's turn counts from the top; pictures here count from the bottom.
                    let flip = CGAffineTransform(scaleX: 1, y: -1)
                    image = image.transformed(by: flip.concatenating(turn).concatenating(flip))
                    image = image.transformed(by: .init(translationX: -image.extent.minX, y: -image.extent.minY))
                }
                next = (CMSampleBufferGetPresentationTimeStamp(sample).seconds, image)
            }
            // The first frame can start a little late, and the last is held.
            return now ?? next?.image
        }

        /// Fills the frame. A picture of quite another shape is shown whole, over itself blurred.
        private func place(_ image: CIImage, at part: Double) -> CIImage {
            let size = image.extent.size, fill = max(frame.width / size.width, frame.height / size.height), fit = min(frame.width / size.width, frame.height / size.height)
            func set(_ scale: CGFloat, _ x: CGFloat = 0) -> CIImage {
                image.transformed(by: .init(scaleX: scale, y: scale)).transformed(by: .init(translationX: frame.midX - (image.extent.midX * scale) + x, y: frame.midY - (image.extent.midY * scale)))
            }
            if fill / fit > 1.6 {
                let back = set(fill * 1.1).clampedToExtent().applyingGaussianBlur(sigma: frame.width / 40).applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: -0.12]).cropped(to: frame)
                return set(fit).composited(over: back).cropped(to: frame)
            }
            let ease = part * part * (3 - 2 * part), room = 0.1
            switch clip.motion {
            case .still: return set(fill).cropped(to: frame)
            case .closer: return set(fill * (1 + room * ease)).cropped(to: frame)
            case .away: return set(fill * (1 + room * (1 - ease))).cropped(to: frame)
            case .left, .right:
                let way = clip.motion == .left ? 1.0 : -1.0
                return set(fill * (1 + room), way * (0.5 - ease) * room * frame.width * 0.9).cropped(to: frame)
            }
        }
    }

    /// Words across the lower part of the frame, with a soft shadow so they read on anything.
    static func words(_ text: String, in frame: CGRect) -> CIImage? {
        let text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        guard !text.isEmpty else { return nil }
        let short = min(frame.width, frame.height), shadow = NSShadow(), style = NSMutableParagraphStyle()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.6)
        shadow.shadowBlurRadius = short / 60
        style.alignment = .center
        let drawn = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: short / 14, weight: .semibold), .foregroundColor: NSColor.white, .shadow: shadow, .paragraphStyle: style])
        let wide = frame.width * 0.84, box = drawn.boundingRect(with: NSSize(width: wide, height: frame.height * 0.7), options: [.usesLineFragmentOrigin])
        guard let context = CGContext(data: nil, width: Int(frame.width), height: Int(frame.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        drawn.draw(with: NSRect(x: (frame.width - wide) / 2, y: frame.height * 0.1, width: wide, height: ceil(box.height)), options: [.usesLineFragmentOrigin])
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage().map { CIImage(cgImage: $0) }
    }

    // MARK: Sound

    /// The clips' own sound and the music, mixed; nil when there's none.
    private static func sound(_ cut: StudioCut, files: URL) throws -> (reader: AVAssetReader, output: AVAssetReaderAudioMixOutput)? {
        func at(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 44_100) }
        let whole = AVMutableComposition(), starts = cut.starts, total = cut.length
        var levels: [AVMutableAudioMixInputParameters] = []
        for (index, clip) in cut.clips.enumerated() where clip.video && clip.sound {
            let asset = AVURLAsset(url: files.appendingPathComponent(clip.file))
            guard let from = asset.tracks(withMediaType: .audio).first, let track = whole.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            let range = CMTimeRange(start: at(clip.start), duration: at(clip.length)).intersection(from.timeRange)
            guard range.duration.seconds > 0 else { continue }
            try track.insertTimeRange(range, of: from, at: at(starts[index]))
            let level = AVMutableAudioMixInputParameters(track: track), rise = max(index > 0 ? cut.overlap(after: index - 1) : 0, 0.02), fall = max(cut.overlap(after: index), 0.02)
            let end = starts[index] + min(clip.length, range.duration.seconds)
            level.setVolumeRamp(fromStartVolume: 0, toEndVolume: 1, timeRange: CMTimeRange(start: at(starts[index]), duration: at(rise)))
            if end - fall > starts[index] + rise { level.setVolumeRamp(fromStartVolume: 1, toEndVolume: 0, timeRange: CMTimeRange(start: at(end - fall), duration: at(fall))) }
            levels.append(level)
        }
        if let music = cut.music, StudioStore.isPlain(music), let file = StudioStore.regular(files.appendingPathComponent(music)) {
            let asset = AVURLAsset(url: file)
            if let from = asset.tracks(withMediaType: .audio).first, from.timeRange.duration.seconds > 0.1,
               let track = whole.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                // Again from the start until the film ends.
                var time = 0.0
                while time < total - 0.01 {
                    let part = min(from.timeRange.duration.seconds, total - time)
                    try track.insertTimeRange(CMTimeRange(start: from.timeRange.start, duration: at(part)), of: from, at: at(time))
                    time += part
                }
                let level = AVMutableAudioMixInputParameters(track: track), loud = Float(min(max(cut.musicVolume, 0), 1)), fall = min(1.5, total / 2)
                level.setVolume(loud, at: .zero)
                level.setVolumeRamp(fromStartVolume: loud, toEndVolume: 0, timeRange: CMTimeRange(start: at(total - fall), duration: at(fall)))
                levels.append(level)
            }
        }
        guard !levels.isEmpty else { return nil }
        let reader = try AVAssetReader(asset: whole)
        let output = AVAssetReaderAudioMixOutput(audioTracks: whole.tracks(withMediaType: .audio), audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        let mix = AVMutableAudioMix()
        mix.inputParameters = levels
        output.audioMix = mix
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? Failure("The sound couldn't be read.") }
        return (reader, output)
    }

    // MARK: Asking for a cut

    static let instructions = """
    You cut short films for a user of a creative studio app. You get the list of pictures, clips and sounds they have, the film as it is now, and what they want. Answer with the whole film as it should be.

    `clips` in order: `file` is a name from the list, exactly; `start` is where in a clip to begin and `length` how many seconds it's shown (for a clip, start + length may not pass its end; for a picture 2 to 6 is usual); `words` go over the picture, short, and empty for most; `motion` is still, closer, away, left or right, and only moves pictures and clips gently: vary it. `music` is a sound from the list or empty. `musicVolume` 0-1: 0.25 under speech, 0.6 alone. `fade` is the seconds pieces melt into each other: 0 for quick cuts, 0.5 usual, 1 for calm. While two pieces melt they share the time, so the film lasts the sum of the lengths less a `fade` for each join.
    A file can be used more than once. Never invent a file. If something they ask for isn't in the list, make the best film from what there is and say what's missing. `answer` is one or two short plain sentences to the user. Change only what they ask for when there is a film already.
    """

    static let schema = """
    {"type":"object","additionalProperties":false,"required":["answer","clips"],"properties":{"answer":{"type":"string"},"clips":{"type":"array","items":{"type":"object","additionalProperties":false,"required":["file","length"],"properties":{"file":{"type":"string"},"start":{"type":"number"},"length":{"type":"number"},"words":{"type":"string"},"motion":{"type":"string","enum":["still","closer","away","left","right"]},"sound":{"type":"boolean"}}}},"music":{"type":"string"},"musicVolume":{"type":"number"},"fade":{"type":"number"}}}
    """

    /// What there is to cut from.
    struct Thing: Equatable {
        var file: String
        var media: StudioAsset.Media
        var title: String
        var seconds: Double?
    }

    static func message(_ text: String, things: [Thing], cut: StudioCut) -> String {
        let list = things.map { thing in
            "- \(thing.file) (\(thing.media == .picture ? "picture" : thing.media == .video ? "clip" : "sound")\(thing.seconds.map { String(format: ", %.1f s", $0) } ?? "")): \(ScheduledGitHub.line(thing.title, limit: 120))"
        }.joined(separator: "\n")
        let now = cut.clips.map { "- \($0.file), start \($0.start), length \($0.length), motion \($0.motion.rawValue), words “\($0.words)”" }.joined(separator: "\n")
        return "What they have:\n\(list)\n\nThe film now:\n\(now.isEmpty ? "nothing yet" : now + "\nmusic \(cut.music ?? "none") at \(cut.musicVolume), fade \(cut.fade), \(String(format: "%.1f", cut.length)) s in all")\n\nWhat they want: \(text)"
    }

    /// The film a model answered with: only files there are, for as long as they last.
    static func read(_ json: Data, things: [Thing]) -> (cut: StudioCut, answer: String)? {
        guard let made = try? JSONSerialization.jsonObject(with: json) as? [String: Any], let list = made["clips"] as? [[String: Any]] else { return nil }
        func number(_ value: Any?, _ usual: Double, _ range: ClosedRange<Double>) -> Double {
            guard let value = (value as? NSNumber)?.doubleValue, value.isFinite else { return usual }
            return min(max(value, range.lowerBound), range.upperBound)
        }
        var cut = StudioCut()
        for clip in list.prefix(200) {
            guard let thing = things.first(where: { $0.file == clip["file"] as? String }), thing.media == .picture || thing.media == .video else { continue }
            var piece = StudioClip(file: thing.file, video: thing.media == .video)
            piece.start = piece.video ? number(clip["start"], 0, 0...max((thing.seconds ?? 0) - 0.2, 0)) : 0
            piece.length = number(clip["length"], 4, 0.2...120)
            if piece.video, let seconds = thing.seconds { piece.length = min(piece.length, max(seconds - piece.start, 0.2)) }
            piece.words = ScheduledGitHub.line(clip["words"] as? String ?? "", limit: 160)
            piece.motion = (clip["motion"] as? String).flatMap(StudioClip.Motion.init(rawValue:)) ?? .still
            piece.sound = clip["sound"] as? Bool ?? true
            cut.clips.append(piece)
        }
        guard !cut.clips.isEmpty else { return nil }
        cut.music = things.first { $0.media == .sound && $0.file == made["music"] as? String }?.file
        cut.musicVolume = number(made["musicVolume"], 0.6, 0...1)
        cut.fade = number(made["fade"], 0.5, 0...3)
        return (cut, String((made["answer"] as? String ?? "").prefix(1000)))
    }
}
#endif
