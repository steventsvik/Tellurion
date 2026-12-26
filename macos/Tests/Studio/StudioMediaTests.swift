import AVFoundation
import AppKit
import CoreImage
import Foundation
import Testing
@testable import Ghostty

/// The Studio's own tools for pictures, sound, films and scans, on things made here.
@Suite(.ownThreads) struct StudioMediaTests {
    private func withFolder(_ work: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("studio-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try work(folder)
    }

    private func plain(_ color: CIColor, _ width: CGFloat, _ height: CGFloat) -> CIImage { CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: width, height: height)) }

    /// The color at a point, from the lower left, 0 to 255.
    private func color(_ image: CIImage, _ x: CGFloat, _ y: CGFloat) -> [Int] {
        var bytes = [UInt8](repeating: 0, count: 4)
        StudioImage.context.render(image, toBitmap: &bytes, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        return bytes.map(Int.init)
    }

    // MARK: Pictures

    @Test func picturesAreAdjusted() throws {
        let grey = plain(CIColor(red: 0.5, green: 0.5, blue: 0.5), 40, 30)
        #expect(StudioImage.adjusted(grey, .init()) == grey)
        #expect(color(StudioImage.adjusted(grey, .init(light: 0.5)), 5, 5)[0] > 140 && color(StudioImage.adjusted(grey, .init(light: -0.5)), 5, 5)[0] < 110)
        let warm = color(StudioImage.adjusted(grey, .init(warmth: 0.6)), 5, 5), cold = color(StudioImage.adjusted(grey, .init(warmth: -0.6)), 5, 5)
        #expect(warm[0] > warm[2] && cold[2] > cold[0], "warm \(warm) cold \(cold)")
        for adjust in [StudioImage.Adjust(sharpness: 1), .init(sharpness: -1), .init(contrast: 1, color: -1)] { #expect(StudioImage.adjusted(grey, adjust).extent == grey.extent) }
    }

    @Test func picturesAreCroppedEnlargedAndKept() throws {
        try withFolder { folder in
            let wide = plain(.red, 400, 100)
            for shape in StudioProject.Shape.allCases {
                let part = StudioImage.cropped(wide, to: shape), size = shape.size(1600)
                #expect(abs(part.extent.width / part.extent.height - CGFloat(size.width) / CGFloat(size.height)) < 0.06 && wide.extent.contains(part.extent))
            }
            #expect(try StudioImage.enlarged(wide).extent.size == CGSize(width: 800, height: 200))
            #expect(throws: (any Error).self) { try StudioImage.enlarged(plain(.red, 7000, 10)) }
            let file = folder.appendingPathComponent("a.png")
            try StudioImage.save(StudioImage.cropped(wide, to: .square), to: file)
            #expect(try StudioImage.load(file).extent == CGRect(x: 0, y: 0, width: 100, height: 100))
            try Data("no".utf8).write(to: file)
            #expect(throws: (any Error).self) { try StudioImage.load(file) }
        }
    }

    // MARK: Sound

    private func finite(_ side: [Float]) -> Bool { side.allSatisfy(\.isFinite) }
    private func loudest(_ side: [Float]) -> Float { side.reduce(0) { max($0, abs($1)) } }

    @Test func aRecipeIsPlayed() throws {
        let beep = try StudioSound.play(.init(seconds: 1, layers: [.init(wave: .sine, length: 0.5, from: 440)]))
        #expect(beep.count == 2 && beep[0].count == 44_100 && abs(loudest(beep[0]) - 0.89) < 0.01 && loudest(Array(beep[0][23_000...])) == 0)
        // 440 rises through nothing in half a second is 220 whole waves.
        let rises = zip(beep[0], beep[0].dropFirst()).filter { $0 <= 0 && $1 > 0 }.count
        #expect((215...222).contains(rises), "\(rises)")
        let left = try StudioSound.play(.init(seconds: 0.2, layers: [.init(wave: .saw, pan: -1)]))
        #expect(loudest(left[1]) < 0.01)
        let tune = try StudioSound.play(.init(seconds: 2, reverb: 0.5, layers: [.init(wave: .square, notes: [[0, 0.2, 60], [0.5, 0.2, 64], [1]], every: 1, times: 5), .init(wave: .noise, volume: 0.1, lowpass: 400)]))
        #expect(finite(tune[0]))
    }

    @Test func aWildRecipeStillEnds() throws {
        let wild = StudioSound.Layer(wave: .noise, at: -5, length: .infinity, from: 1e9, to: -4, volume: 99, attack: -1, release: 1e9, lowpass: 0, pan: 7, every: 0, times: 1e12)
        let made = try StudioSound.play(.init(seconds: 0.3, reverb: 9, layers: Array(repeating: wild, count: 3)))
        #expect(made[0].count == 13_230 && finite(made[0]) && loudest(made[0]) <= 0.9)
        #expect(throws: (any Error).self) { try StudioSound.play(.init(seconds: 1, layers: [])) }
        #expect(throws: (any Error).self) { try StudioSound.play(.init(seconds: 1, layers: [.init(wave: .sine)]), stopped: { true }) }
    }

    @Test func aSoundIsTrimmedAndFaded() throws {
        try withFolder { folder in
            let file = folder.appendingPathComponent("a.wav"), out = folder.appendingPathComponent("b.wav")
            try StudioSound.write([[Float](repeating: 0.4, count: 44_100)], to: file)
            try StudioSound.trimmed(file, .init(from: 0.25, to: 0.75, fadeIn: 0.1, fadeOut: 0.1, level: true), into: out)
            let sound = try StudioSound.read(out)
            #expect(sound.sides[0].count == 22_050 && sound.sides[0][0] == 0 && abs(sound.sides[0][11_000] - 0.89) < 0.01 && abs(sound.sides[0].last!) < 0.01)
            #expect(StudioSound.shape(out, parts: 10).count == 10 && abs((StudioSound.seconds(out) ?? 0) - 0.5) < 0.001)
            try StudioSound.trimmed(file, .init(from: 0.9, to: 0.1, fadeIn: 9, fadeOut: 9), into: out)
        }
    }

    @Test @MainActor func aVoiceReads() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: file) }
        // A machine without voices, such as a build server, has nothing to try.
        guard let voice = StudioSound.voices(for: "en-US").first else { return }
        try await StudioSound.speak("Hello there.", voice: voice.id, pace: 1, to: file)
        #expect((StudioSound.seconds(file) ?? 0) > 0.3)
    }

    // MARK: Films

    @Test func piecesMeltIntoEachOther() {
        var cut = StudioCut(clips: [StudioClip(file: "a", length: 4), StudioClip(file: "b", length: 1), StudioClip(file: "c", length: 3)], fade: 1)
        #expect(cut.starts == [0, 3.5, 4] && cut.length == 7)
        cut.fade = 0
        #expect(cut.starts == [0, 4, 5] && cut.length == 8 && StudioCut().length == 0)
    }

    /// The frame of a film at a time.
    private func frame(_ film: URL, _ time: Double) throws -> CIImage {
        let taker = AVAssetImageGenerator(asset: AVURLAsset(url: film))
        taker.requestedTimeToleranceBefore = .zero
        taker.requestedTimeToleranceAfter = .zero
        return CIImage(cgImage: try taker.copyCGImage(at: CMTime(seconds: time, preferredTimescale: 600), actualTime: nil))
    }

    @Test func aFilmIsMadeOfPicturesClipsAndMusic() throws {
        try withFolder { folder in
            try StudioImage.save(plain(.red, 640, 360), to: folder.appendingPathComponent("red.png"))
            try StudioImage.save(plain(.blue, 200, 900), to: folder.appendingPathComponent("blue.png"))
            try StudioSound.write(StudioSound.play(.init(seconds: 0.7, layers: [.init(wave: .sine)])), to: folder.appendingPathComponent("tune.wav"))
            let first = folder.appendingPathComponent("first.mp4"), second = folder.appendingPathComponent("second.mp4")
            try StudioFilm.write(StudioCut(clips: [StudioClip(file: "red.png", length: 1), StudioClip(file: "blue.png", length: 1.5, words: "Hello")], music: "tune.wav", fade: 0.5),
                                 files: folder, size: (320, 180), to: first)
            let film = AVURLAsset(url: first)
            #expect(abs(film.duration.seconds - 2) < 0.08 && film.tracks(withMediaType: .audio).count == 1)
            let start = try color(frame(first, 0.2), 160, 90), end = try color(frame(first, 1.8), 160, 90), melt = try color(frame(first, 0.75), 160, 90)
            #expect(start[0] > 200 && start[2] < 60 && end[2] > 200 && end[0] < 60 && melt[0] > 60 && melt[2] > 60, "\(start) \(melt) \(end)")
            // The film just made, as a clip in another: its second half only, with its own sound.
            try StudioFilm.write(StudioCut(clips: [StudioClip(file: "first.mp4", video: true, start: 1.2, length: 0.6)], fade: 0), files: folder, size: (180, 320), to: second)
            #expect(try color(frame(second, 0.3), 90, 160)[2] > 150)
            #expect(AVURLAsset(url: second).tracks(withMediaType: .audio).count == 1)
            #expect(throws: (any Error).self) { try StudioFilm.write(StudioCut(), files: folder, size: (320, 180), to: second) }
            #expect(throws: (any Error).self) { try StudioFilm.write(StudioCut(clips: [StudioClip(file: "gone.png")]), files: folder, size: (320, 180), to: second) }
            #expect(throws: (any Error).self) { try StudioFilm.write(StudioCut(clips: [StudioClip(file: "red.png")]), files: folder, size: (320, 180), to: second, stopped: { true }) }
        }
    }

    @Test func onlyFilesThereAreGoInAFilm() throws {
        let things = [StudioFilm.Thing(file: "a.png", media: .picture, title: "A"), .init(file: "b.mp4", media: .video, title: "B", seconds: 5), .init(file: "c.wav", media: .sound, title: "C", seconds: 9)]
        let json = #"{"answer":"Done.","clips":[{"file":"../x","length":3},{"file":"c.wav","length":3},{"file":"a.png","length":900,"motion":"spin"},{"file":"b.mp4","start":4,"length":4,"words":"Hi\nthere"}],"music":"a.png","fade":99}"#
        let read = try #require(StudioFilm.read(Data(json.utf8), things: things))
        #expect(read.cut.clips.map(\.file) == ["a.png", "b.mp4"] && read.cut.clips.map(\.length) == [120, 1] && read.cut.clips[1].words == "Hi there")
        #expect(read.cut.music == nil && read.cut.fade == 3 && read.answer == "Done.")
        #expect(StudioFilm.read(Data(#"{"clips":[{"file":"nope","length":1}]}"#.utf8), things: things) == nil)
        #expect(StudioFilm.message("x", things: things, cut: read.cut).contains("b.mp4 (clip, 5.0 s): B"))
    }

    // MARK: Scans

    @Test func photosAreTakenFromFoldersAndFilms() throws {
        try withFolder { folder in
            let from = folder.appendingPathComponent("from"), to = folder.appendingPathComponent("photos")
            try FileManager.default.createDirectory(at: from, withIntermediateDirectories: true)
            for name in ["a.JPG", "b.png"] { try StudioImage.save(plain(.red, 20, 20), to: from.appendingPathComponent(name)) }
            try Data("x".utf8).write(to: from.appendingPathComponent("notes.txt"))
            #expect(try StudioScan.add([from], to: to) == 2 && StudioScan.count(to) == 2)
            try StudioFilm.write(StudioCut(clips: [StudioClip(file: "b.png", length: 2)]), files: from, size: (320, 180), to: folder.appendingPathComponent("f.mp4"))
            #expect(try StudioScan.add([folder.appendingPathComponent("f.mp4")], to: to) == 12 && StudioScan.count(to) == 14)
            #expect(throws: (any Error).self) { try StudioScan.add([from.appendingPathComponent("notes.txt")], to: to) }
        }
        #expect(StudioScan.advice(3).contains("12") && StudioScan.advice(80) == "80 photos.")
        let sharp = CIFilter(name: "CICheckerboardGenerator", parameters: ["inputWidth": 8])!.outputImage!.cropped(to: CGRect(x: 0, y: 0, width: 256, height: 256))
        let soft = sharp.clampedToExtent().applyingGaussianBlur(sigma: 6).cropped(to: sharp.extent)
        func made(_ image: CIImage) throws -> CGImage { try #require(StudioImage.context.createCGImage(image, from: image.extent)) }
        let clear = try StudioScan.sharpness(made(sharp)), blurred = try StudioScan.sharpness(made(soft))
        #expect(clear > blurred * 5)
    }
}
