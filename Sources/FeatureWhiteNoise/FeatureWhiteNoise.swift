import AVFoundation
import TeaAudioCore
import Foundation

#if os(iOS)
import UIKit
#endif

public enum ProceduralNoiseKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case white, pink, brown
    public var id: String { rawValue }
    public var displayName: String {
        switch self { case .white: "白噪音"; case .pink: "粉红噪音"; case .brown: "棕噪音" }
    }
}

public struct EnvironmentSoundLicense: Codable, Sendable, Equatable, Hashable {
    public var licenseName: String
    public var attribution: String
    public var sourceURL: URL?
    public init(licenseName: String, attribution: String, sourceURL: URL? = nil) {
        self.licenseName = licenseName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.attribution = attribution.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sourceURL = sourceURL
    }
    public var isExplicit: Bool { !licenseName.isEmpty && !attribution.isEmpty }
}

public struct LicensedEnvironmentSound: Identifiable, Codable, Sendable, Equatable, Hashable {
    public let id: UUID
    public var title: String
    public var localFileURL: URL
    public var license: EnvironmentSoundLicense
    public init(id: UUID = UUID(), title: String, localFileURL: URL,
                license: EnvironmentSoundLicense) {
        self.id = id; self.title = title; self.localFileURL = localFileURL; self.license = license
    }
}

public enum WhiteNoiseSource: Codable, Sendable, Equatable, Hashable {
    case procedural(ProceduralNoiseKind)
    case nature(NatureSound)
    case environment(LicensedEnvironmentSound)
    public var displayName: String {
        switch self {
        case let .procedural(kind): kind.displayName
        case let .nature(sound): sound.title
        case let .environment(sound): sound.title
        }
    }
}

public struct WhiteNoisePreset: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var name: String
    public var source: WhiteNoiseSource
    public var volume: Double
    public var fade: PlaybackFade
    public var stopAfter: Milliseconds?
    public var isBuiltIn: Bool
    public init(id: UUID = UUID(), name: String, source: WhiteNoiseSource,
                volume: Double = WhiteNoiseEngine.defaultSafeVolume,
                fade: PlaybackFade = .init(fadeIn: 1_500, fadeOut: 1_500),
                stopAfter: Milliseconds? = nil, isBuiltIn: Bool = false) {
        self.id = id; self.name = name; self.source = source; self.volume = volume
        self.fade = fade; self.stopAfter = stopAfter; self.isBuiltIn = isBuiltIn
    }

    public static let builtIns: [Self] = [
        .init(name: "柔和粉噪", source: .procedural(.pink), volume: 0.20,
              fade: .init(fadeIn: 2_000, fadeOut: 2_000), isBuiltIn: true),
        .init(name: "低沉棕噪", source: .procedural(.brown), volume: 0.18,
              fade: .init(fadeIn: 2_000, fadeOut: 2_000), isBuiltIn: true),
        .init(name: "纯净白噪", source: .procedural(.white), volume: 0.16,
              fade: .init(fadeIn: 2_000, fadeOut: 2_000), isBuiltIn: true)
    ]
}

public enum WhiteNoisePlaybackState: String, Codable, Sendable, Equatable {
    case idle, playing, paused, interrupted, stopped, failed
}

public struct WhiteNoiseSnapshot: Codable, Sendable, Equatable {
    public var source: WhiteNoiseSource?
    public var state: WhiteNoisePlaybackState
    public var volume: Double
    public var effectiveVolume: Double
    public var stopAt: Date?
    public var lastSystemEvent: PlaybackSystemEvent?
    public init(source: WhiteNoiseSource? = nil, state: WhiteNoisePlaybackState = .idle,
                volume: Double = WhiteNoiseEngine.defaultSafeVolume, effectiveVolume: Double = 0,
                stopAt: Date? = nil, lastSystemEvent: PlaybackSystemEvent? = nil) {
        self.source = source; self.state = state; self.volume = volume
        self.effectiveVolume = effectiveVolume; self.stopAt = stopAt
        self.lastSystemEvent = lastSystemEvent
    }
}

public struct HearingRiskWarning: Error, Codable, Sendable, Equatable {
    public var volume: Double
    public var plannedDuration: Milliseconds?
    public var message: String
    public init(volume: Double, plannedDuration: Milliseconds?) {
        self.volume = volume; self.plannedDuration = plannedDuration
        self.message = "高音量长时间播放可能增加听力风险。请降低系统和白噪音音量，并定时休息。"
    }
}

public enum WhiteNoiseEngineError: Error, Sendable, Equatable {
    case invalidVolume
    case invalidDuration
    case missingOrInvalidEnvironmentLicense
    case environmentFileUnavailable
    case hearingRiskAcknowledgementRequired(HearingRiskWarning)
    case noPreparedSource
}

/// Stateful deterministic generator used by both the real-time node and offline tests.
public struct WhiteNoiseSignalGenerator: Sendable {
    private var rng: UInt64
    private var pink0 = 0.0, pink1 = 0.0, pink2 = 0.0
    private var brown = 0.0
    public init(seed: UInt64 = 0xC0FFEE) { rng = seed == 0 ? 1 : seed }

    public mutating func render(kind: ProceduralNoiseKind, frameCount: Int) -> [Float] {
        guard frameCount > 0 else { return [] }
        return (0..<frameCount).map { _ in Float(next(kind: kind)) }
    }

    private mutating func next(kind: ProceduralNoiseKind) -> Double {
        rng = rng &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        let white = Double(Int64(bitPattern: rng)) / Double(Int64.max)
        let value: Double
        switch kind {
        case .white:
            value = white * 0.30
        case .pink:
            pink0 = 0.99765 * pink0 + white * 0.0990460
            pink1 = 0.96300 * pink1 + white * 0.2965164
            pink2 = 0.57000 * pink2 + white * 1.0526913
            value = (pink0 + pink1 + pink2 + white * 0.1848) * 0.055
        case .brown:
            brown = (brown + 0.025 * white) / 1.025
            value = brown * 0.65
        }
        return min(0.35, max(-0.35, value))
    }
}

public enum WhiteNoiseDSP {
    public static func peak(_ samples: [Float]) -> Float { samples.lazy.map { abs($0) }.max() ?? 0 }

    /// Removes a hard file-loop boundary by overlapping the tail into the head. The returned
    /// buffer is shorter by crossfadeFrames and can be scheduled with AVAudioPlayerNode.loops.
    public static func seamlessLoop(_ samples: [Float], crossfadeFrames: Int) -> [Float] {
        let count = min(max(0, crossfadeFrames), max(0, samples.count / 4))
        guard count > 1 else { return samples }
        var output = Array(samples[count..<(samples.count - count)])
        var overlap: [Float] = []; overlap.reserveCapacity(count)
        for index in 0..<count {
            let t = Float(index) / Float(count - 1)
            let tail = samples[samples.count - count + index]
            let head = samples[index]
            overlap.append(tail * (1 - t) + head * t)
        }
        output.insert(contentsOf: overlap, at: 0)
        return output
    }

    /// Reference offline mix with saturation. Runtime layers share one playback-owned session;
    /// procedural output also reserves headroom before reaching the system mixer.
    public static func mix(main: [Float], noise: [Float], noiseVolume: Double) -> [Float] {
        let count = max(main.count, noise.count)
        guard count > 0 else { return [] }
        return (0..<count).map { index in
            let a = index < main.count ? main[index] : 0
            let b = index < noise.count ? noise[index] * Float(min(1, max(0, noiseVolume))) : 0
            return min(1, max(-1, a + b))
        }
    }
}

protocol WhiteNoiseRendering: Sendable {
    func load(_ source: WhiteNoiseSource) async throws
    func play() async throws
    func pause() async
    func stop() async
    func setVolume(_ volume: Float) async
}

public actor WhiteNoiseEngine {
    public static let defaultSafeVolume = 0.20
    public static let hearingRiskVolumeThreshold = 0.70
    public static let hearingRiskDurationThreshold = Milliseconds(rawValue: 30 * 60 * 1_000)

    private let audioSession: any AudioSessionCoordinating
    private let renderer: any WhiteNoiseRendering
    private var snapshotValue = WhiteNoiseSnapshot()
    private var fade = PlaybackFade(fadeIn: 1_500, fadeOut: 1_500)
    private var fadeGeneration: UInt64 = 0
    private var timerTask: Task<Void, Never>?
    private var subscribers: [UUID: AsyncStream<WhiteNoiseSnapshot>.Continuation] = [:]
    private var notificationTokens: [NSObjectProtocol] = []

    public init(audioSession: any AudioSessionCoordinating,
                fade: PlaybackFade = .init(fadeIn: 1_500, fadeOut: 1_500)) {
        self.audioSession = audioSession; self.fade = fade; self.renderer = AVWhiteNoiseRenderer()
    }

    init(audioSession: any AudioSessionCoordinating, renderer: any WhiteNoiseRendering,
         fade: PlaybackFade = .disabled) {
        self.audioSession = audioSession; self.renderer = renderer; self.fade = fade
    }

    public static func hearingRiskWarning(volume: Double,
                                          plannedDuration: Milliseconds?) -> HearingRiskWarning? {
        guard volume >= hearingRiskVolumeThreshold,
              plannedDuration == nil || plannedDuration! >= hearingRiskDurationThreshold else { return nil }
        return .init(volume: volume, plannedDuration: plannedDuration)
    }

    @discardableResult public func start(source: WhiteNoiseSource,
                                         volume: Double = defaultSafeVolume,
                                         stopAfter: Milliseconds? = nil,
                                         hearingRiskAcknowledged: Bool = false) async throws -> WhiteNoiseSnapshot {
        try Task.checkCancellation(); try validate(source: source, volume: volume, duration: stopAfter)
        if let warning = Self.hearingRiskWarning(volume: volume, plannedDuration: stopAfter),
           !hearingRiskAcknowledged { throw WhiteNoiseEngineError.hearingRiskAcknowledgementRequired(warning) }
        installLifecycleObserversIfNeeded()
        if snapshotValue.state == .playing {
            invalidateFade(); let switchGeneration = fadeGeneration
            await ramp(to: 0, duration: 120, generation: switchGeneration)
            await renderer.stop()
        }
        timerTask?.cancel(); invalidateFade()
        try await audioSession.acquire(for: .whiteNoise)
        do {
            await renderer.setVolume(0)
            try await renderer.load(source)
            try await renderer.play()
            snapshotValue.source = source; snapshotValue.state = .playing
            snapshotValue.volume = volume; snapshotValue.effectiveVolume = 0
            snapshotValue.stopAt = stopAfter.map { Date().addingTimeInterval(Double($0.rawValue) / 1_000) }
            publish()
            scheduleTimer(stopAfter)
            await ramp(to: volume, duration: fade.fadeIn, generation: fadeGeneration)
            return snapshotValue
        } catch {
            snapshotValue.state = .failed; publish()
            await audioSession.release(for: .whiteNoise)
            throw error
        }
    }

    @discardableResult public func apply(_ preset: WhiteNoisePreset,
                                         hearingRiskAcknowledged: Bool = false) async throws -> WhiteNoiseSnapshot {
        fade = preset.fade
        return try await start(source: preset.source, volume: preset.volume,
                               stopAfter: preset.stopAfter,
                               hearingRiskAcknowledged: hearingRiskAcknowledged)
    }

    @discardableResult public func switchSource(to source: WhiteNoiseSource) async throws -> WhiteNoiseSnapshot {
        try validate(source: source, volume: snapshotValue.volume, duration: nil)
        guard snapshotValue.state == .playing else {
            snapshotValue.source = source; try await renderer.load(source); publish(); return snapshotValue
        }
        invalidateFade(); let generation = fadeGeneration
        await ramp(to: 0, duration: 120, generation: generation)
        guard generation == fadeGeneration else { return snapshotValue }
        try await renderer.load(source); await renderer.setVolume(0); try await renderer.play()
        snapshotValue.source = source; publish()
        await ramp(to: snapshotValue.volume, duration: 120, generation: generation)
        return snapshotValue
    }

    @discardableResult public func setVolume(_ volume: Double,
                                             hearingRiskAcknowledged: Bool = false) async throws -> WhiteNoiseSnapshot {
        try validateVolume(volume)
        let remaining = snapshotValue.stopAt.map { Milliseconds(rawValue: max(0, Int64($0.timeIntervalSinceNow * 1_000))) }
        if let warning = Self.hearingRiskWarning(volume: volume, plannedDuration: remaining),
           !hearingRiskAcknowledged { throw WhiteNoiseEngineError.hearingRiskAcknowledgementRequired(warning) }
        snapshotValue.volume = volume; invalidateFade(); let generation = fadeGeneration
        await ramp(to: volume, duration: 100, generation: generation)
        return snapshotValue
    }

    public func setFade(_ value: PlaybackFade) throws {
        guard value.fadeIn.rawValue >= 0, value.fadeOut.rawValue >= 0 else {
            throw WhiteNoiseEngineError.invalidDuration
        }
        fade = value
    }

    @discardableResult public func setStopTimer(_ duration: Milliseconds?) throws -> WhiteNoiseSnapshot {
        if let duration, duration.rawValue <= 0 { throw WhiteNoiseEngineError.invalidDuration }
        timerTask?.cancel(); timerTask = nil
        snapshotValue.stopAt = duration.map { Date().addingTimeInterval(Double($0.rawValue) / 1_000) }
        if snapshotValue.state == .playing { scheduleTimer(duration) }
        publish(); return snapshotValue
    }

    @discardableResult public func pause() async -> WhiteNoiseSnapshot {
        guard snapshotValue.state == .playing else { return snapshotValue }
        invalidateFade(); let generation = fadeGeneration
        await ramp(to: 0, duration: fade.fadeOut, generation: generation)
        guard generation == fadeGeneration else { return snapshotValue }
        await renderer.pause(); await audioSession.release(for: .whiteNoise)
        snapshotValue.state = .paused; publish(); return snapshotValue
    }

    @discardableResult public func resume(hearingRiskAcknowledged: Bool = false) async throws -> WhiteNoiseSnapshot {
        guard snapshotValue.source != nil else { throw WhiteNoiseEngineError.noPreparedSource }
        guard snapshotValue.state != .playing else { return snapshotValue }
        let remaining = snapshotValue.stopAt.map { Milliseconds(rawValue: max(0, Int64($0.timeIntervalSinceNow * 1_000))) }
        if let warning = Self.hearingRiskWarning(volume: snapshotValue.volume, plannedDuration: remaining),
           !hearingRiskAcknowledged { throw WhiteNoiseEngineError.hearingRiskAcknowledgementRequired(warning) }
        try await audioSession.acquire(for: .whiteNoise); try await renderer.play()
        snapshotValue.state = .playing; snapshotValue.effectiveVolume = 0; publish()
        invalidateFade(); await ramp(to: snapshotValue.volume, duration: fade.fadeIn, generation: fadeGeneration)
        return snapshotValue
    }

    @discardableResult public func stop() async -> WhiteNoiseSnapshot {
        await stop(immediately: false)
    }

    @discardableResult package func stop(immediately: Bool) async -> WhiteNoiseSnapshot {
        timerTask?.cancel(); timerTask = nil; invalidateFade(); let generation = fadeGeneration
        if !immediately && snapshotValue.state == .playing {
            await ramp(to: 0, duration: fade.fadeOut, generation: generation)
        }
        guard generation == fadeGeneration else { return snapshotValue }
        await renderer.stop(); await audioSession.release(for: .whiteNoise)
        snapshotValue.state = .stopped; snapshotValue.effectiveVolume = 0; snapshotValue.stopAt = nil
        publish(); return snapshotValue
    }

    @discardableResult public func processSystemEvent(_ event: PlaybackSystemEvent) async -> WhiteNoiseSnapshot {
        snapshotValue.lastSystemEvent = event
        switch event {
        case .interruptionBegan, .oldRouteUnavailable:
            if snapshotValue.state == .playing {
                invalidateFade(); let generation = fadeGeneration
                await ramp(to: 0, duration: 80, generation: generation)
                await renderer.pause(); await audioSession.release(for: .whiteNoise)
                snapshotValue.state = event == .interruptionBegan ? .interrupted : .paused
            }
        case .interruptionEnded:
            if snapshotValue.state == .interrupted { snapshotValue.state = .paused }
        case .routeChanged, .enteredForeground:
            break // Never auto-resume after a route or lifecycle event.
        }
        publish(); return snapshotValue
    }

    public func reconcileAfterForeground() -> WhiteNoiseSnapshot {
        snapshotValue.lastSystemEvent = .enteredForeground; publish(); return snapshotValue
    }
    public func snapshot() -> WhiteNoiseSnapshot { snapshotValue }
    public func updates() -> AsyncStream<WhiteNoiseSnapshot> {
        AsyncStream(bufferingPolicy: .bufferingNewest(2)) { continuation in
            let id = UUID(); subscribers[id] = continuation; continuation.yield(snapshotValue)
            continuation.onTermination = { [weak self] _ in Task { await self?.removeSubscriber(id) } }
        }
    }

    private func validate(source: WhiteNoiseSource, volume: Double, duration: Milliseconds?) throws {
        try validateVolume(volume)
        if let duration, duration.rawValue <= 0 { throw WhiteNoiseEngineError.invalidDuration }
        if case let .environment(sound) = source {
            guard sound.localFileURL.isFileURL, sound.license.isExplicit else {
                throw WhiteNoiseEngineError.missingOrInvalidEnvironmentLicense
            }
            guard FileManager.default.isReadableFile(atPath: sound.localFileURL.path) else {
                throw WhiteNoiseEngineError.environmentFileUnavailable
            }
        }
    }
    private func validateVolume(_ volume: Double) throws {
        guard volume.isFinite, (0...1).contains(volume) else { throw WhiteNoiseEngineError.invalidVolume }
    }
    private func scheduleTimer(_ duration: Milliseconds?) {
        guard let duration else { return }
        let end = ContinuousClock.now + .milliseconds(duration.rawValue)
        timerTask = Task { [weak self] in
            do { try await Task.sleep(until: end, clock: .continuous) }
            catch { return }
            await self?.timerExpired()
        }
    }

    private func timerExpired() async {
        guard !Task.isCancelled else { return }
        timerTask = nil
        await stop()
    }
    private func ramp(to target: Double, duration: Milliseconds, generation: UInt64) async {
        let start = snapshotValue.effectiveVolume
        guard duration.rawValue > 0 else { await renderer.setVolume(Float(target)); snapshotValue.effectiveVolume = target; publish(); return }
        let steps = max(1, Int(duration.rawValue / 20))
        for step in 1...steps {
            guard generation == fadeGeneration, !Task.isCancelled else { return }
            let value = start + (target - start) * Double(step) / Double(steps)
            await renderer.setVolume(Float(value)); snapshotValue.effectiveVolume = value; publish()
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
    private func invalidateFade() { fadeGeneration &+= 1 }
    private func publish() { for item in subscribers.values { item.yield(snapshotValue) } }
    private func removeSubscriber(_ id: UUID) { subscribers[id] = nil }

    private func installLifecycleObserversIfNeeded() {
        guard notificationTokens.isEmpty else { return }
#if os(iOS)
        let center = NotificationCenter.default
        notificationTokens.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                                      object: nil, queue: nil) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard let raw, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            Task { _ = await self?.processSystemEvent(type == .began ? .interruptionBegan : .interruptionEnded) }
        })
        notificationTokens.append(center.addObserver(forName: AVAudioSession.routeChangeNotification,
                                                      object: nil, queue: nil) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            guard let raw, let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
            Task { _ = await self?.processSystemEvent(reason == .oldDeviceUnavailable ? .oldRouteUnavailable : .routeChanged) }
        })
        notificationTokens.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification,
                                                      object: nil, queue: nil) { [weak self] _ in
            Task { _ = await self?.processSystemEvent(.enteredForeground) }
        })
#endif
    }
}

actor AVWhiteNoiseRenderer: WhiteNoiseRendering {
    private let engine = AVAudioEngine()
    private let layerMixer = AVAudioMixerNode()
    private var sourceNode: AVAudioSourceNode?
    private var playerNode: AVAudioPlayerNode?
    private var environmentBuffer: AVAudioPCMBuffer?
    private var targetVolume: Float = 0

    init() { engine.attach(layerMixer); engine.connect(layerMixer, to: engine.mainMixerNode, format: nil) }

    func load(_ source: WhiteNoiseSource) async throws {
        engine.stop(); sourceNode.map { engine.detach($0) }; playerNode.map { engine.detach($0) }
        sourceNode = nil; playerNode = nil; environmentBuffer = nil
        switch source {
        case let .procedural(kind):
            let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
            let state = RealtimeNoiseState(kind: kind)
            let node = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList in
                state.fill(audioBufferList, frames: Int(frameCount)); return noErr
            }
            sourceNode = node; engine.attach(node); engine.connect(node, to: layerMixer, format: format)
        case let .nature(sound):
            guard let url = sound.fileURL else { throw WhiteNoiseEngineError.environmentFileUnavailable }
            try loadFile(url)
        case let .environment(sound):
            try loadFile(sound.localFileURL)
        }
        layerMixer.outputVolume = targetVolume; engine.prepare()
    }

    private func loadFile(_ url: URL) throws {
        let file = try AVAudioFile(forReading: url)
        guard let capacity = AVAudioFrameCount(exactly: file.length) else {
            throw WhiteNoiseEngineError.environmentFileUnavailable
        }
        guard capacity > 2, let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                        frameCapacity: capacity) else {
            throw WhiteNoiseEngineError.environmentFileUnavailable
        }
        try file.read(into: input)
        environmentBuffer = Self.crossfaded(input, frames: min(1_024, Int(input.frameLength / 8)))
        let node = AVAudioPlayerNode(); playerNode = node; engine.attach(node)
        engine.connect(node, to: layerMixer, format: environmentBuffer?.format)
    }

    func play() async throws {
        if !engine.isRunning { try engine.start() }
        if let playerNode, let environmentBuffer, !playerNode.isPlaying {
            playerNode.scheduleBuffer(environmentBuffer, at: nil, options: .loops,
                                      completionCallbackType: .dataConsumed) { _ in }
            playerNode.play()
        }
    }
    func pause() async { playerNode?.pause(); engine.pause() }
    func stop() async { playerNode?.stop(); engine.stop() }
    func setVolume(_ volume: Float) async { targetVolume = volume; layerMixer.outputVolume = volume }

    private static func crossfaded(_ input: AVAudioPCMBuffer, frames: Int) -> AVAudioPCMBuffer {
        guard frames > 1, let channels = input.floatChannelData,
              let output = AVAudioPCMBuffer(pcmFormat: input.format,
                                            frameCapacity: input.frameLength - AVAudioFrameCount(frames)) else { return input }
        let inputCount = Int(input.frameLength), outputCount = inputCount - frames
        output.frameLength = AVAudioFrameCount(outputCount)
        guard let outputChannels = output.floatChannelData else { return input }
        for channel in 0..<Int(input.format.channelCount) {
            for index in 0..<frames {
                let t = Float(index) / Float(frames - 1)
                outputChannels[channel][index] = channels[channel][inputCount - frames + index] * (1 - t)
                    + channels[channel][index] * t
            }
            if outputCount > frames {
                for index in frames..<outputCount { outputChannels[channel][index] = channels[channel][index] }
            }
        }
        return output
    }
}

private final class RealtimeNoiseState: @unchecked Sendable {
    private var generator = WhiteNoiseSignalGenerator(seed: UInt64.random(in: 1...UInt64.max))
    private let kind: ProceduralNoiseKind
    init(kind: ProceduralNoiseKind) { self.kind = kind }
    func fill(_ audioBufferList: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        let samples = generator.render(kind: kind, frameCount: frames)
        for buffer in UnsafeMutableAudioBufferListPointer(audioBufferList) {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            for frame in 0..<frames { data[frame] = samples[frame] }
        }
    }
}

public actor WhiteNoisePresetStore {
    private let fileURL: URL
    private var customs: [WhiteNoisePreset]?
    public init(rootDirectory: URL? = nil) {
        let root = rootDirectory ?? FileManager.default.urls(for: .applicationSupportDirectory,
                                                              in: .userDomainMask)[0]
            .appendingPathComponent("GoodnightTea/WhiteNoise", isDirectory: true)
        fileURL = root.appendingPathComponent("presets-v1.json")
    }
    public func presets() throws -> [WhiteNoisePreset] {
        try loadIfNeeded(); return WhiteNoisePreset.builtIns + (customs ?? [])
    }
    public func save(_ preset: WhiteNoisePreset) throws {
        try loadIfNeeded(); var copy = preset; copy.isBuiltIn = false
        customs?.removeAll { $0.id == copy.id }; customs?.append(copy); try persist()
    }
    public func remove(id: UUID) throws {
        try loadIfNeeded(); customs?.removeAll { $0.id == id }; try persist()
    }
    private func loadIfNeeded() throws {
        guard customs == nil else { return }
        if FileManager.default.fileExists(atPath: fileURL.path) {
            customs = try JSONDecoder().decode([WhiteNoisePreset].self, from: Data(contentsOf: fileURL))
        } else { customs = [] }
    }
    private func persist() throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try JSONEncoder().encode(customs ?? []).write(to: fileURL, options: .atomic)
        try ProtectedStorage.secure(fileURL, level: .complete)
    }
}

public actor LicensedEnvironmentSoundLibrary {
    private let directory: URL
    public init(rootDirectory: URL? = nil) {
        let root = rootDirectory ?? FileManager.default.urls(for: .applicationSupportDirectory,
                                                              in: .userDomainMask)[0]
            .appendingPathComponent("GoodnightTea/WhiteNoise", isDirectory: true)
        directory = root.appendingPathComponent("EnvironmentSounds", isDirectory: true)
    }

    public func importSound(from source: URL, title: String,
                            license: EnvironmentSoundLicense) throws -> LicensedEnvironmentSound {
        guard license.isExplicit else { throw WhiteNoiseEngineError.missingOrInvalidEnvironmentLicense }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { throw WhiteNoiseEngineError.missingOrInvalidEnvironmentLicense }
        let accessed = source.startAccessingSecurityScopedResource()
        defer { if accessed { source.stopAccessingSecurityScopedResource() } }
        guard source.isFileURL, FileManager.default.isReadableFile(atPath: source.path) else {
            throw WhiteNoiseEngineError.environmentFileUnavailable
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let id = UUID()
        let ext = source.pathExtension.isEmpty ? "caf" : source.pathExtension.lowercased()
        let destination = directory.appendingPathComponent("\(id.uuidString).\(ext)")
        do { try FileManager.default.copyItem(at: source, to: destination) }
        catch { throw WhiteNoiseEngineError.environmentFileUnavailable }
        try ProtectedStorage.secure(destination, level: .afterFirstUnlock)
        return .init(id: id, title: cleanTitle, localFileURL: destination, license: license)
    }
}

public enum FeatureWhiteNoiseModule: Sendable {}
