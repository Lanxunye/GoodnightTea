import Foundation

package enum CandleSound: String, CaseIterable, Sendable {
    case soft = "CandleCrackleLoop", fire = "CandleCrackleLong"
    package var title: String { self == .soft ? "室内壁炉" : "长烛火" }
    package var url: URL? { Bundle.module.url(forResource: rawValue, withExtension: "mp3") }
}

package enum GelSound: String, CaseIterable, Sendable {
    case organic = "GelOrganic", knead = "GelGelKnead", rub = "GelWetRub", sticky = "GelStickySqueeze"
    package var title: String {
        switch self {
        case .organic: "咕叽"
        case .knead: "揉捏"
        case .rub: "手心乳液"
        case .sticky: "短促黏合"
        }
    }
    package var url: URL? { Bundle.module.url(forResource: rawValue, withExtension: "wav") }
}
