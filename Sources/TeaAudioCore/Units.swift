import Foundation

/// Signed elapsed time in milliseconds. Negative values are rejected by domain models where invalid.
public struct Milliseconds: RawRepresentable, Codable, Sendable, Hashable, Comparable, ExpressibleByIntegerLiteral {
    public let rawValue: Int64
    public init(rawValue: Int64) { self.rawValue = rawValue }
    public init(integerLiteral value: Int64) { self.rawValue = value }
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Dimensionless intensity in the closed range 0...1.
public struct NormalizedIntensity: Codable, Sendable, Hashable, Comparable {
    public let value: Double

    public init(_ value: Double) throws {
        guard value.isFinite, (0...1).contains(value) else { throw ContractError.invalidIntensity(value) }
        self.value = value
    }

    public static let zero = try! Self(0)
    public static let full = try! Self(1)
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.value < rhs.value }
}

public enum ContractError: Error, Codable, Sendable, Equatable {
    case invalidIntensity(Double)
    case invalidTime(Milliseconds)
    case notFound(resource: String, id: UUID)
    case unsupported(String)
    case permissionDenied(String)
    case safetyRejected(reason: String)
    case invalidState(String)
    case serverRecognitionConsentRequired(locale: String)
    case cancelled
    case underlying(String)
}
