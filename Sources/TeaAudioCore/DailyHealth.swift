import Foundation

public struct HealthPermissionExplanation: Identifiable, Sendable, Equatable {
    public var id: HealthDataCategory { category }
    public let category: HealthDataCategory
    public let purpose: String

    public static let firstRelease: [Self] = [
        .init(category: .sleepDuration, purpose: "只读取睡眠片段的时长，用于在本机建议音声风格。"),
        .init(category: .stepCount, purpose: "只读取当日步数，用于建议音声风格，不评价是否达标。"),
        .init(category: .workouts, purpose: "只读取当日锻炼类型和时长，不读取运动路线。"),
        .init(category: .activeEnergy, purpose: "只读取当日活动能量汇总，不用于风险或健康判断。"),
        .init(category: .hrvDailyVariation, purpose: "若 Apple Watch 有数据，只读取 HRV (SDNN) 样本来计算每日变化；不解读健康含义。")
    ]
}

public actor UnavailableHealthDataProvider: HealthDataProviding {
    public init() {}
    public func isHealthDataAvailable() async -> Bool { false }
    public func requestReadAuthorization() async throws {}
    public func dailySnapshot(mood: DailyMood?) async throws -> HealthSnapshot {
        let now = Date()
        var statuses = Dictionary(uniqueKeysWithValues: HealthPermissionExplanation.firstRelease.map {
            ($0.category, HealthDataStatus(.unsupported))
        })
        if mood != nil { statuses[.mood] = .init(.available, observedAt: now) }
        return .init(capturedAt: now, windowStart: Calendar.current.startOfDay(for: now), mood: mood,
                     statusByCategory: statuses, source: "未接入 HealthKit")
    }
}

#if os(iOS) && canImport(HealthKit)
import HealthKit

public actor HealthKitDailyDataProvider: HealthDataProviding {
    private let store: HKHealthStore
    private let calendar: Calendar
    private var authorizationRequested: Bool

    public init(store: HKHealthStore = HKHealthStore(), calendar: Calendar = .current) {
        self.store = store; self.calendar = calendar
        self.authorizationRequested = UserDefaults.standard.bool(forKey: "dailyRecommendation.healthAuthorizationRequested")
    }

    public func isHealthDataAvailable() async -> Bool { HKHealthStore.isHealthDataAvailable() }

    public func requestReadAuthorization() async throws {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        _ = try await listeningConsents.grant(.healthDataUse)
        let types = readTypes()
        do {
            try await store.requestAuthorization(toShare: [], read: types)
        } catch {
            await listeningConsents.revoke(.healthDataUse)
            throw error
        }
        authorizationRequested = true
        UserDefaults.standard.set(true, forKey: "dailyRecommendation.healthAuthorizationRequested")
    }

    public func dailySnapshot(mood: DailyMood?) async throws -> HealthSnapshot {
        try Task.checkCancellation()
        let now = Date(), start = calendar.startOfDay(for: now)
        guard HKHealthStore.isHealthDataAvailable() else {
            return try await UnavailableHealthDataProvider().dailySnapshot(mood: mood)
        }
        guard authorizationRequested,
              await listeningConsents.isGranted(.healthDataUse) else {
            var statuses = Dictionary(uniqueKeysWithValues: HealthPermissionExplanation.firstRelease.map {
                ($0.category, HealthDataStatus(.notRequested))
            })
            if mood != nil { statuses[.mood] = .init(.available, observedAt: now) }
            return .init(capturedAt: now, windowStart: start, mood: mood,
                         statusByCategory: statuses, source: "HealthKit 尚未请求授权")
        }

        async let sleepResult = sleep(from: calendar.date(byAdding: .hour, value: -24, to: now)!, to: now)
        async let stepsResult = cumulative(.stepCount, unit: .count(), from: start, to: now)
        async let energyResult = cumulative(.activeEnergyBurned, unit: .kilocalorie(), from: start, to: now)
        async let workoutsResult = workouts(from: start, to: now)
        async let hrvResult = hrv(to: now)
        let (sleep, steps, energy, workouts, hrv) = try await
            (sleepResult, stepsResult, energyResult, workoutsResult, hrvResult)
        var statuses: [HealthDataCategory: HealthDataStatus] = [
            .sleepDuration: status(sleep.value, observedAt: sleep.observedAt),
            .stepCount: status(steps.value, observedAt: steps.observedAt),
            .activeEnergy: status(energy.value, observedAt: energy.observedAt),
            .workouts: status(workouts.value, observedAt: workouts.observedAt),
            .hrvDailyVariation: status(hrv.value, observedAt: hrv.observedAt)
        ]
        if mood != nil { statuses[.mood] = .init(.available, observedAt: now) }
        return .init(capturedAt: now, windowStart: start, sleepDurationMinutes: sleep.value,
                     stepCount: steps.value, workouts: workouts.value ?? [],
                     activeEnergyKilocalories: energy.value, hrvDailyVariation: hrv.value,
                     mood: mood, statusByCategory: statuses)
    }

    private struct QueryValue<T: Sendable>: Sendable {
        var value: T?; var observedAt: Date?
    }

    private func status<T>(_ value: T?, observedAt: Date?) -> HealthDataStatus {
        .init(value == nil ? .unavailableUnknown : .available, observedAt: observedAt)
    }

    private func readTypes() -> Set<HKObjectType> {
        var types: Set<HKObjectType> = [HKObjectType.workoutType()]
        [HKObjectType.categoryType(forIdentifier: .sleepAnalysis),
         HKObjectType.quantityType(forIdentifier: .stepCount),
         HKObjectType.quantityType(forIdentifier: .activeEnergyBurned),
         HKObjectType.quantityType(forIdentifier: .heartRateVariabilitySDNN)]
            .compactMap { $0 }.forEach { types.insert($0) }
        return types
    }

    private func cumulative(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit,
                            from start: Date, to end: Date) async throws -> QueryValue<Double> {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return .init() }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKStatisticsQuery(quantityType: type, quantitySamplePredicate: predicate,
                                          options: .cumulativeSum) { _, result, error in
                if let error = error as? HKError, error.code == .errorNoData {
                    continuation.resume(returning: .init())
                    return
                }
                if let error { continuation.resume(throwing: error); return }
                guard let sum = result?.sumQuantity() else { continuation.resume(returning: .init()); return }
                continuation.resume(returning: .init(value: sum.doubleValue(for: unit), observedAt: end))
            }
            store.execute(query)
        }
    }

    private func sleep(from start: Date, to end: Date) async throws -> QueryValue<Double> {
        guard let type = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis) else { return .init() }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let samples: [HKCategorySample] = try await samples(type: type, predicate: predicate)
        let asleep = samples.filter { sample in
            [HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue,
             HKCategoryValueSleepAnalysis.asleepCore.rawValue,
             HKCategoryValueSleepAnalysis.asleepDeep.rawValue,
             HKCategoryValueSleepAnalysis.asleepREM.rawValue].contains(sample.value)
        }.sorted { $0.startDate < $1.startDate }
        guard !asleep.isEmpty else { return .init() }
        var intervals: [(Date, Date)] = []
        for sample in asleep {
            let lower = max(start, sample.startDate), upper = min(end, sample.endDate)
            guard lower < upper else { continue }
            if let last = intervals.last, lower <= last.1 {
                intervals[intervals.count - 1].1 = max(last.1, upper)
            } else { intervals.append((lower, upper)) }
        }
        guard !intervals.isEmpty else { return .init() }
        let minutes = intervals.reduce(0) { $0 + $1.1.timeIntervalSince($1.0) / 60 }
        return .init(value: minutes, observedAt: asleep.map(\.endDate).max())
    }

    private func workouts(from start: Date, to end: Date) async throws -> QueryValue<[WorkoutSummary]> {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let samples: [HKWorkout] = try await samples(type: .workoutType(), predicate: predicate)
        guard !samples.isEmpty else { return .init() }
        let values = samples.filter { $0.startDate >= start && $0.endDate <= end }.map {
            WorkoutSummary(id: $0.uuid, activityName: Self.activityName($0.workoutActivityType),
                           startedAt: $0.startDate, endedAt: $0.endDate,
                           durationMinutes: $0.duration / 60)
        }
        return .init(value: values, observedAt: samples.map(\.endDate).max())
    }

    private func hrv(to end: Date) async throws -> QueryValue<HRVDailyVariation> {
        guard let type = HKQuantityType.quantityType(forIdentifier: .heartRateVariabilitySDNN) else { return .init() }
        let start = calendar.date(byAdding: .day, value: -7, to: calendar.startOfDay(for: end))!
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let samples: [HKQuantitySample] = try await samples(type: type, predicate: predicate)
        guard !samples.isEmpty else { return .init() }
        let unit = HKUnit.secondUnit(with: .milli)
        let today = calendar.startOfDay(for: end)
        let current = samples.filter { $0.startDate >= today }.map { $0.quantity.doubleValue(for: unit) }
        guard !current.isEmpty else { return .init() }
        let prior = Dictionary(grouping: samples.filter { $0.startDate < today }) {
            calendar.startOfDay(for: $0.startDate)
        }.values.map { day in day.map { $0.quantity.doubleValue(for: unit) }.reduce(0, +) / Double(day.count) }
        let currentAverage = current.reduce(0, +) / Double(current.count)
        let baseline = prior.isEmpty ? nil : prior.reduce(0, +) / Double(prior.count)
        return .init(value: .init(todayAverageMilliseconds: currentAverage,
                                  recentBaselineMilliseconds: baseline,
                                  differenceMilliseconds: baseline.map { currentAverage - $0 },
                                  sampleCountToday: current.count, baselineDayCount: prior.count),
                     observedAt: samples.map(\.endDate).max())
    }

    private func samples<T: HKSample>(type: HKSampleType, predicate: NSPredicate) async throws -> [T] {
        try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate,
                                      limit: HKObjectQueryNoLimit,
                                      sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate,
                                                                         ascending: true)]) { _, samples, error in
                if let error { continuation.resume(throwing: error); return }
                continuation.resume(returning: samples as? [T] ?? [])
            }
            store.execute(query)
        }
    }

    private static func activityName(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .running: "跑步"
        case .walking: "步行"
        case .cycling: "骑行"
        case .swimming: "游泳"
        case .yoga: "瑜伽"
        case .traditionalStrengthTraining, .functionalStrengthTraining: "力量训练"
        default: "锻炼"
        }
    }
}
#endif


/// Ephemeral, one value per historical window. Never written to HealthSnapshot.
package struct ListeningBaseline: Sendable {
    package struct Metric: Sendable {
        package let days: Int
        package let mean: Double?
    }
    private var readings: [HealthDataCategory: [Double]] = [:]
    package init() {}

    package mutating func add(_ value: Double?, for category: HealthDataCategory) {
        guard let value, value.isFinite, value > 0 else { return }
        readings[category, default: []].append(value)
    }

    package subscript(category: HealthDataCategory) -> Metric {
        let values = readings[category] ?? []
        return Metric(days: values.count, mean: values.count >= 3
                      ? values.reduce(0, +) / Double(values.count) : nil)
    }

    package static func windows(before now: Date, calendar: Calendar) -> [(sleep: DateInterval, activity: DateInterval)] {
        (1...7).compactMap { offset in
            guard let end = calendar.date(byAdding: .day, value: -offset, to: now) else { return nil }
            let sleepEnd = now.addingTimeInterval(-86400 * Double(offset))
            return (DateInterval(start: sleepEnd.addingTimeInterval(-86400), end: sleepEnd),
                    DateInterval(start: calendar.startOfDay(for: end), end: end))
        }
    }
}

#if os(iOS) && canImport(HealthKit)
extension HealthKitDailyDataProvider {
    package func listeningBaseline(for snapshot: HealthSnapshot) async throws -> ListeningBaseline {
        var result = ListeningBaseline()
        let available = Set(snapshot.statusByCategory.compactMap { $0.value.availability == .available ? $0.key : nil })
        guard authorizationRequested, !available.isDisjoint(with: [.sleepDuration, .stepCount, .activeEnergy, .workouts])
        else { return result }
        for window in ListeningBaseline.windows(before: snapshot.capturedAt, calendar: calendar) {
            try Task.checkCancellation()
            guard await listeningConsents.isGranted(.healthDataUse) else { throw CancellationError() }
            let a = window.activity
            if available.contains(.sleepDuration) {
                result.add(try? await sleep(from: window.sleep.start, to: window.sleep.end).value, for: .sleepDuration)
            }
            guard a.duration > 0 else { continue }
            if available.contains(.stepCount) {
                result.add(try? await cumulative(.stepCount, unit: .count(), from: a.start, to: a.end).value, for: .stepCount)
            }
            if available.contains(.activeEnergy) {
                result.add(try? await cumulative(.activeEnergyBurned, unit: .kilocalorie(), from: a.start, to: a.end).value, for: .activeEnergy)
            }
            if available.contains(.workouts), !snapshot.workouts.isEmpty {
                let records = try? await workouts(from: a.start, to: a.end).value
                result.add(records?.map(\.durationMinutes).max(), for: .workouts)
            }
        }
        try Task.checkCancellation()
        guard await listeningConsents.isGranted(.healthDataUse) else { throw CancellationError() }
        return result
    }
}
#endif
