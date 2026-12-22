#if canImport(SwiftUI)
import TeaAudioCore
import FeaturePlayback
import FeatureProps
import SwiftUI
import AVFoundation

@MainActor package final class VirtualPropsViewModel: ObservableObject {
    @Published var snapshot = VirtualPropsSnapshot()
    @Published var soundEnabled = true
    @Published var hapticsEnabled = true
    @Published var candleDelayMinutes = 0
    @Published var candleBurnMinutes = 15
    @Published var customCandleBurnMinutes = 45
    @Published var recentEvents: [PropEvent] = []
    var tone = BellTone.brass
    @Published var bellStart: Date?
    @Published var slimeTriggered = false

    let engine = VirtualPropsEngine(audioSession: PlaybackAudioSessionController.shared)
    private var eventTask: Task<Void, Never>?
    private var snapshotTask: Task<Void, Never>?
    private var bellVisualTask: Task<Void, Never>?
    private var slimeVisualTask: Task<Void, Never>?

    package init() {
        eventTask = Task { [weak self] in
            guard let engine = self?.engine else { return }
            let events = await engine.events()
            for await event in events {
                guard let self else { return }
                recentEvents.insert(event, at: 0)
                if recentEvents.count > 12 { recentEvents.removeLast() }
                showFeedback(for: event)
            }
        }
        snapshotTask = Task { [weak self] in
            guard let engine = self?.engine else { return }
            let snapshots = await engine.snapshots()
            for await value in snapshots {
                guard let self else { return }
                if value.bellStartedAt == nil {
                    bellVisualTask?.cancel()
                    bellStart = nil
                } else if snapshot.bellStartedAt != value.bellStartedAt {
                    bellVisualTask?.cancel()
                    bellStart = value.bellStartedAt
                    if value.bellEndsAt == nil {
                        let lifetime = tone.duration
                        bellVisualTask = Task { [weak self] in
                            do { try await Task.sleep(for: .seconds(lifetime)) } catch { return }
                            self?.bellStart = nil
                        }
                    }
                }
                snapshot = value
            }
        }
        Task { await engine.prepare() }
    }

    deinit {
        eventTask?.cancel()
        snapshotTask?.cancel()
    }

    func updatePreferences(reduceMotion: Bool) {
        Task {
            await engine.updatePreferences(.init(soundEnabled: soundEnabled,
                                                 hapticsEnabled: hapticsEnabled,
                                                 reduceMotion: reduceMotion))
        }
    }
    func ringBell(accessibility: Bool = false) {
        Task { _ = await engine.ringBell(origin: accessibility ? .accessibilityAction : .userInteraction) }
    }
    func squishSlime(accessibility: Bool = false) {
        Task { _ = await engine.squishSlime(origin: accessibility ? .accessibilityAction : .userInteraction) }
    }
    func interactSlime(_ phase: SlimeInteractionPhase, strength: Double) {
        Task { _ = await engine.interactWithSlime(phase, strength: strength) }
    }
    func setShakeEnabled(_ enabled: Bool) { Task { await engine.setBellMotionEnabled(enabled) } }
    func activateCandle(accessibility: Bool = false) {
        Task {
            if snapshot.candleState == .lit {
                _ = await engine.extinguishCandle(origin: accessibility ? .accessibilityAction : .userInteraction)
            } else if snapshot.candleScheduledAt != nil {
                await engine.cancelScheduledCandle()
            } else {
                let selectedBurnMinutes = candleBurnMinutes == -1
                    ? customCandleBurnMinutes : candleBurnMinutes
                let burn: Milliseconds? = selectedBurnMinutes == 0
                    ? nil : .init(rawValue: Int64(selectedBurnMinutes * 60_000))
                let delay = Milliseconds(rawValue: Int64(candleDelayMinutes * 60_000))
                try? await engine.scheduleCandleStart(after: delay, burnFor: burn)
            }
        }
    }
    func sceneChanged(active: Bool) {
        if !active { bellVisualTask?.cancel(); bellStart = nil }
        Task { await engine.setApplicationActive(active) }
    }

    private func showFeedback(for event: PropEvent) {
        let reduceMotion = snapshot.preferences.reduceMotion
        if event.action == VirtualPropAction.slimeSquished.rawValue && event.origin == .accessibilityAction {
            slimeVisualTask?.cancel()
            if reduceMotion { slimeTriggered = true; slimeTriggered = false; return }
            withAnimation(.spring(response: 0.2, dampingFraction: 0.46)) { slimeTriggered = true }
            slimeVisualTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(180))
                guard !Task.isCancelled else { return }
                withAnimation(.easeIn(duration: 0.12)) { self?.slimeTriggered = false }
            }
        }
    }
}

package struct VirtualPropsView: View {
    private let studioOpen: Bool
    package init(model: VirtualPropsViewModel, studioOpen: Bool = false) {
        self.model = model
        self.studioOpen = studioOpen
    }
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @ObservedObject var model: VirtualPropsViewModel
    private enum Tool {
        case bell, slime, candle, beat

        var title: String {
            switch self {
            case .bell: VirtualPropKind.bell.displayName
            case .slime: VirtualPropKind.slime.displayName
            case .candle: VirtualPropKind.candle.displayName
            case .beat: "脑波"
            }
        }
    }
    @StateObject private var beat = BeatPlayer()
    @State private var expandedProp: Tool = .bell
    @AppStorage("props.bell.tone") private var tone = BellTone.brass
    @AppStorage("props.bell.duration") private var duration = 5

    package var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            bellAndSlime
                            candleAndBeat
                        }
                        VStack(spacing: 8) {
                            HStack(spacing: 8) { bellAndSlime }
                            HStack(spacing: 8) { candleAndBeat }
                        }
                    }
                    switch expandedProp {
                    case .bell: expandedBell
                    case .slime: expandedSlime
                    case .candle: candleCard
                    case .beat: BeatPanel(enabled: model.soundEnabled, audio: beat)
                    }
                    DisclosureGroup("辅助反馈") { settings }.padding()
                }.padding()
            }
            .modifier(TeaSurface())
            .modifier(BeatLifecycle(audio: beat, enabled: model.soundEnabled && !studioOpen))
            .onAppear { if model.snapshot.candleState == .lit || model.snapshot.candleScheduledAt != nil { expandedProp = .candle } }
            .onAppear {
                model.tone = tone
                Task { await model.engine.selectBell(tone) }
                model.sceneChanged(active: scenePhase == .active)
                model.updatePreferences(reduceMotion: systemReduceMotion)
            }
            .onDisappear {
                model.sceneChanged(active: false)
                model.setShakeEnabled(false)
            }
            .onChange(of: studioOpen) { _, open in
                if open { model.setShakeEnabled(false) }
            }
            .onChange(of: tone) { _, value in model.tone = value; Task { await model.engine.selectBell(value) } }
            .onChange(of: expandedProp) { old, _ in
                if old == .bell { Task { await model.engine.stopBell(); await model.engine.setBellMotionEnabled(false) } }
            }
#if os(iOS)
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in
                Task { await model.engine.stopBell() }
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { note in
                if note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                    Task { await model.engine.stopBell() }
                }
            }
#endif
            .onChange(of: systemReduceMotion) { _, value in model.updatePreferences(reduceMotion: value) }
            .onChange(of: scenePhase) { _, phase in model.sceneChanged(active: phase == .active) }
        }
    }

    private var settings: some View {
        Group {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("播放道具声音", isOn: $model.soundEnabled)
                    .onChange(of: model.soundEnabled) { _, _ in model.updatePreferences(reduceMotion: systemReduceMotion) }
                Toggle("使用触觉反馈", isOn: $model.hapticsEnabled)
                    .disabled(!model.snapshot.hapticsAvailable)
                    .onChange(of: model.hapticsEnabled) { _, _ in model.updatePreferences(reduceMotion: systemReduceMotion) }
                if !model.snapshot.hapticsAvailable {
                    Text("当前设备不支持 Core Haptics，所有道具仍可正常使用。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if systemReduceMotion {
                    Label("已遵循系统“减少动态效果”，保留静态状态反馈。", systemImage: "accessibility")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.vertical, 4)
        }
    }

    @ViewBuilder private var bellAndSlime: some View {
        compactProp(.bell, icon: "bell.fill", color: .brown)
        compactProp(.slime, icon: "drop.fill", color: .teal)
    }

    @ViewBuilder private var candleAndBeat: some View {
        compactProp(.candle, icon: model.snapshot.candleState == .lit ? "flame.fill" : "flame", color: .orange)
        compactProp(.beat, icon: beat.deadline == nil ? "moon.stars.fill" : "waveform", color: .indigo)
    }

    private func compactProp(_ prop: Tool, icon: String, color: Color) -> some View {
        let selected = expandedProp == prop
        return Button {
            withAnimation(systemReduceMotion ? nil : .easeInOut(duration: 0.22)) { expandedProp = prop }
        } label: {
            VStack(spacing: 7) {
                Image(systemName: icon).font(.title2).foregroundStyle(color.gradient)
                Text(prop.title).font(.subheadline.weight(.medium)).foregroundStyle(TeaTheme.ink)
                    .lineLimit(1).fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 78)
            .background(selected ? color.opacity(0.13) : TeaTheme.card, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(selected ? color.opacity(0.65) : .clear))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var expandedBell: some View {
        GroupBox {
            VStack(spacing: 12) {
                Button { model.ringBell() } label: {
                    HandBell(tone: tone, started: model.bellStart, deadline: model.snapshot.bellEndsAt, reduceMotion: systemReduceMotion)
                }
                .disabled(model.snapshot.bellEndsAt != nil)
                .buttonStyle(.plain)
                .accessibilityLabel("点按摇铃")
                Text(VirtualPropKind.bell.displayName).font(.title3.weight(.semibold))
                Text("轻点铃身，或开启晃动触发后摇一摇。")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Picker("铃声音色", selection: $tone) {
                    ForEach(BellTone.allCases, id: \.self) { item in
                        Text("\(item.rawValue) · \(item.title)").tag(item)
                    }
                }.disabled(model.snapshot.bellEndsAt != nil)
                Button("摇响一次", systemImage: "bell.fill", action: { model.ringBell() })
                    .buttonStyle(.bordered)
                    .disabled(model.snapshot.bellEndsAt != nil)
                    .accessibilityLabel("摇铃一次")
                    .accessibilityHint("双击即可摇响，无需晃动手机")
                    .accessibilityAction(named: "无需晃动，点按摇铃") { model.ringBell(accessibility: true) }
                Divider()
                if let end = model.snapshot.bellEndsAt {
                    HStack {
                        Text("持续摇铃中")
                        Text(end, style: .timer).monospacedDigit()
                        Button("停止", systemImage: "stop.fill") {
                            Task { await model.engine.stopBell() }
                        }.buttonStyle(.borderedProminent).tint(TeaTheme.fill)
                    }
                } else {
                    BellDurationControl(duration: $duration)
                    Button("持续摇铃 " + BellDurationControl.label(duration), systemImage: "repeat") {
                        Task { await model.engine.ringBell(seconds: duration) }
                    }.buttonStyle(.borderedProminent).tint(TeaTheme.fill)
                }
                Toggle("晃动触发", isOn: Binding(
                    get: { model.snapshot.bellMotionRequested },
                    set: { model.setShakeEnabled($0) }
                )).disabled(!model.snapshot.motionAvailable)
                if !model.snapshot.motionAvailable { Text("当前无可用运动传感器").font(.caption).foregroundStyle(.secondary) }
            }.frame(maxWidth: .infinity).padding(.vertical, 10)
        }
    }

    private var expandedSlime: some View {
        GroupBox {
            VStack(spacing: 12) {
                Text("史莱姆凝胶").font(.title3.weight(.semibold))

                GooInteractionSurface(triggered: model.slimeTriggered,
                                      reduceMotion: systemReduceMotion) { phase, strength in
                    model.interactSlime(phase, strength: strength)
                }
                .frame(height: 250)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("可交互史莱姆凝胶")
                .accessibilityHint("拖动、按压或双击，使黏液拉伸并播放短促咕叽音")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { model.squishSlime(accessibility: true) }
                Text("按住揉捏，慢慢拉开，松手让它弹回来。")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }.frame(maxWidth: .infinity).padding(.vertical, 10)
        }
    }

    private var candleCard: some View {
        GroupBox("香薰蜡烛") {
            VStack(spacing: 12) {
                Button { model.activateCandle() } label: {
                    CandleScene(isLit: model.snapshot.candleState == .lit,
                            reduceMotion: systemReduceMotion)
                    .frame(height: 245)
                }.buttonStyle(.plain).accessibilityLabel(candleButtonTitle)
                Text("点燃时间").font(.caption).foregroundStyle(.secondary)
                Picker("多久后点燃", selection: $model.candleDelayMinutes) {
                    Text("立即").tag(0); Text("5 分").tag(5); Text("15 分").tag(15); Text("30 分").tag(30)
                }.pickerStyle(.segmented).disabled(model.snapshot.candleState == .lit || model.snapshot.candleScheduledAt != nil)
                Text("燃烧时长").font(.caption).foregroundStyle(.secondary)
                Picker("燃烧时长", selection: $model.candleBurnMinutes) {
                    Text("不定时").tag(0); Text("5 分").tag(5); Text("15 分").tag(15)
                    Text("30 分").tag(30); Text("自定义").tag(-1)
                }.pickerStyle(.segmented).disabled(model.snapshot.candleState == .lit || model.snapshot.candleScheduledAt != nil)
                if model.candleBurnMinutes == -1 {
                    Stepper("自定义燃烧 \(model.customCandleBurnMinutes) 分钟",
                            value: $model.customCandleBurnMinutes, in: 1...480)
                        .disabled(model.snapshot.candleState == .lit
                                  || model.snapshot.candleScheduledAt != nil)
                }
                Button(candleButtonTitle,
                       systemImage: candleButtonIcon,
                       action: { model.activateCandle() })
                    .buttonStyle(.borderedProminent).tint(TeaTheme.fill)
                    .accessibilityLabel(candleButtonTitle)
                    .accessibilityValue(candleAccessibilityValue)
                    .accessibilityHint("不需要吹气或晃动手机")
                    .accessibilityAction(named: candleButtonTitle) {
                        model.activateCandle(accessibility: true)
                    }
                if let scheduled = model.snapshot.candleScheduledAt {
                    Text("距离点燃 \(scheduled, style: .timer)")
                        .font(.caption).foregroundStyle(TeaTheme.red)
                }
                if let deadline = model.snapshot.candleExtinguishAt {
                    Text("距离熄灭 \(deadline, style: .timer)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("轻点烛身即可操作。烛火声可与音乐和双耳节拍一起播放。")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }.frame(maxWidth: .infinity).padding(.vertical, 8)
        }
    }

    private var candleButtonTitle: String {
        if model.snapshot.candleState == .lit { return "熄灭蜡烛" }
        if model.snapshot.candleScheduledAt != nil { return "取消预约点燃" }
        return model.candleDelayMinutes == 0 ? "点亮蜡烛" : "预约点燃"
    }
    private var candleButtonIcon: String {
        if model.snapshot.candleState == .lit { return "lightbulb.slash" }
        if model.snapshot.candleScheduledAt != nil { return "timer.square" }
        return model.candleDelayMinutes == 0 ? "flame.fill" : "timer"
    }
    private var candleAccessibilityValue: String {
        if model.snapshot.candleState == .lit { return "已点亮" }
        if model.snapshot.candleScheduledAt != nil { return "已预约" }
        return "已熄灭"
    }

    private var eventLog: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                if model.recentEvents.isEmpty { Text("尚无事件").foregroundStyle(.secondary) }
                ForEach(model.recentEvents) { event in
                    HStack {
                        Text(actionText(event.action)).font(.caption).foregroundStyle(TeaTheme.red)
                        Spacer(); Text(originText(event.origin)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
        }
    }

    private func originText(_ origin: PropEventOrigin) -> String {
        switch origin {
        case .userInteraction: "点击"; case .motionGesture: "晃动"; case .timer: "计时器"
        case .accessibilityAction: "无障碍操作"; case .experienceOrchestrator: "体验编排"
        }
    }

    private func actionText(_ action: String) -> String {
        switch action {
        case VirtualPropAction.bellRang.rawValue: "摇铃响起"
        case VirtualPropAction.slimeSquished.rawValue: "史莱姆黏液交互"
        case VirtualPropAction.candleLit.rawValue: "蜡烛点燃"
        case VirtualPropAction.candleExtinguished.rawValue: "蜡烛熄灭"
        default: action
        }
    }
}

private struct CandleScene: View {
    let isLit: Bool
    @State private var smoke = false
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || !isLit)) { timeline in
            let phase = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            let flicker = isLit ? 0.94 + sin(phase * 8.7) * 0.045 + sin(phase * 13.1) * 0.025 : 0
            ZStack {
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.08, green: 0.055, blue: 0.16),
                                                  Color(red: 0.29, green: 0.14, blue: 0.20)],
                                         startPoint: .top, endPoint: .bottom))
                if isLit {
                    RadialGradient(colors: [Color.orange.opacity(0.44 * flicker),
                                            TeaTheme.red.opacity(0.17), .clear],
                                   center: UnitPoint(x: 0.5, y: 0.31), startRadius: 4, endRadius: 118)
                        .blendMode(.screen)
                }
                EmberField(time: phase, intensity: flicker)
                Ellipse().fill(.black.opacity(0.38)).frame(width: 138, height: 23)
                    .blur(radius: 8).offset(y: 94)

                Ellipse().fill(LinearGradient(colors: [.brown, .orange.opacity(0.56), .brown], startPoint: .leading, endPoint: .trailing))
                    .frame(width: 174, height: 26).offset(y: 97)
                Ellipse().fill(.black.opacity(0.52)).frame(width: 166, height: 19).offset(y: 95)
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(LinearGradient(stops: [
                            .init(color: Color(red: 0.98, green: 0.91, blue: 0.84), location: 0),
                            .init(color: Color(red: 0.74, green: 0.49, blue: 0.42), location: 0.46),
                            .init(color: Color(red: 0.36, green: 0.17, blue: 0.16), location: 1)
                        ], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 112, height: 126)
                        .overlay {
                            RoundedRectangle(cornerRadius: 22)
                                .fill(RadialGradient(colors: [.yellow.opacity(0.67 * flicker), .orange.opacity(0.42 * flicker), .clear],
                                                     center: .top, startRadius: 6, endRadius: 96))
                                .overlay {
                                    Image(systemName: "leaf.fill").font(.title2)
                                        .foregroundStyle(.white.opacity(0.76))
                                        .padding(8).background(.brown.opacity(0.22), in: Circle())
                                        .overlay(Circle().stroke(.white.opacity(0.52)))
                                        .offset(y: 14)
                                }
                        }
                        .overlay(alignment: .trailing) {
                            Capsule().fill(Color.white.opacity(0.18)).frame(width: 9, height: 82)
                                .padding(.trailing, 17).padding(.top, 23)
                        }
                    Capsule().fill(Color(red: 0.93, green: 0.75, blue: 0.68))
                        .frame(width: 13, height: 50).offset(x: -43, y: 47)
                    Ellipse()
                        .fill(RadialGradient(colors: [Color(red: 0.48, green: 0.22, blue: 0.19),
                                                     Color(red: 0.91, green: 0.69, blue: 0.61)],
                                             center: .center, startRadius: 3, endRadius: 54))
                        .frame(width: 112, height: 27)
                    Ellipse().fill(Color.orange.opacity(0.25 + 0.46 * flicker)).frame(width: 55, height: 11).offset(y: 8)
                    Capsule().fill(Color.black.opacity(0.82)).frame(width: 4, height: 24).offset(y: -12)
                    if isLit {
                        ZStack {
                            FlameShape()
                                .fill(LinearGradient(colors: [.orange.opacity(0.28), .orange, .yellow, .white, .indigo.opacity(0.7)],
                                                     startPoint: .top, endPoint: .bottom))
                                .frame(width: 36, height: 76)
                            FlameShape().fill(.white.opacity(0.78)).frame(width: 18, height: 36).offset(y: 13)
                        }
                        .scaleEffect(x: 0.94 + CGFloat(sin(phase * 7.3)) * 0.045,
                                     y: CGFloat(flicker), anchor: .bottom)
                        .rotationEffect(.degrees(sin(phase * 5.9) * 3.2 + sin(phase * 2.4) * 4), anchor: .bottom)
                        .offset(y: -80)
                        .shadow(color: .orange.opacity(0.82), radius: 13)
                        .transition(.asymmetric(insertion: .scale(scale: 0.35, anchor: .bottom).combined(with: .opacity), removal: .opacity))
                    }
                }
                .offset(y: 33)
                if smoke && !reduceMotion {
                    WickSmoke()
                }

                if isLit && !reduceMotion {
                    Circle().fill(.orange.opacity(0.75)).frame(width: 3, height: 3)
                        .offset(x: 25 + sin(phase * 2) * 7, y: -74 - abs(sin(phase * 1.7)) * 22)
                    Circle().fill(.yellow.opacity(0.5)).frame(width: 2, height: 2)
                        .offset(x: -20 + cos(phase * 1.6) * 8, y: -59 - abs(cos(phase * 1.3)) * 30)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 30))
            .animation(reduceMotion ? nil : .easeInOut(duration: isLit ? 1.2 : 1.0), value: isLit)
            .onChange(of: isLit) { _, lit in smoke = !lit && !reduceMotion }
            .task(id: smoke) {
                if smoke {
                    do { try await Task.sleep(for: .seconds(1.6)); smoke = false } catch {}
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .stroke(.white.opacity(0.12), lineWidth: 1)
            }
        }
    }
}

private struct WickSmoke: View {
    @State private var rising = false
    var body: some View {
        ForEach(0..<4) { i in
            Ellipse().fill(.white.opacity(0.34))
                .frame(width: rising ? 31 : 5, height: rising ? 39 : 12)
                .blur(radius: rising ? 10 : 3)
                .offset(x: rising ? (i.isMultiple(of: 2) ? 12 : -9) : 0, y: rising ? -109 : -40)
                .opacity(rising ? 0 : 1)
                .animation(.easeOut(duration: 1.1).delay(Double(i) * 0.12), value: rising)
        }.onAppear { rising = true }
    }
}

private struct FlameShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addCurve(to: CGPoint(x: rect.maxX, y: rect.height * 0.64),
                      control1: CGPoint(x: rect.width * 0.74, y: rect.height * 0.2),
                      control2: CGPoint(x: rect.maxX, y: rect.height * 0.39))
        path.addCurve(to: CGPoint(x: rect.midX, y: rect.maxY),
                      control1: CGPoint(x: rect.maxX, y: rect.height * 0.88),
                      control2: CGPoint(x: rect.width * 0.7, y: rect.maxY))
        path.addCurve(to: CGPoint(x: rect.minX, y: rect.height * 0.64),
                      control1: CGPoint(x: rect.width * 0.24, y: rect.maxY),
                      control2: CGPoint(x: rect.minX, y: rect.height * 0.85))
        path.addCurve(to: CGPoint(x: rect.midX, y: rect.minY),
                      control1: CGPoint(x: rect.minX, y: rect.height * 0.37),
                      control2: CGPoint(x: rect.width * 0.38, y: rect.height * 0.25))
        path.closeSubpath()
        return path
    }
}
#endif
