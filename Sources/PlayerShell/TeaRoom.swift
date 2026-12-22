import SwiftUI
import AVFoundation
import FeatureProps
import FeatureWhiteNoise

struct TeaRoom: View {
    let player: ListeningModel
    let openLibrary: () -> Void
    @StateObject private var props = VirtualPropsViewModel()
    @StateObject private var noise = WhiteNoiseViewModel()
    @State private var sounds = true
    @State private var studio = false
    @State private var saved = false

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("茶间").font(.largeTitle.bold())
                Spacer()
                Button("录制声轨", systemImage: "waveform.badge.mic") { studio = true }
                    .buttonStyle(.borderedProminent).tint(TeaTheme.fill).buttonBorderShape(.capsule)
            }.padding(.top, 10).padding(.horizontal, 20)
            Picker("声音", selection: $sounds) {
                Text("白噪音").tag(true)
                Text("小道具").tag(false)
            }.pickerStyle(.segmented).padding(.horizontal, 20)
            if sounds { WhiteNoiseView(model: noise) }
            else { VirtualPropsView(model: props, studioOpen: studio) }
        }
        .background(TeaTheme.background)
        .sheet(isPresented: $studio, onDismiss: {
            if saved { saved = false; openLibrary() }
        }) {
            RecordingSheet(player: player, prepare: {
                await player.releasePlayback()
                await props.engine.silenceForRecording()
                await noise.silence()
            }, onSave: { saved = true; studio = false })
        }
    }
}

private struct RecordingSheet: View {
    let player: ListeningModel
    let prepare: @MainActor () async -> Void
    let onSave: () -> Void
    @StateObject private var recorder = TeaRecorder()
    @AppStorage("studio.bell.addSeconds") private var bellSeconds = 5
    @AppStorage("studio.gel.addSeconds") private var gelSeconds = 5
    @State private var discard = false
    @State private var close = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if recorder.state == .idle {
                        #if os(iOS)
                        Picker("录音方式", selection: $recorder.microphone) {
                            Text("茶间内录").tag(false)
                            Text("麦克风").tag(true)
                        }.pickerStyle(.segmented)
                        #endif
                        Text(recorder.microphone ? "录制身边的声音。开始时会暂停播放并关闭茶间音效。"
                             : "只录下方的混音。开始时会暂停播放并关闭其他音效，无需麦克风。")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    if recorder.state == .busy { ProgressView("正在处理…").padding() }
                    else if recorder.hasDraft { review }
                    else {
                        if recorder.state == .idle { transport }
                        if !recorder.microphone { mixer }
                    }
                    if let message = recorder.message {
                        Text(message).foregroundStyle(TeaTheme.red).font(.subheadline)
                    }
                }.padding(20).frame(maxWidth: 540).frame(maxWidth: .infinity)
            }
            .background(TeaTheme.background)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if recorder.state == .recording {
                    HStack {
                        Label(teaTime(Int64(recorder.seconds * 1000)), systemImage: "record.circle")
                            .font(.title3.monospacedDigit()).foregroundStyle(TeaTheme.red)
                        Spacer()
                        Button("停止录音", systemImage: "stop.fill") { Task { await recorder.stop() } }
                            .buttonStyle(.borderedProminent).tint(TeaTheme.fill).buttonBorderShape(.capsule)
                    }.padding().background(.regularMaterial)
                }
            }
            .navigationTitle("录制助眠声轨")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        if recorder.state == .idle { dismiss() }
                        else { close = true; discard = true }
                    }.disabled(recorder.state == .busy || recorder.state == .recording)
                }
            }
            .confirmationDialog("放弃这次录音？", isPresented: $discard, titleVisibility: .visible) {
                Button("放弃录音", role: .destructive) {
                    Task { await recorder.discard(); if close { dismiss() } }
                }
                Button("取消", role: .cancel) {}
            }
        }
        .interactiveDismissDisabled(recorder.state != .idle)
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(200)) } catch { break }
                await recorder.tick()
            }
        }
        .onDisappear { Task { await recorder.interrupt() } }
        .onChange(of: phase) { _, new in
            if new == .background { Task { await recorder.interrupt() } }
        }
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
            if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
                Task { await recorder.interrupt() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { note in
            if note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                Task { await recorder.interrupt() }
            }
        }
        #endif
    }

    private var transport: some View {
        VStack(spacing: 8) {
            Button {
                Task { await recorder.start(prepare: prepare) }
            } label: {
                Label("开始录音", systemImage: "record.circle")
                    .font(.headline).frame(minWidth: 148, minHeight: 38)
            }.buttonStyle(.borderedProminent).tint(TeaTheme.fill).buttonBorderShape(.capsule)
            Text("离开前台将停止录音，返回后可试听保存。").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var mixer: some View {
        VStack(spacing: 16) {
            GroupBox("小道具") {
                effectRow(bell: true)
                Divider()
                effectRow(bell: false)
                Text("点「+秒数」开始计时，再点可续时。连续播放时点「+秒数」会从现在开始倒计时。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            GroupBox("脑波 · 双耳节拍") {
                Picker("节拍", selection: $recorder.beat) {
                    Text("关闭").tag(nil as BeatPreset?)
                    ForEach(BeatPreset.allCases, id: \.self) { preset in
                        Text(preset.title + " · " + String(preset.rawValue) + " Hz").tag(Optional(preset))
                    }
                }.pickerStyle(.menu)
                if recorder.beat != nil {
                    level("脑波", "headphones", $recorder.beatVolume)
                    Text("保留左右声道，建议戴耳机低音量试听。").font(.caption).foregroundStyle(.secondary)
                }
            }
            GroupBox("底声与烛火") {
                Picker("底声", selection: $recorder.source) {
                    ForEach(NatureSound.allCases, id: \.self) { Text($0.title).tag(WhiteNoiseSource.nature($0)) }
                    ForEach(ProceduralNoiseKind.allCases) { Text($0.displayName).tag(WhiteNoiseSource.procedural($0)) }
                }.disabled(recorder.state != .idle)
                level("底声", "waveform", $recorder.noise)
                Picker("烛火音色", selection: $recorder.flame) {
                    ForEach(CandleSound.allCases, id: \.self) { Text($0.title).tag($0) }
                }.disabled(recorder.state != .idle)
                level("烛火", "flame.fill", $recorder.candle)
                Text("底声和烛火请在录制前选好，录制中可调音量，调到零即静音。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func effectRow(bell: Bool) -> some View {
        let name = bell ? "摇铃" : "史莱姆"
        return VStack(spacing: 8) {
            HStack {
                Label(name, systemImage: bell ? "bell.fill" : "drop.fill")
                Spacer()
                if bell {
                    Picker("铃声", selection: $recorder.tone) {
                        ForEach(BellTone.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.labelsHidden()
                } else {
                    Picker("史莱姆音效", selection: $recorder.texture) {
                        ForEach(GelSound.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.labelsHidden()
                }
            }
            StudioEffectControls(name: name, timer: bell ? recorder.bellTimer : recorder.gelTimer,
                                 seconds: bell ? $bellSeconds : $gelSeconds,
                                 recording: recorder.state == .recording) {
                recorder.trigger(bell: bell)
            }
        }
    }

    private func level(_ label: String, _ icon: String, _ value: Binding<Double>) -> some View {
        HStack {
            Label(label, systemImage: icon).font(.subheadline)
            Slider(value: value, in: 0...0.45, step: 0.01).accessibilityLabel(label)
            Text(value.wrappedValue.formatted(.percent.precision(.fractionLength(0))))
                .font(.caption.monospacedDigit()).frame(width: 38)
        }
    }

    private var review: some View {
        let playing = recorder.state == .preview
        return GroupBox("试听与保存") {
            TextField("声轨名称", text: $recorder.title).textFieldStyle(.roundedBorder)
            HStack {
                Button(playing ? "停止试听" : "试听", systemImage: playing ? "stop.fill" : "play.fill") {
                    Task { if playing { await recorder.stop() } else { await recorder.listen() } }
                }.buttonStyle(.bordered)
                Spacer()
                if playing { Text(teaTime(Int64(recorder.previewPosition * 1000)) + " /") }
                Text(teaTime(Int64(recorder.seconds * 1000)))
            }.monospacedDigit()
            Button {
                Task {
                    if await recorder.save(to: player.library) {
                        await player.reload()
                        onSave()
                    }
                }
            } label: {
                Label("保存到资料库", systemImage: "music.note.list").frame(maxWidth: .infinity, minHeight: 36)
            }.buttonStyle(.borderedProminent).tint(TeaTheme.fill).buttonBorderShape(.capsule)
                .disabled(playing || recorder.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("重新录制", role: .destructive) { close = false; discard = true }
        }
    }
}
