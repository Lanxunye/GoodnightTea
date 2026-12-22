import AVFoundation
import FeatureWhiteNoise
import FeatureProps
import TeaAudioCore

enum StudioError: Error { case sample, empty, write, permission, start }

/// The tap and the stop button can arrive on different threads. Close the AAC file
/// under the same lock before handing its URL to the player or the library.
final class TrackWriter: @unchecked Sendable {
    private let lock = NSLock()
    private var file: AVAudioFile?
    private var audible = false
    private var failed = false

    init(url: URL) throws {
        file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100.0,
            AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 160000
        ])
    }

    var didFail: Bool { lock.withLock { failed } }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.withLock {
            guard let file, !failed else { return }
            do {
                try file.write(from: buffer)
                if !audible, let channels = buffer.floatChannelData {
                    audible = (0..<Int(buffer.frameLength)).contains { abs(channels[0][$0]) > 0.00001 }
                }
            } catch { failed = true }
        }
    }

    func finish() throws {
        try lock.withLock {
            file = nil
            if failed { throw StudioError.write }
            if !audible { throw StudioError.empty }
        }
    }
}

/// Dedicated bus records only this performance. No microphone or system audio tap.
final class StudioMix {
    let engine = AVAudioEngine()
    private let mix = AVAudioMixerNode()
    private let noise = AVAudioPlayerNode()
    private let candle = AVAudioPlayerNode()
    private let beat = AVAudioPlayerNode()
    private let bell = StudioVoices()
    private let gel = StudioVoices()
    private let writer: TrackWriter
    private let bells: [BellTone: AVAudioPCMBuffer]
    private let loops: [BellTone: AVAudioPCMBuffer]
    private let gels: [GelSound: AVAudioPCMBuffer]
    private let beats: [BeatPreset: AVAudioPCMBuffer]
    private var tone: BellTone
    private var texture = GelSound.organic
    private var preset: BeatPreset?
    private let bed: AVAudioPCMBuffer
    private let fire: AVAudioPCMBuffer
    private var tapped = false
    var failed: Bool { writer.didFail }
    static var format: AVAudioFormat { AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)! }

    init(url: URL, kind: ProceduralNoiseKind, tone: BellTone, nature: NatureSound? = nil,
         flame: CandleSound = .soft) throws {
        self.tone = tone
        bells = try Dictionary(uniqueKeysWithValues: BellTone.allCases.map { ($0, try Self.sample($0.url(loop: false))) })
        loops = try Dictionary(uniqueKeysWithValues: BellTone.allCases.map { ($0, try Self.sample($0.url(loop: true))) })
        gels = try Dictionary(uniqueKeysWithValues: GelSound.allCases.map { ($0, try Self.sample($0.url, loop: true)) })
        beats = try Dictionary(uniqueKeysWithValues: BeatPreset.allCases.map { ($0, try Self.beatBuffer($0)) })
        fire = try Self.sample(flame.url, loop: true)
        if let nature { bed = try Self.sample(nature.fileURL, loop: true) }
        else { bed = try Self.noiseBuffer(kind) }
        writer = try TrackWriter(url: url)
        engine.attach(mix)
        engine.connect(mix, to: engine.mainMixerNode, format: Self.format)
        for (node, format) in [(noise, bed.format), (candle, fire.format), (beat, Self.format)] {
            engine.attach(node)
            engine.connect(node, to: mix, format: format)
        }
        bell.attach(to: engine, mixer: mix, volume: 0.30)
        gel.attach(to: engine, mixer: mix, volume: 0.24)
        mix.outputVolume = 0.75
    }

    static func beatBuffer(_ preset: BeatPreset) throws -> AVAudioPCMBuffer {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100),
              let channels = buffer.floatChannelData else { throw StudioError.sample }
        buffer.frameLength = buffer.frameCapacity
        for (c, frequency) in [preset.left, preset.right].enumerated() {
            let step = 2 * Double.pi * Double(frequency) / 44100
            for i in 0..<44100 { channels[c][i] = Float(0.24 * sin(step * Double(i))) }
        }
        return buffer
    }

    private static func noiseBuffer(_ kind: ProceduralNoiseKind) throws -> AVAudioPCMBuffer {
        let length = 44100 * 6
        guard let signal = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(length)),
              let channels = signal.floatChannelData else { throw StudioError.sample }
        signal.frameLength = signal.frameCapacity
        var gen = WhiteNoiseSignalGenerator(seed: .random(in: 1 ... UInt64.max))
        let samples = gen.render(kind: kind, frameCount: length)
        for channel in 0..<2 { channels[channel].update(from: samples, count: length) }
        splice(signal)
        return signal
    }

    private static func sample(_ url: URL?, loop: Bool = false) throws -> AVAudioPCMBuffer {
        guard let url else { throw StudioError.sample }
        let file = try AVAudioFile(forReading: url)
        let frames = min(file.length, Int64(file.processingFormat.sampleRate * 30))
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
            frameCapacity: AVAudioFrameCount(frames)) else { throw StudioError.sample }
        try file.read(into: buffer)
        guard buffer.frameLength > 0 else { throw StudioError.sample }
        if loop { splice(buffer) }
        return buffer
    }

    private static func splice(_ buffer: AVAudioPCMBuffer) {
        let count = Int(buffer.frameLength)
        let fade = min(2048, count / 4)
        guard fade > 0, let channels = buffer.floatChannelData else { return }
        for c in 0..<Int(buffer.format.channelCount) {
            let samples = channels[c]
            for i in 0..<fade {
                let t = Float(i) / Float(fade)
                samples[i] = samples[i] * t + samples[count - fade + i] * (1 - t)
            }
        }
        buffer.frameLength -= AVAudioFrameCount(fade)
    }

    func levels(noise level: Double, candle crackle: Double) {
        noise.volume = Float(level)
        candle.volume = Float(crackle)
    }

    func start() throws {
        mix.installTap(onBus: 0, bufferSize: 2048, format: nil) { [writer] buffer, _ in
            writer.append(buffer)
        }
        tapped = true
        noise.scheduleBuffer(bed, at: nil, options: .loops)
        candle.scheduleBuffer(fire, at: nil, options: .loops)
        try engine.start()
        noise.play()
        candle.play()
    }

    func selectBeat(_ next: BeatPreset?, volume: Double) {
        beat.volume = Float(volume)
        guard next != preset, engine.isRunning else { return }
        beat.stop()
        preset = next
        if let next, let signal = beats[next] {
            beat.scheduleBuffer(signal, at: nil, options: .loops)
            beat.play()
        }
    }

    func selectEffects(_ next: BellTone, _ gelSound: GelSound) {
        if tone != next && bell.repeating { bell.repeatSound(loops[next]) }
        if texture != gelSound && gel.repeating { gel.repeatSound(gels[gelSound]) }
        tone = next
        texture = gelSound
    }

    func accent(isBell: Bool) {
        guard engine.isRunning else { return }
        if isBell { bell.hit(bells[tone]) } else { gel.hit(gels[texture]) }
    }

    func repeatEffect(isBell: Bool, enabled: Bool) {
        guard engine.isRunning else { return }
        if isBell { bell.repeatSound(enabled ? loops[tone] : nil) }
        else { gel.repeatSound(enabled ? gels[texture] : nil) }
    }

    func stop() throws {
        engine.stop()
        if tapped { mix.removeTap(onBus: 0); tapped = false }
        try writer.finish()
    }
}

/// Rotate two short voices so a quick second tap does not truncate the first.
private final class StudioVoices {
    private let hits = [AVAudioPlayerNode(), AVAudioPlayerNode()]
    private let sustained = AVAudioPlayerNode()
    private var index = 0
    var repeating: Bool { sustained.isPlaying }

    func attach(to engine: AVAudioEngine, mixer: AVAudioMixerNode, volume: Float) {
        for node in hits + [sustained] {
            engine.attach(node)
            engine.connect(node, to: mixer, format: StudioMix.format)
            node.volume = volume
        }
    }

    func hit(_ buffer: AVAudioPCMBuffer?) {
        guard let buffer else { return }
        let node = hits[index]
        index = (index + 1) % hits.count
        node.scheduleBuffer(buffer, at: nil, options: .interrupts)
        if !node.isPlaying { node.play() }
    }

    func repeatSound(_ buffer: AVAudioPCMBuffer?) {
        sustained.stop()
        guard let buffer else { return }
        for node in hits { node.stop() }
        sustained.scheduleBuffer(buffer, at: nil, options: .loops)
        sustained.play()
    }
}
