import Foundation
import TeaAudioCore

/// Listening preferences only. Cutoffs select copy, never a health assessment.
struct ListeningStyle: Equatable, Sendable {
    let title: String
    let detail: String
    let reason: String

    static let general = Self(title: "轻声陪伴",
        detail: "试试语速舒缓的轻声独白，配上连续的雨声。喜欢更安静的话，也可以只听环境音。",
        reason: "暂无可用的睡眠或活动记录，先给一条通用建议。")

    static func suggest(_ snapshot: HealthSnapshot?, baseline: ListeningBaseline = .init(), now: Date = Date()) -> Self {
        guard let s = snapshot, s.capturedAt <= now,
              Calendar.current.isDate(s.capturedAt, inSameDayAs: now) else { return .general }
        func usable(_ category: HealthDataCategory, _ value: Double?) -> Double? {
            guard s.statusByCategory[category]?.availability == .available,
                  let value, value.isFinite, value > 0 else { return nil }
            return value
        }
        let sleep = usable(.sleepDuration, s.sleepDurationMinutes)
        let steps = usable(.stepCount, s.stepCount)
        let energy = usable(.activeEnergy, s.activeEnergyKilocalories)
        let workout = usable(.workouts, s.workouts.map(\.durationMinutes).max())
        let usualSleep = baseline[.sleepDuration].mean
        if let sleep, sleep < 360 || (usualSleep.map { $0 - sleep >= 60 } ?? false) {
            return .init(title: "慢声引导 · 长留白",
                detail: "选短句、停顿长的引导音声。让人声逐渐淡出，后半段只留平稳的风声或雨声。",
                reason: usualSleep.map { $0 - sleep >= 60 } == true
                    ? "近 24 小时的睡眠记录比个人平均少了至少 1 小时，今晚可以少跟一点剧情。"
                    : "近 24 小时记录的睡眠不足 6 小时，今晚可以少跟一点剧情。")
        }
        let usualWorkout = baseline[.workouts].mean
        if let workout, workout >= (usualWorkout.map { $0 * 1.25 } ?? 30) {
            return .init(title: "身体扫描 · 渐慢引导",
                detail: "试试从肩颈到脚尖的分段引导，每段之间留几次呼吸的空隙，背景用缓慢的潮汐声。",
                reason: usualWorkout != nil ? "今天最长的一次锻炼比往常同期平均长了至少 25%。" :
                    "今天有一段至少 30 分钟的锻炼记录，可以换个节奏听。")
        }
        let usualSteps = baseline[.stepCount].mean
        let usualEnergy = baseline[.activeEnergy].mean
        let moreSteps = (steps ?? 0) >= (usualSteps.map { $0 * 1.25 } ?? 8000)
        if moreSteps || (energy ?? 0) >= (usualEnergy.map { $0 * 1.25 } ?? 400) {
            return .init(title: "自然声景 · 少人声",
                detail: "选连贯的林间风声或远处海浪，偶尔穿插轻声旁白，避开突然的音量变化。",
                reason: moreSteps
                    ? (usualSteps == nil ? "今天已记录至少 8,000 步。" : "今天的步数比往常同期平均多了至少 25%。")
                    : (usualEnergy == nil ? "今天已记录至少 400 千卡活动能量。" : "今天的活动能量比往常同期平均多了至少 25%。"))
        }
        if let sleep, sleep <= 1440 {
            return .init(title: "轻叙事 · 场景漫游",
                detail: "试试单人慢讲的日常小故事，配合翻书、泡茶等细微声响，情节简单到随时可以走神。",
                reason: "近 24 小时已记录至少 6 小时睡眠，可以试试带一点情节的音声。")
        }
        guard steps != nil || energy != nil || workout != nil else { return .general }
        return .init(title: "轻声陪伴 · 稳定节奏",
            detail: "试试音量均匀的低声闲谈，配上轻柔的室内环境音，少一些场景切换。",
            reason: "今天有活动记录，缺少可用的睡眠记录，先从节奏平稳的风格听起。")
    }
}
