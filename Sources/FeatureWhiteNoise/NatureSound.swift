import Foundation

/// Store a stable key in presets. The app bundle moves on each update.
public enum NatureSound: String, CaseIterable, Codable, Sendable {
    case rain, stream, birds, wind

    public var title: String {
        switch self {
        case .rain: "雨声"
        case .stream: "溪水"
        case .birds: "鸟鸣"
        case .wind: "风声"
        }
    }

    public var symbol: String {
        switch self {
        case .rain: "cloud.rain.fill"
        case .stream: "water.waves"
        case .birds: "bird.fill"
        case .wind: "wind"
        }
    }

    public var fileURL: URL? { Bundle.module.url(forResource: "Tea-" + rawValue, withExtension: "m4a") }
}
