import AVFoundation
import TeaAudioCore
import Foundation

#if canImport(CoreMotion)
import CoreMotion
#endif
#if os(iOS) && canImport(CoreHaptics)
import CoreHaptics
#endif

public enum VirtualPropID {
    public static let bell = VirtualPropKind.bell.rawValue
    public static let slime = VirtualPropKind.slime.rawValue
    /// Legacy identifier retained for decoding old event logs only.
    public static let fingerSnap = "virtual-finger-snap"
    public static let candle = VirtualPropKind.candle.rawValue
}

public struct PropFeedbackPreferences: Codable, Sendable, Equatable {
    public var soundEnabled: Bool
    public var hapticsEnabled: Bool
    public var reduceMotion: Bool
    public init(soundEnabled: Bool = true, hapticsEnabled: Bool = true,
                reduceMotion: Bool = false) {
        self.soundEnabled = soundEnabled; self.hapticsEnabled = hapticsEnabled
        self.reduceMotion = reduceMotion
    }
}

public enum CandleState: String, Codable, Sendable, Equatable { case unlit, lit }

public enum SlimeInteractionPhase: String, Codable, Sendable, Equatable {
    case press
    case drag
    case release
}

public struct VirtualPropsSnapshot: Codable, Sendable, Equatable {
    public var preferences: PropFeedbackPreferences
    public var bellMotionRequested: Bool
    public var bellMotionSampling: Bool
    public var bellEndsAt: Date?
    public var bellStartedAt: Date?
    public var motionAvailable: Bool
    public var hapticsAvailable: Bool
    public var candleState: CandleState
    public var candleScheduledAt: Date?
    public var candleExtinguishAt: Date?
    public var lastEvent: PropEvent?
    public init(preferences: PropFeedbackPreferences = .init(), bellMotionRequested: Bool = false,
                bellMotionSampling: Bool = false, motionAvailable: Bool = false,
                hapticsAvailable: Bool = false, candleState: CandleState = .unlit,
                candleScheduledAt: Date? = nil, candleExtinguishAt: Date? = nil,
                lastEvent: PropEvent? = nil) {
        self.preferences = preferences; self.bellMotionRequested = bellMotionRequested
        self.bellMotionSampling = bellMotionSampling; self.motionAvailable = motionAvailable
        self.hapticsAvailable = hapticsAvailable; self.candleState = candleState
        self.candleScheduledAt = candleScheduledAt
        self.candleExtinguishAt = candleExtinguishAt; self.lastEvent = lastEvent
    }
}

public struct BellMotionSample: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var z: Double
    public var timestamp: TimeInterval
    public init(x: Double, y: Double, z: Double, timestamp: TimeInterval) {
        self.x = x; self.y = y; self.z = z; self.timestamp = timestamp
    }
    public var magnitude: Double { sqrt(x * x + y * y + z * z) }
}

/// Requires two strong, opposite user-acceleration impulses inside a short window, then applies
/// a cooldown. Gravity is excluded by using CMDeviceMotion.userAcceleration.
public struct BellShakeDetector: Sendable {
    public var impulseThreshold: Double
    public var pairingWindow: TimeInterval
    public var cooldown: TimeInterval
    private var firstImpulse: BellMotionSample?
    private var lastTriggerAt: TimeInterval?

    public init(impulseThreshold: Double = 0.70, pairingWindow: TimeInterval = 0.30,
                cooldown: TimeInterval = 0.38) {
        self.impulseThreshold = impulseThreshold; self.pairingWindow = pairingWindow
        self.cooldown = cooldown
    }

    public mutating func process(_ sample: BellMotionSample) -> Bool {
        guard sample.magnitude >= impulseThreshold else {
            if let firstImpulse, sample.timestamp - firstImpulse.timestamp > pairingWindow {
                self.firstImpulse = nil
            }
            return false
        }
        if let lastTriggerAt, sample.timestamp - lastTriggerAt < cooldown { return false }
        guard let first = firstImpulse,
              sample.timestamp >= first.timestamp,
              sample.timestamp - first.timestamp <= pairingWindow else {
            firstImpulse = sample; return false
        }
        let dot = first.x * sample.x + first.y * sample.y + first.z * sample.z
        guard dot < -(first.magnitude * sample.magnitude * 0.35) else {
            firstImpulse = sample; return false
        }
        firstImpulse = nil; lastTriggerAt = sample.timestamp; return true
    }

    public mutating func reset() { firstImpulse = nil; lastTriggerAt = nil }
}

public enum PropAnimationPolicy {
    public static func bellRotation(reduceMotion: Bool, triggered: Bool) -> Double {
        reduceMotion ? 0 : (triggered ? 18 : -8)
    }
    public static func snapScale(reduceMotion: Bool, triggered: Bool) -> Double {
        reduceMotion ? 1 : (triggered ? 1.12 : 1)
    }
    public static func slimeScale(reduceMotion: Bool, pressed: Bool) -> (x: Double, y: Double) {
        reduceMotion ? (1, 1) : (pressed ? 1.13 : 1, pressed ? 0.82 : 1)
    }
    public static func candleFlickerOpacity(reduceMotion: Bool, phase: Bool) -> Double {
        reduceMotion ? 1 : (phase ? 0.82 : 1)
    }
}

public enum BellTone: String, CaseIterable, Sendable {
    case brass = "03", natural = "07", antique = "09", silver = "11"
    public var duration: Double {
        switch self {
        case .brass: 2.1
        case .natural: 2.9
        case .antique: 2.4
        case .silver: 4
        }
    }
    public var title: String {
        switch self {
        case .brass: "黄铜手铃短摇"
        case .natural: "自然不规则摇铃"
        case .antique: "古董黄铜手铃"
        case .silver: "小型银色手铃"
        }
    }
    package func url(loop: Bool) throws -> URL {
        let name = "HandBell" + rawValue + (loop ? "Loop" : "")
        guard let url = Bundle.module.url(forResource: name, withExtension: "wav") else {
            throw ContractError.underlying("缺少铃声音频 " + name)
        }
        return url
    }
}

enum PropSoundKind: Sendable, Equatable {
    case bell(BellTone, loop: Bool)
    case slime(phase: SlimeInteractionPhase, strength: Double)
    case candle
}
enum PropHapticKind: Sendable { case bell, slime, candleLight, candleExtinguish }

protocol PropSoundFeedback: Sendable {
    func fadeBell() async
    func play(_ kind: PropSoundKind) async
    func stop(_ kind: PropSoundKind) async
    func stopAll() async
}
extension PropSoundFeedback {
    func fadeBell() async {}
    func stop(_ kind: PropSoundKind) async {}
}
protocol PropHapticFeedback: Sendable {
    func isAvailable() async -> Bool
    func play(_ kind: PropHapticKind) async
    func stopAll() async
}
protocol BellMotionSampling: Sendable {
    func isAvailable() async -> Bool
    func start(_ handler: @escaping @Sendable (BellMotionSample) -> Void) async throws
    func stop() async
}

public actor VirtualPropsEngine {
    public static let interactionDebounce: TimeInterval = 0.14
    private let sound: any PropSoundFeedback
    private let haptics: any PropHapticFeedback
    private let motion: any BellMotionSampling
    private let now: @Sendable () -> Date
    private let startedAt: Date
    private var snapshotValue: VirtualPropsSnapshot
    private var detector = BellShakeDetector()
    private var sampleTask: Task<Void, Never>?
    private var motionRevision = 0
    private var applicationActive = true
    private var bellTone = BellTone.brass
    private var bellTimer: Task<Void, Never>?
    private var bellRun: UUID?
    public static let bellSeconds = 1...86_400
    private var candleTimer: Task<Void, Never>?
    private var candleStartTimer: Task<Void, Never>?
    private var scheduledCandleBurnDuration: Milliseconds?
    private var lastActionAt: [VirtualPropAction: Date] = [:]
    private var lastSlimePhaseAt: [SlimeInteractionPhase: Date] = [:]
    private var subscribers: [UUID: AsyncStream<PropEvent>.Continuation] = [:]
    private var snapshotSubscribers: [UUID: AsyncStream<VirtualPropsSnapshot>.Continuation] = [:]

    public init(audioSession: any AudioSessionCoordinating,
                preferences: PropFeedbackPreferences = .init()) {
        self.sound = AVPropSoundFeedback(audioSession: audioSession)
        self.haptics = CoreHapticPropFeedback()
        self.motion = CoreMotionBellSampler()
        self.now = Date.init
        let date = Date(); self.startedAt = date
        self.snapshotValue = .init(preferences: preferences)
    }

    init(sound: any PropSoundFeedback, haptics: any PropHapticFeedback,
         motion: any BellMotionSampling, preferences: PropFeedbackPreferences = .init(),
         now: @escaping @Sendable () -> Date = Date.init) {
        self.sound = sound; self.haptics = haptics; self.motion = motion; self.now = now
        let date = now(); self.startedAt = date; self.snapshotValue = .init(preferences: preferences)
    }

    public func prepare() async {
        snapshotValue.motionAvailable = await motion.isAvailable()
        snapshotValue.hapticsAvailable = await haptics.isAvailable()
        publishSnapshot()
    }

    public func updatePreferences(_ preferences: PropFeedbackPreferences) async {
        let old = snapshotValue.preferences; snapshotValue.preferences = preferences
        if old.soundEnabled && !preferences.soundEnabled {
            cancelBellTimer()
            await sound.stopAll()
        }
        if !old.soundEnabled && preferences.soundEnabled && snapshotValue.candleState == .lit {
            await sound.play(.candle)
        }
        if old.hapticsEnabled && !preferences.hapticsEnabled { await haptics.stopAll() }
        publishSnapshot()
    }

    public func selectBell(_ tone: BellTone) { bellTone = tone }

    @discardableResult public func ringBell(origin: PropEventOrigin = .userInteraction,
                                            seconds: Int? = nil) async -> PropEvent? {
        if let seconds, !Self.bellSeconds.contains(seconds) { return nil }
        guard applicationActive, bellRun == nil,
              let event = makeEvent(action: .bellRang, propID: VirtualPropID.bell,
                                    intensity: .full, origin: origin) else { return nil }
        let kind = PropSoundKind.bell(bellTone, loop: seconds != nil)
        snapshotValue.bellStartedAt = now()
        if let seconds {
            let id = UUID()
            bellRun = id
            snapshotValue.bellEndsAt = now().addingTimeInterval(Double(seconds))
            let end = ContinuousClock.now + .seconds(seconds)
            bellTimer = Task { [weak self] in
                do {
                    try await Task.sleep(until: end - .milliseconds(90), clock: .continuous)
                    await self?.fadeBell(id)
                    try await Task.sleep(until: end, clock: .continuous)
                } catch { return }
                await self?.finishBell(id)
            }
        }
        publish(event)
        if snapshotValue.preferences.soundEnabled { await sound.play(kind) }
        if snapshotValue.preferences.hapticsEnabled && applicationActive { await haptics.play(.bell) }
        return event
    }

    private func fadeBell(_ id: UUID) async {
        if bellRun == id { await sound.fadeBell() }
    }

    private func finishBell(_ id: UUID) async {
        if bellRun == id { await stopBell() }
    }

    private func cancelBellTimer() {
        bellTimer?.cancel()
        bellTimer = nil
        bellRun = nil
        snapshotValue.bellEndsAt = nil
        snapshotValue.bellStartedAt = nil
    }

    /// Recording needs exclusive input immediately, including any fading voices.
    package func silenceForRecording() async {
        cancelScheduledCandle()
        cancelBellTimer()
        candleTimer?.cancel()
        candleTimer = nil
        snapshotValue.candleState = .unlit
        snapshotValue.candleExtinguishAt = nil
        publishSnapshot()
        await sound.stopAll()
    }

    public func stopBell() async {
        let kind = PropSoundKind.bell(bellTone, loop: bellRun != nil)
        cancelBellTimer()
        publishSnapshot()
        await sound.stop(kind)
    }

    @discardableResult public func snapFinger(origin: PropEventOrigin = .userInteraction) async -> PropEvent? {
        guard let event = makeEvent(action: .fingerSnap, propID: VirtualPropID.fingerSnap,
                                    intensity: try! .init(0.75), origin: origin) else { return nil }
        await feedback(soundKind: .slime(phase: .press, strength: 0.75), hapticKind: .slime)
        publish(event); return event
    }

    @discardableResult public func squishSlime(origin: PropEventOrigin = .userInteraction) async -> PropEvent? {
        await interactWithSlime(.release, strength: 0.75, origin: origin)
    }

    @discardableResult public func interactWithSlime(
        _ phase: SlimeInteractionPhase,
        strength: Double,
        origin: PropEventOrigin = .userInteraction
    ) async -> PropEvent? {
        let boundedStrength = min(max(strength, 0.15), 1)
        let date = now()
        if let last = lastSlimePhaseAt[phase],
           date.timeIntervalSince(last) < Self.interactionDebounce {
            return nil
        }
        lastSlimePhaseAt[phase] = date
        guard let event = makeEvent(action: .slimeSquished, propID: VirtualPropID.slime,
                                    intensity: try! .init(boundedStrength), origin: origin,
                                    ignoresDebounce: true) else { return nil }
        publish(event)
        if snapshotValue.preferences.soundEnabled {
            await sound.play(.slime(phase: phase, strength: boundedStrength))
        }
        if snapshotValue.preferences.hapticsEnabled { await haptics.play(.slime) }
        return event
    }

    @discardableResult public func lightCandle(for duration: Milliseconds? = nil,
                                               origin: PropEventOrigin = .userInteraction) async throws -> PropEvent? {
        try Task.checkCancellation()
        if let duration, duration.rawValue <= 0 { throw ContractError.invalidTime(duration) }
        guard snapshotValue.candleState == .unlit,
              let event = makeEvent(action: .candleLit, propID: VirtualPropID.candle,
                                    intensity: try! .init(0.45), origin: origin) else { return nil }
        snapshotValue.candleState = .lit
        candleStartTimer?.cancel(); candleStartTimer = nil; snapshotValue.candleScheduledAt = nil
        scheduledCandleBurnDuration = nil
        snapshotValue.candleExtinguishAt = duration.map { now().addingTimeInterval(Double($0.rawValue) / 1_000) }
        scheduleCandleTimer(duration)
        publish(event)
        if snapshotValue.preferences.soundEnabled { await sound.play(.candle) }
        if snapshotValue.preferences.hapticsEnabled && snapshotValue.candleState == .lit {
            await haptics.play(.candleLight)
        }
        return event
    }

    @discardableResult public func extinguishCandle(origin: PropEventOrigin = .userInteraction) async -> PropEvent? {
        guard snapshotValue.candleState == .lit else { return nil }
        candleTimer?.cancel(); candleTimer = nil
        snapshotValue.candleState = .unlit; snapshotValue.candleExtinguishAt = nil
        guard let event = makeEvent(action: .candleExtinguished, propID: VirtualPropID.candle,
                                    intensity: try! .init(0.35), origin: origin,
                                    ignoresDebounce: true) else { return nil }
        publish(event)
        await sound.stop(.candle)
        if snapshotValue.preferences.hapticsEnabled { await haptics.play(.candleExtinguish) }
        return event
    }

    public func scheduleCandleStart(after delay: Milliseconds,
                                    burnFor duration: Milliseconds? = nil) async throws {
        guard delay.rawValue >= 0 else { throw ContractError.invalidTime(delay) }
        if let duration, duration.rawValue <= 0 { throw ContractError.invalidTime(duration) }
        candleStartTimer?.cancel(); candleStartTimer = nil
        if delay.rawValue == 0 { _ = try await lightCandle(for: duration); return }
        let deadline = now().addingTimeInterval(Double(delay.rawValue) / 1_000)
        snapshotValue.candleScheduledAt = deadline
        scheduledCandleBurnDuration = duration
        let target = ContinuousClock.now + .milliseconds(delay.rawValue)
        candleStartTimer = Task { [weak self] in
            do {
                try await Task.sleep(until: target, clock: .continuous)
                _ = try await self?.lightCandle(for: duration, origin: .timer)
            } catch { }
        }
        publishSnapshot()
    }

    public func cancelScheduledCandle() {
        candleStartTimer?.cancel(); candleStartTimer = nil
        snapshotValue.candleScheduledAt = nil
        scheduledCandleBurnDuration = nil
        publishSnapshot()
    }

    public func setBellMotionEnabled(_ enabled: Bool) async {
        snapshotValue.bellMotionRequested = enabled
        motionRevision &+= 1
        let revision = motionRevision
        sampleTask?.cancel()
        sampleTask = nil
        snapshotValue.bellMotionSampling = false
        detector.reset()
        let available = await motion.isAvailable()
        guard revision == motionRevision else { return }
        if enabled && applicationActive && available {
            do {
                let (samples, sink) = AsyncStream<BellMotionSample>.makeStream(bufferingPolicy: .bufferingNewest(16))
                try await motion.start { sample in sink.yield(sample) }
                guard revision == motionRevision else { return }
                snapshotValue.bellMotionSampling = true
                sampleTask = Task { [weak self] in
                    for await sample in samples {
                        guard !Task.isCancelled else { break }
                        await self?.processMotion(sample)
                    }
                }
            } catch {
                guard revision == motionRevision else { return }
                snapshotValue.bellMotionRequested = false
            }
        } else {
            await motion.stop()
        }
        publishSnapshot()
    }

    /// AppShell calls this from scenePhase. Background always stops sensor sampling; returning to
    /// foreground restarts only if the user previously enabled shake gestures.
    public func setApplicationActive(_ active: Bool) async {
        applicationActive = active
        if !active {
            motionRevision &+= 1
            sampleTask?.cancel()
            sampleTask = nil
            snapshotValue.bellMotionSampling = false
            detector.reset()
            await motion.stop()
            await stopBell()
        } else {
            if snapshotValue.candleState == .lit,
               let deadline = snapshotValue.candleExtinguishAt, deadline <= now() {
                _ = await extinguishCandle(origin: .timer)
            }
            if snapshotValue.candleState == .unlit,
               let deadline = snapshotValue.candleScheduledAt, deadline <= now() {
                _ = try? await lightCandle(for: scheduledCandleBurnDuration, origin: .timer)
            }
            if snapshotValue.bellMotionRequested { await setBellMotionEnabled(true) }
        }
        publishSnapshot()
    }

    public func snapshot() -> VirtualPropsSnapshot { snapshotValue }
    public func events() -> AsyncStream<PropEvent> {
        AsyncStream(bufferingPolicy: .bufferingNewest(16)) { continuation in
            let id = UUID(); subscribers[id] = continuation
            continuation.onTermination = { [weak self] _ in Task { await self?.removeEventSubscriber(id) } }
        }
    }
    public func snapshots() -> AsyncStream<VirtualPropsSnapshot> {
        AsyncStream(bufferingPolicy: .bufferingNewest(2)) { continuation in
            let id = UUID(); snapshotSubscribers[id] = continuation; continuation.yield(snapshotValue)
            continuation.onTermination = { [weak self] _ in Task { await self?.removeSnapshotSubscriber(id) } }
        }
    }

    private func processMotion(_ sample: BellMotionSample) async {
        guard !Task.isCancelled, applicationActive, snapshotValue.bellMotionSampling else { return }
        if detector.process(sample) { _ = await ringBell(origin: .motionGesture) }
    }
    private func feedback(soundKind: PropSoundKind, hapticKind: PropHapticKind) async {
        async let soundTask: Void = snapshotValue.preferences.soundEnabled ? sound.play(soundKind) : ()
        async let hapticTask: Void = snapshotValue.preferences.hapticsEnabled ? haptics.play(hapticKind) : ()
        _ = await (soundTask, hapticTask)
    }
    private func makeEvent(action: VirtualPropAction, propID: String, intensity: NormalizedIntensity,
                           origin: PropEventOrigin, ignoresDebounce: Bool = false) -> PropEvent? {
        let date = now()
        if !ignoresDebounce, let last = lastActionAt[action], date.timeIntervalSince(last) < Self.interactionDebounce {
            return nil
        }
        lastActionAt[action] = date
        let elapsed = max(0, Int64(date.timeIntervalSince(startedAt) * 1_000))
        return .init(time: .init(rawValue: elapsed), propID: propID, action: action.rawValue,
                     intensity: intensity, occurredAt: date, origin: origin)
    }
    private func scheduleCandleTimer(_ duration: Milliseconds?) {
        candleTimer?.cancel(); candleTimer = nil
        guard let duration else { return }
        let end = ContinuousClock.now + .milliseconds(duration.rawValue)
        candleTimer = Task { [weak self] in
            do { try await Task.sleep(until: end, clock: .continuous) }
            catch { return }
            await self?.finishCandle()
        }
    }
    private func finishCandle() async {
        guard !Task.isCancelled else { return }
        candleTimer = nil
        await extinguishCandle(origin: .timer)
    }
    private func publish(_ event: PropEvent) {
        snapshotValue.lastEvent = event
        for subscriber in subscribers.values { subscriber.yield(event) }
        publishSnapshot()
    }
    private func publishSnapshot() { for item in snapshotSubscribers.values { item.yield(snapshotValue) } }
    private func removeEventSubscriber(_ id: UUID) { subscribers[id] = nil }
    private func removeSnapshotSubscriber(_ id: UUID) { snapshotSubscribers[id] = nil }
}

actor AVPropSoundFeedback: PropSoundFeedback {
    private enum Family: Hashable {
        case bell, slime, candle
        init(_ kind: PropSoundKind) {
            switch kind {
            case .bell: self = .bell
            case .slime: self = .slime
            case .candle: self = .candle
            }
        }
    }
    private let audioSession: any AudioSessionCoordinating
    // A fading voice keeps the shared lease until it finishes, even during a rapid restart.
    private var players: [UUID: AVAudioPlayer] = [:]
    private var active: [Family: UUID] = [:]
    private var endings: [UUID: Task<Void, Never>] = [:]
    private var revision: [Family: Int] = [:]
    private var lastFile: [Family: String] = [:]
    private var ownsAudioSession = false
    private var pendingStarts = 0

    init(audioSession: any AudioSessionCoordinating) {
        self.audioSession = audioSession
    }

    func play(_ kind: PropSoundKind) async {
        let family = Family(kind)
        revision[family, default: 0] &+= 1
        let token = revision[family]
        if case let .slime(phase, strength) = kind, phase != .press,
           let id = active[.slime], let player = players[id] {
            updateGel(id, player, phase, strength)
            return
        }

        do {
            try await acquireIfNeeded()
            guard token == revision[family] else { await releaseIfIdle(); return }
            let url: URL
            let volume: Float
            let fade: Double
            let loop: Bool
            switch kind {
            case let .bell(tone, repeats):
                url = try tone.url(loop: repeats)
                volume = 0.65
                fade = repeats ? 0.018 : 0
                loop = repeats
            case .slime, .candle:
                let candle = family == .candle
                let urls = candle ? PropSoundAssetCatalog.candleURLs() : PropSoundAssetCatalog.slimeURLs()
                guard let selected = PropSoundAssetCatalog.nextURL(from: urls, excluding: lastFile[family])
                else { throw ContractError.underlying("缺少道具音效") }
                url = selected
                volume = candle ? 0.72 : 0
                fade = candle ? 1.2 : 0.045
                loop = true
            }
            let player = try AVAudioPlayer(contentsOf: url)
            player.numberOfLoops = loop ? -1 : 0
            player.volume = fade == 0 ? volume : 0
            player.prepareToPlay()
            guard player.play() else { throw ContractError.underlying("道具音效无法播放") }

            // Do not cut the previous attack while the next player is still being prepared.
            retire(family, over: family == .bell ? 0.19 : 0.09)
            let id = UUID()
            lastFile[family] = url.lastPathComponent
            players[id] = player
            active[family] = id
            if case let .slime(phase, strength) = kind {
                updateGel(id, player, phase, strength)
            } else if fade > 0 {
                player.setVolume(volume, fadeDuration: fade)
            }
            if !loop { scheduleEnd(id, after: player.duration + 0.03, fade: 0) }
        } catch { await releaseIfIdle() }
    }

    private func updateGel(_ id: UUID, _ player: AVAudioPlayer,
                           _ phase: SlimeInteractionPhase, _ strength: Double) {
        player.setVolume(Float(0.48 + 0.34 * strength), fadeDuration: 0.045)
        // Refresh on drag, including slow drags. A lost touch cannot leave a loop running.
        let hold = phase == .release ? 0.16 + strength * 0.13 : 0.57
        scheduleEnd(id, after: hold, fade: 0.18)
    }

    func fadeBell() async {
        if let id = active[.bell] { players[id]?.setVolume(0, fadeDuration: 0.09) }
    }

    func stop(_ kind: PropSoundKind) async {
        let family = Family(kind)
        revision[family, default: 0] &+= 1
        retire(family, over: family == .candle ? 1.0 : 0.035)
        await releaseIfIdle()
    }

    func stopAll() async {
        for family in [Family.bell, .slime, .candle] { revision[family, default: 0] &+= 1 }
        endings.values.forEach { $0.cancel() }
        endings.removeAll()
        players.values.forEach { $0.stop() }
        players.removeAll()
        active.removeAll()
        await releaseIfIdle()
    }

    private func retire(_ family: Family, over duration: Double) {
        guard let id = active.removeValue(forKey: family) else { return }
        players[id]?.setVolume(0, fadeDuration: duration)
        scheduleEnd(id, after: duration, fade: 0)
    }

    private func scheduleEnd(_ id: UUID, after delay: Double, fade: Double) {
        endings[id]?.cancel()
        endings[id] = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            await self?.endVoice(id, fade: fade)
        }
    }

    private func endVoice(_ id: UUID, fade: Double) async {
        guard !Task.isCancelled else { return }
        active = active.filter { $0.value != id }
        if fade > 0 {
            players[id]?.setVolume(0, fadeDuration: fade)
            scheduleEnd(id, after: fade, fade: 0)
            return
        }
        endings[id] = nil
        players.removeValue(forKey: id)?.stop()
        await releaseIfIdle()
    }

    private func acquireIfNeeded() async throws {
        guard !ownsAudioSession else { return }
        pendingStarts += 1
        defer { pendingStarts -= 1 }
        try await audioSession.acquire(for: .virtualProps)
        ownsAudioSession = true
    }

    private func releaseIfIdle() async {
        guard ownsAudioSession, pendingStarts == 0, players.isEmpty else { return }
        ownsAudioSession = false
        await audioSession.release(for: .virtualProps)
    }
}

enum PropSoundAssetCatalog {
    static let slimeResourceNames = [
        "GelGelKnead", "GelWetRub", "GelOrganic", "GelStickySqueeze"
    ]
    static let candleResourceNames = ["CandleCrackleLong", "CandleCrackleLoop"]

    static func slimeURLs() -> [URL] {
        slimeResourceNames.compactMap {
            Bundle.module.url(forResource: $0, withExtension: "wav")
        }
    }
    static func candleURLs() -> [URL] { resourceURLs(names: candleResourceNames) }

    static func nextURL(from urls: [URL], excluding lastFilename: String?) -> URL? {
        guard !urls.isEmpty else { return nil }
        let alternatives = urls.filter { $0.lastPathComponent != lastFilename }
        return (alternatives.isEmpty ? urls : alternatives).randomElement()
    }

    private static func resourceURLs(names: [String]) -> [URL] {
        names.compactMap { name in
            Bundle.module.url(forResource: name, withExtension: "mp3", subdirectory: "PropSounds")
                ?? Bundle.module.url(forResource: name, withExtension: "mp3")
        }
    }
}

actor CoreHapticPropFeedback: PropHapticFeedback {
#if os(iOS) && canImport(CoreHaptics)
    private var engine: CHHapticEngine?
#endif
    func isAvailable() async -> Bool {
#if os(iOS) && canImport(CoreHaptics)
        CHHapticEngine.capabilitiesForHardware().supportsHaptics
#else
        false
#endif
    }
    func play(_ kind: PropHapticKind) async {
#if os(iOS) && canImport(CoreHaptics)
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            if engine == nil { engine = try CHHapticEngine() }
            try await engine?.start()
            let intensity: Float = kind == .bell ? 0.75 : (kind == .slime ? 0.6 : 0.28)
            let sharpness: Float = kind == .slime ? 0.35 : 0.45
            let event = CHHapticEvent(eventType: .hapticTransient,
                                      parameters: [.init(parameterID: .hapticIntensity, value: intensity),
                                                   .init(parameterID: .hapticSharpness, value: sharpness)],
                                      relativeTime: 0)
            let pattern = try CHHapticPattern(events: [event], parameters: [])
            try engine?.makePlayer(with: pattern).start(atTime: 0)
        } catch { }
#endif
    }
    func stopAll() async {
#if os(iOS) && canImport(CoreHaptics)
        try? await engine?.stop()
#endif
    }
}

actor CoreMotionBellSampler: BellMotionSampling {
#if os(iOS) && canImport(CoreMotion)
    private let manager = CMMotionManager()
#endif
    func isAvailable() async -> Bool {
#if os(iOS) && canImport(CoreMotion)
        manager.isDeviceMotionAvailable
#else
        false
#endif
    }
    func start(_ handler: @escaping @Sendable (BellMotionSample) -> Void) async throws {
#if os(iOS) && canImport(CoreMotion)
        guard manager.isDeviceMotionAvailable else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 50.0
        manager.startDeviceMotionUpdates(to: .main) { motion, _ in
            guard let motion else { return }
            let acceleration = motion.userAcceleration
            handler(.init(x: acceleration.x, y: acceleration.y, z: acceleration.z,
                          timestamp: motion.timestamp))
        }
#endif
    }
    func stop() async {
#if os(iOS) && canImport(CoreMotion)
        manager.stopDeviceMotionUpdates()
#endif
    }
}

public enum FeaturePropsModule: Sendable {}
