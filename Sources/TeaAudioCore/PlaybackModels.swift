import Foundation

public struct PlaybackSession: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let assetID: UUID
    public var state: PlaybackState
    public var clock: PlaybackClock
    public init(id: UUID = UUID(), assetID: UUID, state: PlaybackState = .idle, clock: PlaybackClock = .init()) {
        self.id = id; self.assetID = assetID; self.state = state; self.clock = clock
    }
}

public enum PlaybackState: String, Codable, Sendable, Equatable { case idle, preparing, playing, paused, interrupted, stopped, completed, failed }

public struct PlaybackClock: Codable, Sendable, Equatable {
    public var position: Milliseconds
    public var duration: Milliseconds?
    public var rate: Double
    public init(position: Milliseconds = 0, duration: Milliseconds? = nil, rate: Double = 1) {
        self.position = position; self.duration = duration; self.rate = rate
    }
}

/// A single, ordered player publication. `clock.position` is media time (not wall time),
/// so clients must never multiply it by `rate` again.
public struct PlaybackUpdate: Codable, Sendable, Equatable {
    public var session: PlaybackSession
    public var reason: ClockUpdateReason
    public var sequence: UInt64
    public var emittedAt: Date

    public init(session: PlaybackSession, reason: ClockUpdateReason, sequence: UInt64, emittedAt: Date = Date()) {
        self.session = session; self.reason = reason; self.sequence = sequence; self.emittedAt = emittedAt
    }
}

public enum PlaybackStopTimer: Codable, Sendable, Equatable {
    case after(Milliseconds)
    case endOfTrack
}

public struct PlaybackFade: Codable, Sendable, Equatable {
    public var fadeIn: Milliseconds
    public var fadeOut: Milliseconds

    public init(fadeIn: Milliseconds = 350, fadeOut: Milliseconds = 500) {
        self.fadeIn = fadeIn; self.fadeOut = fadeOut
    }

    public static let disabled = PlaybackFade(fadeIn: 0, fadeOut: 0)
}

/// Normalized lifecycle events. Public so notification-independent contract tests can exercise the
/// same path used by AVAudioSession and UIApplication observers.
public enum PlaybackSystemEvent: String, Codable, Sendable, Equatable {
    case interruptionBegan, interruptionEnded, oldRouteUnavailable, routeChanged, enteredForeground
}

public enum AudioSessionClient: String, Codable, Sendable, Hashable {
    case mainPlayback
    case whiteNoise
    case contentPreview
    case waveformPreview
    case enhancementPreview
    case virtualProps
    case binauralBeats
    case studioMix, studioMicrophone, studioPreview
}

public enum ClockUpdateReason: String, Codable, Sendable, Equatable {
    case periodic, seek, explicitReplay, appResume, systemInterruption, routeChange, remoteCommand, stopTimer
}
