import SwiftUI

enum TeaAppearanceMode: String, CaseIterable {
    case system, light, dark, scheduled

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        case .scheduled: "定时切换"
        }
    }

    func scheme(minute: Int, start: Int, end: Int) -> ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        case .scheduled:
            let night = start <= end
                ? (start..<end).contains(minute)
                : minute >= start || minute < end
            return night ? .dark : .light
        }
    }
}

private struct TeaAppearancePreferences: DynamicProperty {
    @AppStorage("GoodnightTea.listening.appearance.mode") var mode = TeaAppearanceMode.system
    @AppStorage("GoodnightTea.listening.appearance.start") var start = 22 * 60
    @AppStorage("GoodnightTea.listening.appearance.end") var end = 7 * 60
}

struct TeaAppearanceModifier: ViewModifier {
    @Environment(\.scenePhase) private var phase
    private var preferences = TeaAppearancePreferences()
    @State private var minute = Self.localMinute()

    private static func localMinute() -> Int {
        let components = Calendar.autoupdatingCurrent.dateComponents([.hour, .minute], from: Date())
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
    }

    func body(content: Content) -> some View {
        let running = preferences.mode == .scheduled && phase == .active
        content
            .preferredColorScheme(preferences.mode.scheme(
                minute: minute, start: preferences.start, end: preferences.end
            ))
            .task(id: running) {
                guard running else { return }
                while !Task.isCancelled {
                    minute = Self.localMinute()
                    let seconds = Date.now.timeIntervalSinceReferenceDate
                    do {
                        try await Task.sleep(for: .seconds(60 - seconds.truncatingRemainder(dividingBy: 60)))
                    } catch { return }
                }
            }
            #if os(iOS)
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                if running { minute = Self.localMinute() }
            }
            #endif
    }
}

struct TeaAppearanceSettings: View {
    private var preferences = TeaAppearancePreferences()

    var body: some View {
        Section {
            Picker("外观", selection: preferences.$mode) {
                ForEach(TeaAppearanceMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.menu)
            if preferences.mode == .scheduled {
                DatePicker("开启时间", selection: time(preferences.$start), displayedComponents: .hourAndMinute)
                DatePicker("结束时间", selection: time(preferences.$end), displayedComponents: .hourAndMinute)
            }
        } header: {
            Label("夜间模式", systemImage: "moon.stars")
        } footer: {
            if preferences.mode == .scheduled {
                if preferences.start == preferences.end {
                    Text("起止时间相同，暂用浅色。请选择不同的时间。")
                } else {
                    Text(preferences.start > preferences.end
                         ? "每天按当地时间切换到深色，次日恢复浅色。"
                         : "每天按当地时间切换到深色，结束时恢复浅色。")
                }
            } else {
                Text("仅调整晚安茶的外观。")
            }
        }
    }

    private func time(_ minutes: Binding<Int>) -> Binding<Date> {
        let calendar = Calendar.current
        return Binding(get: {
            calendar.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60,
                          second: 0, of: Date()) ?? Date()
        }, set: { date in
            minutes.wrappedValue = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        })
    }
}
