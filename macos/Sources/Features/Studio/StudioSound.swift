#if os(macOS)
import AVFoundation
import Accelerate

/// Sound made on this Mac: a recipe of simple waves played into a file, a Mac voice reading a
/// text, and trims. A model only writes the recipe; nothing it says is run.
enum StudioSound {
    static let rate = 44_100.0

    struct Failure: LocalizedError {
        var errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    struct Layer: Codable, Equatable {
        enum Wave: String, Codable { case sine, triangle, square, saw, noise }

        var wave: Wave
        var at: Double?
        var length: Double?
        /// Hz at the start and the end.
        var from: Double?
        var to: Double?
        var volume: Double?
        var attack: Double?
        var release: Double?
        /// Low-pass in Hz, at the start and the end.
        var lowpass: Double?
        var lowpassTo: Double?
        var highpass: Double?
        /// -1 left to 1 right.
        var pan: Double?
        var vibrato: Double?
        /// [seconds from `at`, length, MIDI note], in place of from and to.
        var notes: [[Double]]?
        var every: Double?
        var times: Double?
    }

    struct Recipe: Codable, Equatable {
        var name: String?
        var answer: String?
        var seconds: Double
        var reverb: Double?
        var loop: Bool?
        var layers: [Layer]
    }

    static let instructions = """
    You design short sounds and small pieces of music for a creative studio app. You answer with a recipe that a simple synthesizer plays; you can't use samples.

    Each layer is one oscillator (sine, triangle, square, saw or noise) with a start `at` and `length` in seconds, a pitch in Hz gliding `from` one value `to` another, `volume` 0-1, `attack` and `release` in seconds, optional `lowpass` gliding to `lowpassTo` and `highpass` in Hz, `pan` -1 to 1, and `vibrato` in semitones. For music give `notes` instead of a pitch: a list of [seconds from the layer's start, length, MIDI note]; the layer's `at` is where they start. `every` and `times` repeat a layer (a hit, a bar) every so many seconds.

    Make it sound rich and finished: detune two or three layers a few Hz for width, add a short filtered noise burst to a hit, an octave below for weight, soft attacks for pads, quick decays for plucks, slow filter movement, and `reverb` 0-1 for space. Keep the sum of volumes sounding together around 1. Footsteps, rain, wind and engines are filtered noise. Music: pick a key and tempo, and give it bass, chords, a melody with rests and a soft beat. `loop` true when it should repeat without a seam: then nothing may ring past `seconds`.
    `seconds` is the whole length, up to 90. `name` is two to four words. `answer` is one or two short plain sentences to the user about how it sounds, without mentioning layers or recipes.
    When given an earlier recipe, change only what the user asks.
    """

    static let schema = """
    {"type":"object","additionalProperties":false,"required":["name","answer","seconds","layers"],"properties":{"name":{"type":"string"},"answer":{"type":"string"},"seconds":{"type":"number"},"reverb":{"type":"number"},"loop":{"type":"boolean"},"layers":{"type":"array","items":{"type":"object","additionalProperties":false,"required":["wave"],"properties":{"wave":{"type":"string","enum":["sine","triangle","square","saw","noise"]},"at":{"type":"number"},"length":{"type":"number"},"from":{"type":"number"},"to":{"type":"number"},"volume":{"type":"number"},"attack":{"type":"number"},"release":{"type":"number"},"lowpass":{"type":"number"},"lowpassTo":{"type":"number"},"highpass":{"type":"number"},"pan":{"type":"number"},"vibrato":{"type":"number"},"notes":{"type":"array","items":{"type":"array","items":{"type":"number"}}},"every":{"type":"number"},"times":{"type":"number"}}}}}}
    """

    private struct Tone { var at, length, from, to: Double }

    /// The recipe, played. Whatever it says, it ends: length, layers and notes have limits.
    static func play(_ recipe: Recipe, most: Double = 5400 * rate, stopped: () -> Bool = { false }) throws -> [[Float]] {
        func value(_ number: Double?, _ usual: Double, _ range: ClosedRange<Double>) -> Double {
            guard let number, number.isFinite else { return usual }
            return min(max(number, range.lowerBound), range.upperBound)
        }
        let seconds = value(recipe.seconds, 1, 0.05...90), count = Int(seconds * rate)
        var left = [Float](repeating: 0, count: count), right = left
        // `most` samples are made in all. Forty layers from end to end are two thirds of it.
        var played = 0, room = most
        for (index, layer) in recipe.layers.prefix(40).enumerated() {
            let at = value(layer.at, 0, 0...90), volume = value(layer.volume, 0.5, 0...1), pan = value(layer.pan, 0, -1...1)
            let gainLeft = Float(volume * cos((pan + 1) * .pi / 4) * 1.414), gainRight = Float(volume * sin((pan + 1) * .pi / 4) * 1.414)
            let length = value(layer.length, seconds, 0.005...90)
            var tones: [Tone] = []
            if let notes = layer.notes {
                for note in notes where note.count >= 3 && note.allSatisfy(\.isFinite) {
                    let hertz = 440 * pow(2, (min(max(note[2], 0), 127) - 69) / 12)
                    tones.append(Tone(at: min(max(note[0], 0), 90), length: min(max(note[1], 0.005), 30), from: hertz, to: hertz))
                }
            } else {
                let from = value(layer.from, 440, 1...20_000)
                tones = [Tone(at: 0, length: length, from: from, to: value(layer.to, from, 1...20_000))]
            }
            for turn in 0..<Int(value(layer.times, 1, 1...2000)) {
                let later = Double(turn) * value(layer.every, length, 0.01...90)
                guard at + later < seconds else { break }
                for (number, tone) in tones.enumerated() {
                    played += 1
                    guard played <= 6000, room > 0, !stopped() else { break }
                    let start = Int((at + later + tone.at) * rate), size = min(Int(tone.length * rate), count - start)
                    guard start >= 0, size > 0 else { continue }
                    room -= Double(size)
                    let attack = max(value(layer.attack, 0.005, 0...30), 0.001), release = max(value(layer.release, 0.05, 0...30), 0.002)
                    let vibrato = value(layer.vibrato, 0, 0...12)
                    let low = layer.lowpass.map { value($0, 20_000, 20...20_000) }, lowTo = value(layer.lowpassTo, low ?? 20_000, 20...20_000)
                    let high = layer.highpass.map { value($0, 20, 10...18_000) }
                    var phase = 0.0, seed = UInt64(index * 7919 + number * 104_729 + turn * 31 + 1), filter = Filter(), cut = Filter()
                    let glides = tone.to != tone.from, sweeps = lowTo != low
                    for step in 0..<size {
                        let time = Double(step) / rate, part = Double(step) / Double(size)
                        var hertz = glides ? tone.from * pow(tone.to / tone.from, part) : tone.from
                        if vibrato > 0 { hertz *= pow(2, vibrato * sin(2 * .pi * 5.5 * time) / 12) }
                        let width = hertz / rate
                        phase += width
                        if phase >= 1 { phase -= floor(phase) }
                        var sample: Double
                        switch layer.wave {
                        case .sine: sample = sin(2 * .pi * phase)
                        case .triangle: sample = 4 * abs(phase - 0.5) - 1
                        case .saw: sample = 0.6 * (2 * phase - 1 - blep(phase, width))
                        case .square: sample = 0.5 * ((phase < 0.5 ? 1 : -1) + blep(phase, width) - blep(phase < 0.5 ? phase + 0.5 : phase - 0.5, width))
                        case .noise:
                            seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
                            sample = Double(Int64(bitPattern: seed)) / Double(Int64.max) * 0.8
                        }
                        if let low { sample = filter.low(sample, at: sweeps ? low * pow(lowTo / low, part) : low) }
                        if let high { sample -= cut.low(sample, at: high) }
                        let rise = min(time / attack, 1), fall = min((tone.length - time) / min(release, tone.length), 1)
                        let loud = Float(sample * rise * max(fall, 0) * max(fall, 0))
                        left[start + step] += loud * gainLeft
                        right[start + step] += loud * gainRight
                    }
                }
            }
        }
        if stopped() { throw Failure("Stopped.") }
        let space = value(recipe.reverb, 0, 0...1)
        if space > 0 { left = echoed(left, space, 0, loop: recipe.loop == true); right = echoed(right, space, 23, loop: recipe.loop == true) }
        let made = levelled([left, right])
        guard made[0].contains(where: { abs($0) > 0.001 }) || made[1].contains(where: { abs($0) > 0.001 }) else { throw Failure("It came out silent. Ask for it in another way.") }
        return made
    }

    /// Smooths the jump in a saw or square, which would otherwise ring.
    private static func blep(_ phase: Double, _ width: Double) -> Double {
        guard width > 0 else { return 0 }
        if phase < width { let x = phase / width; return x + x - x * x - 1 }
        if phase > 1 - width { let x = (phase - 1) / width; return x * x + x + x + 1 }
        return 0
    }

    private struct Filter {
        var one = 0.0, two = 0.0
        private var hertz = -1.0, part = 0.0

        init() {}

        mutating func low(_ sample: Double, at hertz: Double) -> Double {
            if hertz != self.hertz {
                self.hertz = hertz
                part = 1 - exp(-2 * .pi * min(hertz, rate * 0.45) / rate)
            }
            one += part * (sample - one)
            two += part * (one - two)
            return two
        }
    }

    private static func echoed(_ dry: [Float], _ amount: Double, _ spread: Int, loop: Bool) -> [Float] {
        var wet = [Float](repeating: 0, count: dry.count)
        // A loop hears its own end at its start.
        let passes = loop ? 2 : 1
        for delay in [1557, 1617, 1491, 1422, 1277, 1356] {
            var line = [Float](repeating: 0, count: delay + spread), place = 0, soft: Float = 0
            for pass in 0..<passes {
                for index in dry.indices {
                    let out = line[place]
                    soft = out * 0.75 + soft * 0.25
                    line[place] = dry[index] + soft * Float(0.72 + amount * 0.2)
                    place = place + 1 == line.count ? 0 : place + 1
                    if pass == passes - 1 { wet[index] += out / 6 }
                }
            }
        }
        let level = Float(amount * 0.6)
        return zip(dry, wet).map { $0 * (1 - level * 0.5) + $1 * level }
    }

    /// As loud as it goes without clipping.
    static func levelled(_ sides: [[Float]]) -> [[Float]] {
        let peak = sides.reduce(Float(0)) { max($0, vDSP.maximumMagnitude($1)) }
        guard peak > 0.0001, peak.isFinite else { return sides }
        return sides.map { $0.map { $0 * 0.89 / peak } }
    }

    // MARK: Files

    static func write(_ sides: [[Float]], to url: URL, rate: Double = StudioSound.rate) throws {
        try? FileManager.default.removeItem(at: url)
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: sides.count,
                                                               AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false], commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let count = sides.first?.count, count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(count)) else {
            throw Failure("There is nothing in it.")
        }
        buffer.frameLength = AVAudioFrameCount(count)
        for (index, side) in sides.enumerated() { side.withUnsafeBufferPointer { buffer.floatChannelData![index].update(from: $0.baseAddress!, count: count) } }
        try file.write(from: buffer)
    }

    /// From one part of the whole to another (0 to 1), with fades in seconds, as loud as it goes if asked.
    struct Trim: Equatable {
        var from = 0.0, to = 1.0, fadeIn = 0.0, fadeOut = 0.0, level = false
        var changes: Bool { self != Trim() }
    }

    /// How much of a file is held at once, in samples of each side.
    private static let chunk: AVAudioFrameCount = 65_536

    /// A sound of any length, a piece at a time: an hour of it would be gigabytes as numbers.
    static func trimmed(_ url: URL, _ trim: Trim, into out: URL, stopped: () -> Bool = { false }) throws {
        let file = try AVAudioFile(forReading: url), format = file.processingFormat, count = file.length
        guard count > 0, format.sampleRate > 0, let piece = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { throw Failure("There is nothing in it.") }
        let first = min(max(Int64(Double(count) * trim.from), 0), count - 1), last = min(max(Int64(Double(count) * trim.to), first + 1), count)
        let size = last - first, rise = min(Int64(max(trim.fadeIn, 0) * format.sampleRate), size), fall = min(Int64(max(trim.fadeOut, 0) * format.sampleRate), size)
        let sides = Int(min(format.channelCount, 2))
        func each(_ work: (AVAudioPCMBuffer) throws -> Void) throws {
            file.framePosition = first
            var at: Int64 = 0
            while at < size {
                if stopped() { throw Failure("Stopped.") }
                try file.read(into: piece, frameCount: AVAudioFrameCount(min(Int64(chunk), size - at)))
                let got = Int64(piece.frameLength)
                guard got > 0, let samples = piece.floatChannelData else { break }
                let risen = min(max(rise - at, 0), got), falls = min(max(size - fall - at, 0), got)
                for side in 0..<sides {
                    for step in 0..<risen { samples[side][Int(step)] *= Float(at + step) / Float(rise) }
                    for step in falls..<got { samples[side][Int(step)] *= Float(size - 1 - at - step) / Float(fall) }
                }
                try work(piece)
                at += got
            }
        }
        var gain: Float = 1
        if trim.level {
            var peak: Float = 0
            try each { piece in
                for side in 0..<sides { peak = max(peak, vDSP.maximumMagnitude(UnsafeBufferPointer(start: piece.floatChannelData![side], count: Int(piece.frameLength)))) }
            }
            if peak > 0.0001, peak.isFinite { gain = 0.89 / peak }
        }
        try? FileManager.default.removeItem(at: out)
        let made = try AVAudioFile(forWriting: out, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: sides,
                                                               AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false], commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let ready = AVAudioPCMBuffer(pcmFormat: made.processingFormat, frameCapacity: chunk) else { throw Failure("It couldn't be written.") }
        try each { piece in
            ready.frameLength = piece.frameLength
            for side in 0..<sides { vDSP_vsmul(piece.floatChannelData![side], 1, &gain, ready.floatChannelData![side], 1, vDSP_Length(piece.frameLength)) }
            try made.write(from: ready)
        }
    }

    /// How loud it is along its length, 0 to 1. Of a long one, only the start of each part is
    /// listened to.
    static func shape(_ url: URL, parts: Int = 300) -> [Float] {
        guard parts > 0, let file = try? AVAudioFile(forReading: url), file.length > 0,
              let piece = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunk) else { return [] }
        let format = file.processingFormat, size = max(file.length / Int64(parts), 1), long = Double(file.length) > format.sampleRate * 600
        var shape: [Float] = []
        for start in stride(from: 0, to: file.length, by: Int64.Stride(size)).prefix(parts) {
            if Task.isCancelled { return [] }
            if file.framePosition != start { file.framePosition = start }
            var left = min(long ? min(size, 16_384) : size, file.length - start), loud: Float = 0
            while left > 0 {
                guard (try? file.read(into: piece, frameCount: AVAudioFrameCount(min(Int64(chunk), left)))) != nil, piece.frameLength > 0, let samples = piece.floatChannelData else { break }
                for side in 0..<Int(min(format.channelCount, 2)) { loud = max(loud, vDSP.maximumMagnitude(UnsafeBufferPointer(start: samples[side], count: Int(piece.frameLength)))) }
                left -= Int64(piece.frameLength)
            }
            shape.append(loud.isFinite ? min(loud, 1) : 0)
        }
        return shape
    }

    static func seconds(_ url: URL) -> Double? {
        guard let file = try? AVAudioFile(forReading: url), file.fileFormat.sampleRate > 0 else { return nil }
        return Double(file.length) / file.fileFormat.sampleRate
    }

    // MARK: A voice

    struct Voice: Identifiable, Equatable {
        var id: String
        var name: String
        var better: Bool
    }

    /// The Mac's voices for your language, the best first.
    static func voices(for language: String = Locale.preferredLanguages.first ?? "en-US") -> [Voice] {
        let short = String(language.prefix(2))
        return AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(short) && !$0.identifier.contains("eloquence") && !$0.identifier.contains("speech.synthesis.voice") }
            .sorted { ($0.quality.rawValue, $1.name) > ($1.quality.rawValue, $0.name) }
            .map { voice in
                let kind = voice.quality == .default ? "" : voice.quality == .enhanced ? ", enhanced" : ", premium"
                return Voice(id: voice.identifier, name: "\(voice.name) (\(voice.language)\(kind))", better: voice.quality != .default)
            }
    }

    /// Reads a text into a file. `pace` is 0.5 to 1.5.
    @MainActor static func speak(_ text: String, voice: String?, pace: Double, to url: URL, run: StudioRun? = nil) async throws {
        let speaker = AVSpeechSynthesizer(), utterance = AVSpeechUtterance(string: String(text.prefix(10_000)))
        if let voice { utterance.voice = AVSpeechSynthesisVoice(identifier: voice) }
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * Float(min(max(pace, 0.5), 1.5))
        try? FileManager.default.removeItem(at: url)
        let taker = Taker(url: url)
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            taker.done = done
            run?.onStop {
                taker.finish(Failure("Stopped."))
                DispatchQueue.main.async { speaker.stopSpeaking(at: .immediate) }
            }
            speaker.write(utterance) { taker.take($0) }
            // A voice that has gone from the Mac says nothing at all.
            DispatchQueue.main.asyncAfter(deadline: .now() + 60 + Double(text.count) / 50) { taker.finish(Failure("The voice didn't answer. Pick another one.")) }
        }
        withExtendedLifetime(speaker) {}
    }

    private final class Taker: @unchecked Sendable {
        private let lock = NSLock()
        private var file: AVAudioFile?
        private var over = false
        private var count = 0
        let url: URL
        var done: CheckedContinuation<Void, Error>?

        init(url: URL) { self.url = url }

        func take(_ buffer: AVAudioBuffer) {
            guard let buffer = buffer as? AVAudioPCMBuffer else { return }
            if buffer.frameLength == 0 { return finish(count > 0 ? nil : Failure("There was nothing to read.")) }
            do {
                try lock.withLock {
                    guard !over else { return }
                    if file == nil {
                        file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: buffer.format.sampleRate,
                                                                           AVNumberOfChannelsKey: buffer.format.channelCount, AVLinearPCMBitDepthKey: 16],
                                               commonFormat: buffer.format.commonFormat, interleaved: buffer.format.isInterleaved)
                    }
                    try file?.write(from: buffer)
                    count += Int(buffer.frameLength)
                }
            } catch { finish(error) }
        }

        func finish(_ error: Error?) {
            let waiting = lock.withLock { () -> CheckedContinuation<Void, Error>? in
                guard !over else { return nil }
                over = true
                file = nil
                return done
            }
            if let error { waiting?.resume(throwing: error) } else { waiting?.resume() }
        }
    }
}
#endif
