import Foundation

public protocol ConsentFeature: RawRepresentable, CaseIterable, Codable, Hashable, Sendable where RawValue == String {
    var scope: ConsentScope { get }
}

public enum ListeningPermission: String, ConsentFeature {
    case healthDataUse
    public var scope: ConsentScope { .persistentUntilRevoked }
}

public enum ConsentScope: String, Codable, Sendable {
    case persistentUntilRevoked
    case currentSession
    case perOperation
    case unavailableInFirstRelease
}

public struct FeatureReceipt<Feature: ConsentFeature>: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var feature: Feature
    public var scope: ConsentScope
    public var noticeVersion: String
    public var grantedAt: Date
    public var revokedAt: Date?
    public init(id: UUID = UUID(), feature: Feature, scope: ConsentScope,
                noticeVersion: String, grantedAt: Date = Date(), revokedAt: Date? = nil) {
        self.id = id; self.feature = feature; self.scope = scope; self.noticeVersion = noticeVersion
        self.grantedAt = grantedAt; self.revokedAt = revokedAt
    }
}

public struct FirstUseStatus: Codable, Sendable, Equatable {
    public var ageScopeAcknowledged: Bool
    public var instructionsAcknowledged: Bool
    public var noticeVersion: String?
    public var completedAt: Date?
    public var isComplete: Bool { ageScopeAcknowledged && instructionsAcknowledged }
    public init(ageScopeAcknowledged: Bool = false, instructionsAcknowledged: Bool = false,
                noticeVersion: String? = nil, completedAt: Date? = nil) {
        self.ageScopeAcknowledged = ageScopeAcknowledged
        self.instructionsAcknowledged = instructionsAcknowledged
        self.noticeVersion = noticeVersion; self.completedAt = completedAt
    }
}

public enum SecurityAuditEvent: String, Codable, Sendable {
    case onboardingCompleted, consentGranted, consentRevoked, permissionRequested
    case deviceActionAllowed, deviceActionRejected, emergencyStop, localDataCleared
    case analysisStarted, analysisFailed, cloudTranscriptAnalysis, dependencyAudit
}

public enum SecurityAuditOutcome: String, Codable, Sendable { case success, denied, failed, informational }

/// Contains event metadata only. It must never contain audio names, paths, transcript text,
/// health values, Bluetooth names/identifiers, API credentials, or free-form user content.
public struct PrivacyAuditRecord: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var timestamp: Date
    public var event: SecurityAuditEvent
    public var outcome: SecurityAuditOutcome
    public var reasonCode: String?
    public var resourceToken: String?
    public init(id: UUID = UUID(), timestamp: Date = Date(), event: SecurityAuditEvent,
                outcome: SecurityAuditOutcome, reasonCode: String? = nil,
                resourceToken: String? = nil) {
        self.id = id; self.timestamp = timestamp; self.event = event; self.outcome = outcome
        self.reasonCode = reasonCode; self.resourceToken = resourceToken
    }
}
