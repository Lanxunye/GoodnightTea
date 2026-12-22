import Foundation

public enum HealthDataCategory: String, Codable, CaseIterable, Sendable, Hashable {
    case sleepDuration, stepCount, workouts, activeEnergy, hrvDailyVariation, mood
    case favorites, tags, recentPlayback

    public var displayName: String {
        switch self {
        case .sleepDuration: "睡眠时长"
        case .stepCount: "步数"
        case .workouts: "锻炼记录"
        case .activeEnergy: "活动量"
        case .hrvDailyVariation: "每日 HRV 波动"
        case .mood: "主动选择的情绪"
        case .favorites: "收藏"
        case .tags: "音频标签"
        case .recentPlayback: "最近播放"
        }
    }
}

/// HealthKit cannot disclose whether read access was denied. An empty query is therefore
/// represented as `unavailableUnknown`, never as a zero value or a health conclusion.
public enum HealthDataAvailability: String, Codable, Sendable, Equatable {
    case available, notRequested, unavailableUnknown, unsupported
}

public struct HealthDataStatus: Codable, Sendable, Equatable {
    public var availability: HealthDataAvailability
    public var observedAt: Date?
    public init(_ availability: HealthDataAvailability, observedAt: Date? = nil) {
        self.availability = availability; self.observedAt = observedAt
    }
}

public struct WorkoutSummary: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var activityName: String
    public var startedAt: Date
    public var endedAt: Date
    public var durationMinutes: Double
    public init(id: UUID = UUID(), activityName: String, startedAt: Date, endedAt: Date,
                durationMinutes: Double) {
        self.id = id; self.activityName = activityName; self.startedAt = startedAt
        self.endedAt = endedAt; self.durationMinutes = durationMinutes
    }
}

public struct HRVDailyVariation: Codable, Sendable, Equatable {
    public var todayAverageMilliseconds: Double
    public var recentBaselineMilliseconds: Double?
    public var differenceMilliseconds: Double?
    public var sampleCountToday: Int
    public var baselineDayCount: Int
    public init(todayAverageMilliseconds: Double, recentBaselineMilliseconds: Double? = nil,
                differenceMilliseconds: Double? = nil, sampleCountToday: Int,
                baselineDayCount: Int = 0) {
        self.todayAverageMilliseconds = todayAverageMilliseconds
        self.recentBaselineMilliseconds = recentBaselineMilliseconds
        self.differenceMilliseconds = differenceMilliseconds
        self.sampleCountToday = sampleCountToday; self.baselineDayCount = baselineDayCount
    }
}

public enum DailyMood: String, Codable, CaseIterable, Identifiable, Sendable {
    case calm, content, neutral, lowEnergy, restless, tense
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .calm: "平静"
        case .content: "满足"
        case .neutral: "一般"
        case .lowEnergy: "没精神"
        case .restless: "坐立不安"
        case .tense: "紧绷"
        }
    }
}

public struct HealthSnapshot: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var capturedAt: Date
    public var windowStart: Date
    public var sleepDurationMinutes: Double?
    public var stepCount: Double?
    public var workouts: [WorkoutSummary]
    public var activeEnergyKilocalories: Double?
    public var hrvDailyVariation: HRVDailyVariation?
    public var mood: DailyMood?
    public var statusByCategory: [HealthDataCategory: HealthDataStatus]
    public var source: String
    public init(id: UUID = UUID(), capturedAt: Date = Date(), windowStart: Date,
                sleepDurationMinutes: Double? = nil, stepCount: Double? = nil,
                workouts: [WorkoutSummary] = [], activeEnergyKilocalories: Double? = nil,
                hrvDailyVariation: HRVDailyVariation? = nil, mood: DailyMood? = nil,
                statusByCategory: [HealthDataCategory: HealthDataStatus] = [:],
                source: String = "HealthKit") {
        self.id = id; self.capturedAt = capturedAt; self.windowStart = windowStart
        self.sleepDurationMinutes = sleepDurationMinutes; self.stepCount = stepCount
        self.workouts = workouts; self.activeEnergyKilocalories = activeEnergyKilocalories
        self.hrvDailyVariation = hrvDailyVariation; self.mood = mood
        self.statusByCategory = statusByCategory; self.source = source
    }
}

public struct RecommendationCandidate: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var title: String
    public var tags: [String]
    public var isFavorite: Bool
    public var lastPlayedAt: Date?
    public var recentPlayCount: Int
    public var duration: Milliseconds
    public var isAvailable: Bool
    /// Optional, bounded content-fit signal produced from a user-confirmed transcript analysis.
    /// Health data is never used to create this value.
    public var contentSuitability: NormalizedIntensity?
    public var contentRationale: String?
    public init(id: UUID, title: String, tags: [String] = [], isFavorite: Bool = false,
                lastPlayedAt: Date? = nil, recentPlayCount: Int = 0,
                duration: Milliseconds, isAvailable: Bool = true,
                contentSuitability: NormalizedIntensity? = nil,
                contentRationale: String? = nil) {
        self.id = id; self.title = title; self.tags = tags; self.isFavorite = isFavorite
        self.lastPlayedAt = lastPlayedAt; self.recentPlayCount = recentPlayCount
        self.duration = duration; self.isAvailable = isAvailable
        self.contentSuitability = contentSuitability; self.contentRationale = contentRationale
    }
}

public struct RecommendationReason: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var message: String
    public var contribution: Double
    public var dataCategory: HealthDataCategory
    public init(id: UUID = UUID(), message: String, contribution: Double,
                dataCategory: HealthDataCategory) {
        self.id = id; self.message = message; self.contribution = contribution
        self.dataCategory = dataCategory
    }
}

public struct RecommendationDataFreshness: Codable, Sendable, Equatable {
    public var category: HealthDataCategory
    public var availability: HealthDataAvailability
    public var observedAt: Date?
    public init(category: HealthDataCategory, availability: HealthDataAvailability,
                observedAt: Date? = nil) {
        self.category = category; self.availability = availability; self.observedAt = observedAt
    }
}

public struct Recommendation: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var candidate: RecommendationCandidate
    public var score: NormalizedIntensity
    public var reasons: [RecommendationReason]
    public var usedDataCategories: Set<HealthDataCategory>
    public var dataFreshness: [RecommendationDataFreshness]
    public var confidence: NormalizedIntensity
    public var generatedAt: Date
    public var assetID: UUID? { candidate.id }
    public var title: String { candidate.title }
    public var rationale: String { reasons.map(\.message).joined(separator: "；") }
    public init(id: UUID = UUID(), candidate: RecommendationCandidate,
                score: NormalizedIntensity, reasons: [RecommendationReason],
                usedDataCategories: Set<HealthDataCategory>,
                dataFreshness: [RecommendationDataFreshness],
                confidence: NormalizedIntensity, generatedAt: Date = Date()) {
        self.id = id; self.candidate = candidate; self.score = score; self.reasons = reasons
        self.usedDataCategories = usedDataCategories; self.dataFreshness = dataFreshness
        self.confidence = confidence; self.generatedAt = generatedAt
    }
    /// Compatibility initializer for simple mocks. Production uses the detailed initializer.
    public init(id: UUID = UUID(), assetID: UUID? = nil, title: String, rationale: String,
                score: NormalizedIntensity) {
        self.init(id: id,
                  candidate: .init(id: assetID ?? id, title: title, duration: 0), score: score,
                  reasons: [.init(message: rationale, contribution: score.value, dataCategory: .tags)],
                  usedDataCategories: [.tags], dataFreshness: [], confidence: score)
    }
}
