import Foundation
import Testing
import TeaAudioCore
@testable import PlayerShell

@Test func styleRequiresAvailableCurrentData() {
    let now = Date()
    var snapshot = HealthSnapshot(windowStart: now, sleepDurationMinutes: 200, stepCount: 9000)
    #expect(ListeningStyle.suggest(nil) == .general)
    #expect(ListeningStyle.suggest(snapshot) == .general)
    snapshot.statusByCategory[.hrvDailyVariation] = .init(.available)
    snapshot.hrvDailyVariation = .init(todayAverageMilliseconds: 20, sampleCountToday: 12)
    #expect(ListeningStyle.suggest(snapshot) == .general)
    snapshot.statusByCategory[.stepCount] = .init(.available)
    #expect(ListeningStyle.suggest(snapshot).title == "自然声景 · 少人声")
    #expect(ListeningStyle.suggest(snapshot, now: now.addingTimeInterval(172800)) == .general)
}

@Test func stylePrioritizesShortSleepThenWorkoutThenActivity() {
    let now = Date()
    var snapshot = HealthSnapshot(windowStart: now, sleepDurationMinutes: 359,
        workouts: [.init(activityName: "跑步", startedAt: now.addingTimeInterval(-1800), endedAt: now, durationMinutes: 30)],
        activeEnergyKilocalories: 400,
        statusByCategory: [.sleepDuration: .init(.available), .workouts: .init(.available), .activeEnergy: .init(.available)])
    #expect(ListeningStyle.suggest(snapshot).title == "慢声引导 · 长留白")
    snapshot.sleepDurationMinutes = 360
    #expect(ListeningStyle.suggest(snapshot).title == "身体扫描 · 渐慢引导")
    snapshot.statusByCategory[.workouts] = .init(.notRequested)
    #expect(ListeningStyle.suggest(snapshot).title == "自然声景 · 少人声")
    snapshot.activeEnergyKilocalories = 399
    #expect(ListeningStyle.suggest(snapshot).title == "轻叙事 · 场景漫游")
    snapshot.sleepDurationMinutes = .nan
    #expect(ListeningStyle.suggest(snapshot).title == "轻声陪伴 · 稳定节奏")
    snapshot.activeEnergyKilocalories = 0
    #expect(ListeningStyle.suggest(snapshot) == .general)
}

@Test func personalHistoryUsesSevenPriorWindows() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    let now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 15))!
    let windows = ListeningBaseline.windows(before: now, calendar: calendar)
    #expect(windows.count == 7)
    for (index, window) in windows.enumerated() {
        #expect(window.sleep.duration == 86400)
        #expect(window.sleep.end == now.addingTimeInterval(-86400 * Double(index + 1)))
        #expect(calendar.component(.hour, from: window.activity.end) == 15)
        #expect(calendar.component(.day, from: window.activity.start) == 9 - index)
    }
}

@Test func personalHistoryRequiresThreeValidDaysPerMetric() {
    var base = ListeningBaseline()
    for value in [nil, 0, Double.nan, 4000, 6000] { base.add(value, for: .stepCount) }
    var s = HealthSnapshot(windowStart: Date(), sleepDurationMinutes: 420, stepCount: 6250,
        statusByCategory: [.sleepDuration: .init(.available), .stepCount: .init(.available)])
    #expect(base[.stepCount].days == 2)
    #expect(base[.stepCount].mean == nil)
    #expect(ListeningStyle.suggest(s, baseline: base).title == "轻叙事 · 场景漫游")
    base.add(5000, for: .stepCount)
    #expect(base[.stepCount].mean == 5000)
    #expect(ListeningStyle.suggest(s, baseline: base).title == "自然声景 · 少人声")
    for _ in 1...3 { base.add(480, for: .sleepDuration) }
    #expect(ListeningStyle.suggest(s, baseline: base).title == "慢声引导 · 长留白")
    s.statusByCategory[.sleepDuration] = .init(.notRequested)
    #expect(ListeningStyle.suggest(s, baseline: base).title == "自然声景 · 少人声")
}
