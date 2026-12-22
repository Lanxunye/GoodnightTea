import Foundation

/// All services are safe to pass across concurrency domains. Implementations own their synchronization.
/// Every async operation must check cooperative Task cancellation and throw CancellationError.
public protocol AudioStoring: Sendable {
    func save(_ asset: AudioAsset) async throws
    func asset(id: UUID) async throws -> AudioAsset
    func assets() async throws -> [AudioAsset]
    func remove(id: UUID) async throws
}

public protocol AudioPlaying: Sendable {
    func prepare(asset: AudioAsset) async throws -> PlaybackSession
    func play(sessionID: UUID) async throws -> PlaybackSession
    func pause(sessionID: UUID) async throws -> PlaybackSession
    func seek(sessionID: UUID, to position: Milliseconds) async throws -> PlaybackSession
    func stop(sessionID: UUID) async throws -> PlaybackSession
    func session(id: UUID) async throws -> PlaybackSession
}

/// Full transport used by the app shell. Implementations publish an immediate update for every
/// command and periodic media-clock updates while playing.
public protocol PlaybackControlling: AudioPlaying {
    func setRate(sessionID: UUID, rate: Double) async throws -> PlaybackSession
    func setStopTimer(sessionID: UUID, timer: PlaybackStopTimer?) async throws -> PlaybackSession
    func updates(sessionID: UUID) async -> AsyncStream<PlaybackUpdate>
    func reconcileAfterForeground(sessionID: UUID) async throws -> PlaybackSession
}

/// Implemented by FeaturePlayback. Other audio features request a shared lease and never touch
/// AVAudioSession directly. The owner deactivates the session only after the last lease is released.
public protocol AudioSessionCoordinating: Sendable {
    func acquire(for client: AudioSessionClient) async throws
    func release(for client: AudioSessionClient) async
}

public protocol Recommending: Sendable {
    func recommendations(for snapshot: HealthSnapshot?, limit: Int) async throws -> [Recommendation]
}

public protocol HealthDataProviding: Sendable {
    func isHealthDataAvailable() async -> Bool
    func requestReadAuthorization() async throws
    func dailySnapshot(mood: DailyMood?) async throws -> HealthSnapshot
}

public protocol ExplainableRecommending: Sendable {
    func recommendations(candidates: [RecommendationCandidate], snapshot: HealthSnapshot?,
                         limit: Int) async throws -> [Recommendation]
}
