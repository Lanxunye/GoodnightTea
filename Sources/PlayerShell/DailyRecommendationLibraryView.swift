#if canImport(SwiftUI)
import TeaAudioCore
import SwiftUI

package struct DailyHealthView: View {
    package init() {}
    @Environment(\.scenePhase) private var scenePhase
    @State private var snapshot: HealthSnapshot?
    @State private var baseline = ListeningBaseline()
    @State private var request = UUID()
    @State private var isLoading = false
    @State private var message: String?
    package var body: some View {
        NavigationStack {
            List {
                if !isLoading || snapshot != nil {
                    let style = ListeningStyle.suggest(snapshot, baseline: baseline)
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            Label(style.title, systemImage: "waveform").font(.headline)
                            Text(style.detail).lineSpacing(3)
                            Text(style.reason).font(.footnote).foregroundStyle(.secondary)
                        }.padding(.vertical, 5)
                    } header: { Text("今日音声风格") } footer: {
                        Text("仅在本机生成，供选听参考。记录可能不完整。")
                    }
                }
                if let snapshot, HealthPermissionExplanation.firstRelease.contains(where: {
                    $0.category != .hrvDailyVariation && snapshot.statusByCategory[$0.category]?.availability == .available
                }) {
                    Section {
                        DisclosureGroup("个人基线 · 此前七天") {
                            ForEach(HealthPermissionExplanation.firstRelease) { metric in
                                let category = metric.category
                                if category != .hrvDailyVariation, snapshot.statusByCategory[category]?.availability == .available {
                                    let stat = baseline[category]
                                    LabeledContent(category == .workouts ? "最长单次锻炼" : category.displayName) {
                                        Text(average(category, stat) + " · " + String(stat.days) + " 天")
                                            .monospacedDigit()
                                    }
                                }
                            }
                            Text("睡眠按连续 24 小时统计。活动从每天零点算到与现在相同的时刻。每项至少有 3 天有效记录才计算均值，否则沿用通用规则。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                Section("健康数据") {
                    if let snapshot {
                        ForEach(HealthPermissionExplanation.firstRelease) { metric in
                            LabeledContent(metric.category == .hrvDailyVariation ? "今日平均 HRV" : metric.category.displayName,
                                           value: value(for: metric.category, in: snapshot))
                                .monospacedDigit()
                        }
                    }
                    if isLoading { ProgressView("正在读取健康数据…") }
                    if let message { Text(message).foregroundStyle(.secondary) }
                }
                Section {
                    Label("可在设置中管理健康数据权限。", systemImage: "gearshape")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .modifier(TeaSurface())
            .navigationTitle("今日")
            .task(id: scenePhase) {
                if scenePhase == .active { await load() } else { clear() }
            }
            .refreshable { await load() }
            .onDisappear { clear() }
        }
    }

    private func average(_ category: HealthDataCategory, _ metric: ListeningBaseline.Metric) -> String {
        guard let value = metric.mean else { return "记录不足" }
        switch category {
        case .sleepDuration: return (value / 60).formatted(.number.precision(.fractionLength(1))) + " 小时"
        case .stepCount: return String(Int(value.rounded())) + " 步"
        case .workouts: return String(Int(value.rounded())) + " 分钟"
        default: return String(Int(value.rounded())) + " 千卡"
        }
    }

    private func clear() {
        request = UUID()
        snapshot = nil
        baseline = .init()
        isLoading = false
    }

    @MainActor
    private func load() async {
        #if os(iOS) && canImport(HealthKit)
        let provider = HealthKitDailyDataProvider()
        #else
        let provider = UnavailableHealthDataProvider()
        #endif
        let id = UUID()
        request = id
        isLoading = true
        defer { if request == id { isLoading = false } }
        do {
            let latest = try await provider.dailySnapshot(mood: nil)
            #if os(iOS) && canImport(HealthKit)
            let history = try await provider.listeningBaseline(for: latest)
            #else
            let history = ListeningBaseline()
            #endif
            try Task.checkCancellation()
            guard id == request else { return }
            baseline = history
            snapshot = latest
            message = nil
        } catch {
            guard !Task.isCancelled, request == id else { return }
            clear()
            message = "暂时读不到健康数据，请下拉重试。"
        }
    }

    private func value(for category: HealthDataCategory, in snapshot: HealthSnapshot) -> String {
        switch snapshot.statusByCategory[category]?.availability {
        case .available:
            switch category {
            case .sleepDuration:
                return snapshot.sleepDurationMinutes.map {
                    ($0 / 60).formatted(.number.precision(.fractionLength(1))) + " 小时"
                } ?? "暂无记录"
            case .stepCount:
                return snapshot.stepCount.map { $0.formatted(.number.precision(.fractionLength(0))) + " 步" } ?? "暂无记录"
            case .workouts:
                return "\(snapshot.workouts.count) 次"
            case .activeEnergy:
                return snapshot.activeEnergyKilocalories.map {
                    $0.formatted(.number.precision(.fractionLength(0))) + " 千卡"
                } ?? "暂无记录"
            case .hrvDailyVariation:
                return snapshot.hrvDailyVariation.map {
                    $0.todayAverageMilliseconds.formatted(.number.precision(.fractionLength(1))) + " 毫秒"
                } ?? "暂无记录"
            default: return "暂无记录"
            }
        case .notRequested: return "未请求读取权限"
        case .unsupported: return "设备不支持"
        case .unavailableUnknown, nil: return "暂无可用记录"
        }
    }
}
#endif
