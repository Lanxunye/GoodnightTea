#if canImport(SwiftUI)
import TeaAudioCore
import FeaturePlayback
import FeatureWhiteNoise
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class WhiteNoiseViewModel: ObservableObject {
    @Published var snapshot = WhiteNoiseSnapshot()
    @Published var selectedSource: WhiteNoiseSource = .procedural(.pink)
    @Published var volume = WhiteNoiseEngine.defaultSafeVolume
    @Published var timerMinutes = 0
    @Published var fadeSeconds = 2
    @Published var presets = WhiteNoisePreset.builtIns
    @Published var errorMessage: String?
    @Published var riskWarning: HearingRiskWarning?
    @Published var importedSound: LicensedEnvironmentSound?

    private enum PendingAction { case start, volume(Double), preset(WhiteNoisePreset) }
    private var pendingAction: PendingAction?
    private let engine = WhiteNoiseEngine(audioSession: PlaybackAudioSessionController.shared)
    private let presetStore = WhiteNoisePresetStore()
    private let environmentLibrary = LicensedEnvironmentSoundLibrary()
    private var updateTask: Task<Void, Never>?

    init() {
        updateTask = Task { [weak self] in
            guard let stream = await self?.engine.updates() else { return }
            for await value in stream { self?.snapshot = value }
        }
        Task { presets = (try? await presetStore.presets()) ?? WhiteNoisePreset.builtIns }
    }

    func toggle() {
        Task {
            if snapshot.state == .playing { _ = await engine.pause(); return }
            if snapshot.state == .paused || snapshot.state == .interrupted {
                do {
                    if snapshot.source != selectedSource { _ = try await engine.switchSource(to: selectedSource) }
                    _ = try await engine.resume(); errorMessage = nil
                } catch { handle(error, pending: .start) }
                return
            }
            await start(acknowledged: false)
        }
    }

    deinit { updateTask?.cancel() }
    func silence() async { _ = await engine.stop(immediately: true) }
    func stop() { Task { _ = await engine.stop() } }

    func select(_ source: WhiteNoiseSource) {
        guard source != selectedSource else { return }
        selectedSource = source
        errorMessage = nil
        if snapshot.state == .playing {
            Task {
                do { _ = try await engine.switchSource(to: source) }
                catch { errorMessage = describe(error) }
            }
        }
    }

    func updateVolume(_ value: Double) {
        volume = value
        guard snapshot.state == .playing else { return }
        Task { do { _ = try await engine.setVolume(value); errorMessage = nil }
            catch { handle(error, pending: .volume(value)) } }
    }

    func updateTimer() {
        Task {
            do { _ = try await engine.setStopTimer(timerDuration); errorMessage = nil }
            catch { errorMessage = describe(error) }
        }
    }

    func apply(_ preset: WhiteNoisePreset) {
        selectedSource = preset.source; volume = preset.volume
        timerMinutes = Int((preset.stopAfter?.rawValue ?? 0) / 60_000)
        fadeSeconds = Int(preset.fade.fadeIn.rawValue / 1_000)
        Task { do { _ = try await engine.apply(preset); errorMessage = nil }
            catch { handle(error, pending: .preset(preset)) } }
    }

    func savePreset(name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { errorMessage = "请输入预设名称。"; return }
        let preset = WhiteNoisePreset(name: clean, source: selectedSource, volume: volume,
                                      fade: fadeValue, stopAfter: timerDuration)
        Task { do { try await presetStore.save(preset); presets = try await presetStore.presets(); errorMessage = nil }
            catch { errorMessage = "预设保存失败：\(error.localizedDescription)" } }
    }

    func importEnvironment(url: URL, title: String, licenseName: String, attribution: String) {
        Task {
            do {
                let sound = try await environmentLibrary.importSound(
                    from: url, title: title,
                    license: .init(licenseName: licenseName, attribution: attribution)
                )
                importedSound = sound; select(.environment(sound))
            } catch { errorMessage = describe(error) }
        }
    }

    func confirmRisk() {
        guard let action = pendingAction else { riskWarning = nil; return }
        riskWarning = nil; pendingAction = nil
        Task {
            do {
                switch action {
                case .start: await start(acknowledged: true)
                case let .volume(value): _ = try await engine.setVolume(value, hearingRiskAcknowledged: true)
                case let .preset(preset): _ = try await engine.apply(preset, hearingRiskAcknowledged: true)
                }
            } catch { errorMessage = describe(error) }
        }
    }

    func reconcileAfterForeground() { Task { _ = await engine.reconcileAfterForeground() } }

    private func start(acknowledged: Bool) async {
        do {
            try await engine.setFade(fadeValue)
            _ = try await engine.start(source: selectedSource, volume: volume,
                                       stopAfter: timerDuration,
                                       hearingRiskAcknowledged: acknowledged)
            errorMessage = nil
        } catch { handle(error, pending: .start) }
    }
    private var timerDuration: Milliseconds? {
        timerMinutes == 0 ? nil : .init(rawValue: Int64(timerMinutes * 60_000))
    }
    private var fadeValue: PlaybackFade {
        .init(fadeIn: .init(rawValue: Int64(fadeSeconds * 1_000)),
              fadeOut: .init(rawValue: Int64(fadeSeconds * 1_000)))
    }
    private func handle(_ error: Error, pending: PendingAction) {
        if case let WhiteNoiseEngineError.hearingRiskAcknowledgementRequired(warning) = error {
            riskWarning = warning; pendingAction = pending
        } else { errorMessage = describe(error) }
    }
    private func describe(_ error: Error) -> String {
        switch error {
        case WhiteNoiseEngineError.invalidVolume: "音量必须在 0% 至 100% 之间。"
        case WhiteNoiseEngineError.invalidDuration: "定时或淡入淡出时间无效。"
        case WhiteNoiseEngineError.missingOrInvalidEnvironmentLicense: "环境声必须填写明确的许可证和归属信息。"
        case WhiteNoiseEngineError.environmentFileUnavailable: "环境声文件不可读。"
        case WhiteNoiseEngineError.noPreparedSource: "请先选择一种白噪音。"
        default: "白噪音操作失败：\(error.localizedDescription)"
        }
    }
}

package struct WhiteNoiseView: View {
    package init() { _model = StateObject(wrappedValue: WhiteNoiseViewModel()) }
    init(model: WhiteNoiseViewModel) { _model = StateObject(wrappedValue: model) }
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model: WhiteNoiseViewModel
    @State private var presetName = ""
    @State private var showingImporter = false
    @State private var environmentTitle = ""
    @State private var licenseName = ""
    @State private var attribution = ""

    package var body: some View {
        NavigationStack {
            Form {
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 80))], spacing: 10) {
                        ForEach(NatureSound.allCases, id: \.self) { sound in
                            sourceButton(.nature(sound), icon: sound.symbol)
                        }
                        ForEach(ProceduralNoiseKind.allCases) { kind in
                            sourceButton(.procedural(kind), icon: "waveform")
                        }
                    }
                    if let sound = model.importedSound {
                        Button(sound.title) { model.select(.environment(sound)) }
                    }
                    HStack {
                        Button(model.snapshot.state == .playing ? "暂停" : "播放",
                               systemImage: model.snapshot.state == .playing ? "pause.fill" : "play.fill",
                               action: { model.toggle() })
                            .buttonStyle(.borderedProminent).tint(TeaTheme.fill)
                        Button("停止", systemImage: "stop.fill", action: { model.stop() }).buttonStyle(.bordered)
                    }
                    LabeledContent("当前声音", value: model.selectedSource.displayName)
                    HStack {
                        Slider(value: Binding(get: { model.volume }, set: { value in model.updateVolume(value) }), in: 0...1)
                        Text("\(Int(model.volume * 100))%").monospacedDigit().frame(width: 44)
                    }
                    Text("可与播放器叠加，音量独立调节。")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section("过渡与定时") {
                    Picker("淡入淡出", selection: $model.fadeSeconds) {
                        Text("关闭").tag(0); Text("1 秒").tag(1); Text("2 秒").tag(2); Text("5 秒").tag(5)
                    }
                    Picker("定时停止", selection: $model.timerMinutes) {
                        Text("关闭").tag(0); Text("10 分钟").tag(10); Text("30 分钟").tag(30)
                        Text("60 分钟").tag(60); Text("90 分钟").tag(90)
                    }.onChange(of: model.timerMinutes) { _, _ in model.updateTimer() }
                }

                Section("预设") {
                    ForEach(model.presets) { preset in
                        Button { model.apply(preset) } label: {
                            HStack { Text(preset.name); Spacer(); Text("\(Int(preset.volume * 100))%").foregroundStyle(.secondary) }
                        }
                    }
                    HStack {
                        TextField("新预设名称", text: $presetName)
                        Button("保存") { model.savePreset(name: presetName); presetName = "" }
                    }
                }

                DisclosureGroup("导入环境声") {
                    TextField("声音名称", text: $environmentTitle)
                    TextField("许可证（如 CC BY 4.0）", text: $licenseName)
                    TextField("作者 / 来源归属", text: $attribution)
                    Button("选择本地音频文件", systemImage: "doc.badge.plus") { showingImporter = true }
                    Text("导入前请填写许可证和作者。")
                        .font(.caption).foregroundStyle(.secondary)
                }

                if let error = model.errorMessage { Section { Text(error).foregroundStyle(.red) } }
            }
            .modifier(TeaSurface())

            .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.audio]) { result in
                if case let .success(url) = result {
                    model.importEnvironment(url: url, title: environmentTitle,
                                            licenseName: licenseName, attribution: attribution)
                }
            }
            .alert("高音量长时播放提示", isPresented: riskBinding) {
                Button("降低音量", role: .cancel) { model.updateVolume(WhiteNoiseEngine.defaultSafeVolume) }
                Button("我已了解，继续") { model.confirmRisk() }
            } message: { Text(model.riskWarning?.message ?? "") }
            .onChange(of: scenePhase) { _, phase in if phase == .active { model.reconcileAfterForeground() } }
        }
    }

    private func sourceButton(_ source: WhiteNoiseSource, icon: String) -> some View {
        let active = source == model.selectedSource
        return Button { model.select(source) } label: {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.title3)
                Text(source.displayName).font(.caption)
            }
            .frame(maxWidth: .infinity, minHeight: 68)
            .background(active ? TeaTheme.fill : TeaTheme.background, in: RoundedRectangle(cornerRadius: 14))
            .foregroundStyle(active ? Color.white : TeaTheme.ink)
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }

    private var riskBinding: Binding<Bool> {
        .init(get: { model.riskWarning != nil }, set: { if !$0 { model.riskWarning = nil } })
    }

}
#endif
