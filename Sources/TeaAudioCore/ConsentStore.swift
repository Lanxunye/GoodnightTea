import Foundation

public enum FeatureConsentError<Feature: ConsentFeature>: Error, Sendable, Equatable {
    case ageScopeNotAcknowledged
    case instructionsNotAcknowledged
    case featureUnavailable(Feature)
}

public actor FeatureConsentStore<Feature: ConsentFeature> {
    public static var noticeVersion: String { "privacy-v1" }

    private enum Keys {
        static var firstUse: String { "safety.firstUseStatus" }
        static var consentPrefix: String { "safety.consent." }
    }

    private let defaults: UserDefaults
    private var sessionReceipts: [Feature: FeatureReceipt<Feature>] = [:]
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(defaultsSuiteName: String? = nil) {
        defaults = defaultsSuiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    public nonisolated static func scope(for feature: Feature) -> ConsentScope {
        feature.scope
    }

    public func firstUseStatus() -> FirstUseStatus {
        guard let data = defaults.data(forKey: Keys.firstUse),
              let value = try? decoder.decode(FirstUseStatus.self, from: data),
              value.noticeVersion == Self.noticeVersion else { return .init() }
        return value
    }

    public func completeFirstUse(ageScopeAcknowledged: Bool,
                                 instructionsAcknowledged: Bool) throws -> FirstUseStatus {
        guard ageScopeAcknowledged else { throw FeatureConsentError<Feature>.ageScopeNotAcknowledged }
        guard instructionsAcknowledged else { throw FeatureConsentError<Feature>.instructionsNotAcknowledged }
        let value = FirstUseStatus(ageScopeAcknowledged: true, instructionsAcknowledged: true,
                                   noticeVersion: Self.noticeVersion, completedAt: Date())
        defaults.set(try encoder.encode(value), forKey: Keys.firstUse)
        return value
    }

    @discardableResult
    public func grant(_ feature: Feature) throws -> FeatureReceipt<Feature> {
        let scope = Self.scope(for: feature)
        guard scope != .unavailableInFirstRelease else { throw FeatureConsentError<Feature>.featureUnavailable(feature) }
        let receipt = FeatureReceipt<Feature>(feature: feature, scope: scope, noticeVersion: Self.noticeVersion)
        switch scope {
        case .persistentUntilRevoked:
            defaults.set(try encoder.encode(receipt), forKey: Keys.consentPrefix + feature.rawValue)
        case .currentSession:
            sessionReceipts[feature] = receipt
        case .perOperation, .unavailableInFirstRelease:
            break
        }
        return receipt
    }

    public func receipt(for feature: Feature) -> FeatureReceipt<Feature>? {
        switch Self.scope(for: feature) {
        case .persistentUntilRevoked:
            guard let data = defaults.data(forKey: Keys.consentPrefix + feature.rawValue),
                  let receipt = try? decoder.decode(FeatureReceipt<Feature>.self, from: data),
                  receipt.feature == feature, receipt.scope == feature.scope,
                  receipt.revokedAt == nil, receipt.noticeVersion == Self.noticeVersion else { return nil }
            return receipt
        case .currentSession: return sessionReceipts[feature]
        case .perOperation, .unavailableInFirstRelease: return nil
        }
    }

    public func isGranted(_ feature: Feature) -> Bool { receipt(for: feature) != nil }

    public func revoke(_ feature: Feature) {
        defaults.removeObject(forKey: Keys.consentPrefix + feature.rawValue)
        sessionReceipts[feature] = nil
    }

    public func revokeAll() {
        for feature in Feature.allCases {
            defaults.removeObject(forKey: Keys.consentPrefix + feature.rawValue)
        }
        sessionReceipts.removeAll()
    }

    public func resetFirstUse() {
        revokeAll(); defaults.removeObject(forKey: Keys.firstUse)
    }
}

public let listeningConsents = FeatureConsentStore<ListeningPermission>()
