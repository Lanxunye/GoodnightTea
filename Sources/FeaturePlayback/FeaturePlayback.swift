import AVFoundation
import TeaAudioCore
import Foundation

#if os(iOS)
import MediaPlayer
import UIKit
#endif

/// Production local-file player. It accepts `AudioAsset` values rather than a store and has no
/// dependency on the library, cue, prop, or device-control modules.
public actor LocalAudioPlayer: PlaybackControlling {
    private var playbackHaltHandler: (@Sendable (UUID, PlaybackState) async -> Void)?

    /// Composition-layer safety hook, invoked before relinquishing background audio execution.
    /// The handler must be bounded and must not call back into this player.
    public func setPlaybackHaltHandler(_ handler: (@Sendable (UUID, PlaybackState) async -> Void)?) {
        playbackHaltHandler = handler
    }

    private func notifyPlaybackHalt() async {
        guard let current else { return }
        await playbackHaltHandler?(current.id, current.state)
    }
    public static let supportedRates: ClosedRange<Double> = 0.5...2.0
    public static let publicationInterval = Duration.milliseconds(100)

    private var player: AVAudioPlayer?
    private var current: PlaybackSession?
    private var asset: AudioAsset?
    private var sequence: UInt64 = 0
    private var subscribers: [UUID: AsyncStream<PlaybackUpdate>.Continuation] = [:]
    private var ticker: Task<Void, Never>?
    private var stopTimerTask: Task<Void, Never>?
    private var fadeGeneration: UInt64 = 0
    private let fade: PlaybackFade
    private let audioSessionCoordinator: any AudioSessionCoordinating
    private var delegateProxy: PlayerDelegateProxy?
    private var notificationTokens: [NSObjectProtocol] = []
    private var skipHandler: (@Sendable (Bool) async -> Void)?

    public func setSkipHandler(_ handler: (@Sendable (Bool) async -> Void)?) {
        skipHandler = handler
    }

    /// Relinquish lock-screen commands when another playback screen takes over.
    public func unload() async {
        invalidateFade()
        notificationTokens.forEach(NotificationCenter.default.removeObserver)
        notificationTokens.removeAll()
#if os(iOS)
        for (command, target) in remoteTargets { command.removeTarget(target) }
        remoteTargets.removeAll()
        if current != nil { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil }
#endif
        skipHandler = nil
        guard current != nil else { return }
        current = nil
        asset = nil
        await tearDownCurrentSession()
    }
#if os(iOS)
    private var remoteTargets: [(MPRemoteCommand, Any)] = []
#endif

    public init(fade: PlaybackFade = .init(),
                audioSessionCoordinator: any AudioSessionCoordinating = PlaybackAudioSessionController.shared) {
        self.fade = fade
        self.audioSessionCoordinator = audioSessionCoordinator
    }

    public func prepare(asset: AudioAsset) async throws -> PlaybackSession {
        try Task.checkCancellation()
        try validateFile(asset.location, assetID: asset.id)
        await tearDownCurrentSession()
        var session = PlaybackSession(assetID: asset.id, state: .preparing,
                                      clock: .init(duration: asset.metadata.duration))
        current = session; self.asset = asset; publish(.periodic)
        do {
            let audioPlayer = try AVAudioPlayer(contentsOf: asset.location)
            audioPlayer.enableRate = true; audioPlayer.rate = 1; audioPlayer.volume = 1
            // Newer AVFoundation SDKs import NSObject initialization as main-actor isolated.
            // Construct only the delegate proxy there; playback state remains owned by this actor.
            let preparedID = session.id
            let proxy = await MainActor.run {
                PlayerDelegateProxy { [weak self] succeeded in
                    Task { await self?.didFinish(succeeded: succeeded, sessionID: preparedID) }
                }
            }
            audioPlayer.delegate = proxy
            guard audioPlayer.prepareToPlay() else {
                throw ContractError.underlying("AVAudioPlayer could not prepare the local file")
            }
            player = audioPlayer; delegateProxy = proxy
            let measured = Milliseconds(rawValue: Int64((audioPlayer.duration * 1_000).rounded()))
            session.state = .paused
            session.clock = .init(duration: measured.rawValue > 0 ? measured : asset.metadata.duration)
            current = session
            installLifecycleObserversIfNeeded()
#if os(iOS)
            configureRemoteCommandsIfNeeded()
#endif
            publish(.periodic); updateNowPlaying()
            return session
        } catch let error as ContractError {
            current?.state = .failed; publish(.periodic); throw error
        } catch {
            current?.state = .failed; publish(.periodic)
            throw ContractError.underlying("Unable to prepare local audio: \(error.localizedDescription)")
        }
    }

    public func play(sessionID: UUID) async throws -> PlaybackSession {
        try Task.checkCancellation(); try require(sessionID)
        guard let player else { throw ContractError.invalidState("Audio is not prepared") }
        guard current?.state != .completed else {
            throw ContractError.invalidState("Completed playback must be sought before replay")
        }
        try await audioSessionCoordinator.acquire(for: .mainPlayback)
        invalidateFade()
        if fade.fadeIn.rawValue > 0 { player.volume = 0 }
        guard player.play() else {
            await audioSessionCoordinator.release(for: .mainPlayback)
            throw ContractError.underlying("AVAudioPlayer refused to start")
        }
        current?.state = .playing; refreshClock(); publish(.periodic); startTicker(); updateNowPlaying()
        let generation = fadeGeneration
        await rampVolume(to: 1, duration: fade.fadeIn, generation: generation)
        return try snapshot(sessionID)
    }

    public func pause(sessionID: UUID) async throws -> PlaybackSession {
        try Task.checkCancellation(); try require(sessionID)
        guard let player else { throw ContractError.invalidState("Audio is not prepared") }
        invalidateFade()
        let generation = fadeGeneration
        await rampVolume(to: 0, duration: fade.fadeOut, generation: generation)
        guard generation == fadeGeneration else { return try snapshot(sessionID) }
        player.pause(); player.volume = 1; ticker?.cancel(); ticker = nil
        current?.state = .paused; refreshClock(); publish(.periodic); updateNowPlaying()
        await notifyPlaybackHalt()
        await audioSessionCoordinator.release(for: .mainPlayback)
        return try snapshot(sessionID)
    }

    public func seek(sessionID: UUID, to position: Milliseconds) async throws -> PlaybackSession {
        try await seek(sessionID: sessionID, to: position, reason: .seek)
    }

    public func seek(sessionID: UUID, to position: Milliseconds,
                     reason: ClockUpdateReason) async throws -> PlaybackSession {
        try Task.checkCancellation(); try require(sessionID)
        guard reason == .seek || reason == .explicitReplay || reason == .remoteCommand else {
            throw ContractError.invalidState("Seek publication reason is invalid")
        }
        guard position >= 0, let duration = current?.clock.duration, position <= duration else {
            throw ContractError.invalidTime(position)
        }
        player?.currentTime = Double(position.rawValue) / 1_000
        current?.clock.position = position
        if current?.state == .completed { current?.state = .paused }
        publish(reason); updateNowPlaying()
        return try snapshot(sessionID)
    }

    public func setRate(sessionID: UUID, rate: Double) async throws -> PlaybackSession {
        try Task.checkCancellation(); try require(sessionID)
        guard rate.isFinite, Self.supportedRates.contains(rate) else {
            throw ContractError.invalidState("Playback rate must be within 0.5...2.0")
        }
        player?.rate = Float(rate); current?.clock.rate = rate; refreshClock()
        publish(.periodic); updateNowPlaying()
        return try snapshot(sessionID)
    }

    public func setStopTimer(sessionID: UUID, timer: PlaybackStopTimer?) async throws -> PlaybackSession {
        try Task.checkCancellation(); try require(sessionID)
        stopTimerTask?.cancel(); stopTimerTask = nil
        if case let .after(delay) = timer {
            guard delay.rawValue > 0 else { throw ContractError.invalidTime(delay) }
            stopTimerTask = Task { [weak self] in
                do {
                    try await Task.sleep(for: .milliseconds(delay.rawValue))
                    await self?.timerDidFire(sessionID: sessionID)
                } catch { }
            }
        }
        publish(.periodic)
        return try snapshot(sessionID)
    }

    public func stop(sessionID: UUID) async throws -> PlaybackSession {
        try Task.checkCancellation(); try require(sessionID)
        return await stopNow(reason: .periodic)
    }

    public func session(id: UUID) async throws -> PlaybackSession {
        try Task.checkCancellation(); refreshClock(); return try snapshot(id)
    }

    public func updates(sessionID: UUID) async -> AsyncStream<PlaybackUpdate> {
        AsyncStream(bufferingPolicy: .bufferingNewest(2)) { continuation in
            let token = UUID(); subscribers[token] = continuation
            if let current, current.id == sessionID {
                continuation.yield(.init(session: current, reason: .periodic,
                                         sequence: sequence, emittedAt: Date()))
            }
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeSubscriber(token) }
            }
        }
    }

    public func reconcileAfterForeground(sessionID: UUID) async throws -> PlaybackSession {
        try Task.checkCancellation(); try require(sessionID)
        refreshClock(); publish(.appResume); updateNowPlaying()
        return try snapshot(sessionID)
    }

    @discardableResult
    public func processSystemEvent(_ event: PlaybackSystemEvent,
                                   sessionID: UUID) async throws -> PlaybackSession {
        try Task.checkCancellation(); try require(sessionID)
        switch event {
        case .interruptionBegan:
            player?.pause(); ticker?.cancel(); ticker = nil
            refreshClock(); current?.state = .interrupted; publish(.systemInterruption)
            await notifyPlaybackHalt()
            await audioSessionCoordinator.release(for: .mainPlayback)
        case .interruptionEnded:
            if current?.state == .interrupted { current?.state = .paused }
            publish(.systemInterruption)
        case .oldRouteUnavailable:
            if current?.state == .playing {
                player?.pause(); ticker?.cancel(); ticker = nil
                refreshClock(); current?.state = .paused
                await notifyPlaybackHalt()
                await audioSessionCoordinator.release(for: .mainPlayback)
            }
            publish(.routeChange)
        case .routeChanged:
            publish(.routeChange)
        case .enteredForeground:
            refreshClock(); publish(.appResume)
        }
        updateNowPlaying()
        return try snapshot(sessionID)
    }

    private func periodicTick() {
        guard current?.state == .playing else { return }
        refreshClock(); publish(.periodic); updateNowPlaying()
    }

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: Self.publicationInterval) } catch { return }
                await self?.periodicTick()
            }
        }
    }

    private func timerDidFire(sessionID: UUID) async {
        guard current?.id == sessionID else { return }
        invalidateFade(); let generation = fadeGeneration
        await rampVolume(to: 0, duration: fade.fadeOut, generation: generation)
        guard generation == fadeGeneration else { return }
        _ = await stopNow(reason: .stopTimer)
    }

    private func stopNow(reason: ClockUpdateReason) async -> PlaybackSession {
        invalidateFade(); refreshClock(); player?.stop(); player?.volume = 1
        ticker?.cancel(); ticker = nil; stopTimerTask?.cancel(); stopTimerTask = nil
        current?.state = .stopped; publish(reason); updateNowPlaying()
        await notifyPlaybackHalt()
        await audioSessionCoordinator.release(for: .mainPlayback)
        return current!
    }

    private func didFinish(succeeded: Bool, sessionID: UUID) async {
        guard current?.id == sessionID, current?.state == .playing else { return }
        invalidateFade()
        ticker?.cancel(); ticker = nil; stopTimerTask?.cancel(); stopTimerTask = nil
        if let duration = current?.clock.duration { current?.clock.position = duration }
        current?.state = succeeded ? .completed : .failed
        publish(.periodic); updateNowPlaying()
        await notifyPlaybackHalt()
        await audioSessionCoordinator.release(for: .mainPlayback)
    }

    private func refreshClock() {
        guard let player else { return }
        current?.clock.position = .init(rawValue: max(0, Int64((player.currentTime * 1_000).rounded())))
        current?.clock.rate = Double(player.rate)
    }

    private func publish(_ reason: ClockUpdateReason) {
        guard let current else { return }
        sequence &+= 1
        let update = PlaybackUpdate(session: current, reason: reason, sequence: sequence)
        for continuation in subscribers.values { continuation.yield(update) }
    }

    private func rampVolume(to target: Float, duration: Milliseconds, generation: UInt64) async {
        guard let player, duration.rawValue > 0 else { player?.volume = target; return }
        let start = player.volume, steps = max(1, Int(duration.rawValue / 20))
        for step in 1...steps {
            guard generation == fadeGeneration, !Task.isCancelled else { return }
            player.volume = start + (target - start) * Float(step) / Float(steps)
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private func invalidateFade() { fadeGeneration &+= 1 }
    private func removeSubscriber(_ id: UUID) { subscribers[id] = nil }
    private func require(_ id: UUID) throws {
        guard current?.id == id else { throw ContractError.notFound(resource: "PlaybackSession", id: id) }
    }
    private func snapshot(_ id: UUID) throws -> PlaybackSession { try require(id); return current! }
    private func validateFile(_ url: URL, assetID: UUID) throws {
        guard url.isFileURL else { throw ContractError.unsupported("Only local file URLs are playable") }
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw ContractError.notFound(resource: "AudioFile", id: assetID)
        }
    }
    private func tearDownCurrentSession() async {
        invalidateFade()
        ticker?.cancel(); ticker = nil; stopTimerTask?.cancel(); stopTimerTask = nil
        player?.stop(); player = nil; delegateProxy = nil
        subscribers.values.forEach { $0.finish() }; subscribers.removeAll()
        await audioSessionCoordinator.release(for: .mainPlayback)
    }

    private func installLifecycleObserversIfNeeded() {
        guard notificationTokens.isEmpty else { return }
#if os(iOS)
        let center = NotificationCenter.default
        notificationTokens.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                                      object: nil, queue: nil) { [weak self] note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            Task { await self?.handleInterruption(typeRaw: type) }
        })
        notificationTokens.append(center.addObserver(forName: AVAudioSession.routeChangeNotification,
                                                      object: nil, queue: nil) { [weak self] note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { await self?.handleRouteChange(reasonRaw: reason) }
        })
        notificationTokens.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification,
                                                      object: nil, queue: nil) { [weak self] _ in
            Task { await self?.handleForegroundNotification() }
        })
#endif
    }

#if os(iOS)
    private func handleInterruption(typeRaw: UInt?) async {
        guard let raw = typeRaw, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        guard let id = current?.id else { return }
        // Low-distraction policy: a call never causes unexpected automatic restart.
        _ = try? await processSystemEvent(type == .began ? .interruptionBegan : .interruptionEnded, sessionID: id)
    }
    private func handleRouteChange(reasonRaw: UInt?) async {
        guard let raw = reasonRaw, let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
        guard let id = current?.id else { return }
        _ = try? await processSystemEvent(reason == .oldDeviceUnavailable ? .oldRouteUnavailable : .routeChanged,
                                          sessionID: id)
    }
    private func handleForegroundNotification() async {
        guard let id = current?.id else { return }
        _ = try? await processSystemEvent(.enteredForeground, sessionID: id)
    }
    private func configureRemoteCommandsIfNeeded() {
        guard remoteTargets.isEmpty else { return }
        let center = MPRemoteCommandCenter.shared()
        if let skipHandler {
            for (command, previous) in [(center.previousTrackCommand, true), (center.nextTrackCommand, false)] {
                command.isEnabled = true
                remoteTargets.append((command, command.addTarget { _ in
                    Task { await skipHandler(previous) }
                    return .success
                }))
            }
        }
        center.playCommand.isEnabled = true; center.pauseCommand.isEnabled = true
        center.stopCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackRateCommand.isEnabled = true
        center.changePlaybackRateCommand.supportedPlaybackRates = [0.5, 1, 1.5, 2]
        remoteTargets.append((center.playCommand, center.playCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            Task { if let id = await self.current?.id { _ = try? await self.play(sessionID: id) } }
            return .success
        }))
        remoteTargets.append((center.pauseCommand, center.pauseCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            Task { await self.pauseFromRemoteCommand() }
            return .success
        }))
        remoteTargets.append((center.stopCommand, center.stopCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            Task { if await self.current != nil { _ = await self.stopNow(reason: .remoteCommand) } }
            return .success
        }))
        remoteTargets.append((center.changePlaybackPositionCommand, center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let self, let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = Milliseconds(rawValue: Int64((event.positionTime * 1_000).rounded()))
            Task { if let id = await self.current?.id { _ = try? await self.seek(sessionID: id, to: position, reason: .remoteCommand) } }
            return .success
        }))
        remoteTargets.append((center.changePlaybackRateCommand, center.changePlaybackRateCommand.addTarget { [weak self] event in
            guard let self, let event = event as? MPChangePlaybackRateCommandEvent else { return .commandFailed }
            let rate = Double(event.playbackRate)
            Task { if let id = await self.current?.id { _ = try? await self.setRate(sessionID: id, rate: rate) } }
            return .success
        }))
    }
#endif

    #if os(iOS)
    private func pauseFromRemoteCommand() async {
        guard current?.state == .playing else { return }
        // Lock-screen pause is a safety stop and must not wait for an audio fade.
        invalidateFade(); player?.pause(); player?.volume = 1
        ticker?.cancel(); ticker = nil
        current?.state = .paused; refreshClock(); publish(.remoteCommand); updateNowPlaying()
        await notifyPlaybackHalt()
        await audioSessionCoordinator.release(for: .mainPlayback)
    }
    #endif

    private func updateNowPlaying() {
#if os(iOS)
        guard let asset, let current else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: asset.metadata.title,
            MPMediaItemPropertyArtist: asset.metadata.artist ?? "晚安茶",
            MPMediaItemPropertyPlaybackDuration: Double(current.clock.duration?.rawValue ?? 0) / 1_000,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(current.clock.position.rawValue) / 1_000,
            MPNowPlayingInfoPropertyPlaybackRate: current.state == .playing ? current.clock.rate : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: current.clock.rate
        ]
        MPNowPlayingInfoCenter.default().playbackState = current.state == .playing ? .playing : .paused
#endif
    }
}

private final class PlayerDelegateProxy: NSObject, AVAudioPlayerDelegate, @unchecked Sendable {
    private let completion: @Sendable (Bool) -> Void
    init(completion: @escaping @Sendable (Bool) -> Void) { self.completion = completion }
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) { completion(flag) }
    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) { completion(false) }
}

public enum FeaturePlaybackModule: Sendable {}
