import Foundation

public enum VirtualPropKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case bell = "virtual-bell"
    case slime = "virtual-slime"
    case candle = "virtual-aroma-candle"
    case none = "none"

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .bell: "摇铃"
        case .slime: "史莱姆凝胶"
        case .candle: "香薰蜡烛"
        case .none: "不触发小道具"
        }
    }
    public var actionKind: String? {
        switch self {
        case .bell: VirtualPropAction.bellRang.rawValue
        case .slime: VirtualPropAction.slimeSquished.rawValue
        case .candle: VirtualPropAction.candleLit.rawValue
        case .none: nil
        }
    }

    public init(propID: String?) {
        self = propID.flatMap(Self.init(rawValue:)) ?? .none
    }
}

public struct PropEvent: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var time: Milliseconds
    public var propID: String
    public var action: String
    public var intensity: NormalizedIntensity
    public var occurredAt: Date
    public var origin: PropEventOrigin
    public init(id: UUID = UUID(), time: Milliseconds, propID: String, action: String,
                intensity: NormalizedIntensity, occurredAt: Date = Date(),
                origin: PropEventOrigin = .experienceOrchestrator) {
        self.id = id; self.time = time; self.propID = propID; self.action = action
        self.intensity = intensity; self.occurredAt = occurredAt; self.origin = origin
    }

    private enum CodingKeys: String, CodingKey {
        case id, time, propID, action, intensity, occurredAt, origin
    }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        time = try values.decode(Milliseconds.self, forKey: .time)
        propID = try values.decode(String.self, forKey: .propID)
        action = try values.decode(String.self, forKey: .action)
        intensity = try values.decode(NormalizedIntensity.self, forKey: .intensity)
        occurredAt = try values.decodeIfPresent(Date.self, forKey: .occurredAt) ?? .distantPast
        origin = try values.decodeIfPresent(PropEventOrigin.self, forKey: .origin) ?? .experienceOrchestrator
    }
    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id); try values.encode(time, forKey: .time)
        try values.encode(propID, forKey: .propID); try values.encode(action, forKey: .action)
        try values.encode(intensity, forKey: .intensity); try values.encode(occurredAt, forKey: .occurredAt)
        try values.encode(origin, forKey: .origin)
    }
}

public enum PropEventOrigin: String, Codable, Sendable, Equatable {
    case userInteraction
    case motionGesture
    case timer
    case accessibilityAction
    case experienceOrchestrator
}

public enum VirtualPropAction: String, Codable, CaseIterable, Sendable {
    case bellRang
    case slimeSquished
    /// Retained only for decoding old local records. The first-release UI no longer exposes it.
    case fingerSnap
    case candleLit
    case candleExtinguished
}
