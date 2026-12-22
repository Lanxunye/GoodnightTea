import AVFoundation
import FeaturePlayback
import FeatureProps
import SwiftUI

@MainActor final class BeatPlayer: ObservableObject {
    @Published var preset = BeatPreset.alpha
    @Published var minutes = 15
    @Published var volume = 0.18
    @Published var deadline: Date?
    @Published var error: String?
    private var player: AVAudioPlayer?
    private var run: Task<Void, Never>?
    private let session = PlaybackAudioSessionController.shared

    func start() {
        guard deadline == nil else { return }
        error = nil
        let end = Date().addingTimeInterval(Double(minutes * 60))
        deadline = end
        run = Task {
            do {
                try await session.acquire(for: .binauralBeats)
                try Task.checkCancellation()
                let track = try AVAudioPlayer(data: preset.audio)
                track.numberOfLoops = -1
                track.volume = 0
                guard track.play() else { throw CocoaError(.fileReadUnknown) }
                player = track
                track.setVolume(Float(volume), fadeDuration: 1)
                try await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow - 1)))
                track.setVolume(0, fadeDuration: 1)
                try await Task.sleep(for: .seconds(1))
                stop()
            } catch {
                guard !Task.isCancelled else { return }
                self.error = "播放失败，请检查音频输出后重试。"
                stop()
            }
        }
    }

    func adjust() { player?.setVolume(Float(volume), fadeDuration: 0.08) }

    func stop() {
        guard deadline != nil else { return }
        run?.cancel()
        run = nil
        player?.stop()
        player = nil
        deadline = nil
        Task { await session.release(for: .binauralBeats) }
    }
}

struct BeatPanel: View {
    let enabled: Bool
    @ObservedObject var audio: BeatPlayer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Image(systemName: "moon.stars.fill").font(.title2).foregroundStyle(.indigo)
                        .frame(width: 44, height: 44).background(.indigo.opacity(0.09), in: Circle())
                    VStack(alignment: .leading) {
                        Text("脑波 · 双耳节拍").font(.headline)
                        if let end = audio.deadline {
                            Text(end, style: .timer).monospacedDigit()
                        } else {
                            Text("\(audio.preset.title) · \(audio.preset.rawValue) Hz").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                    TimelineView(.animation(minimumInterval: 1 / 24, paused: reduceMotion || audio.deadline == nil)) { tick in
                        Canvas { context, size in
                            let time = reduceMotion || audio.deadline == nil ? 0 : tick.date.timeIntervalSinceReferenceDate
                            for i in 0..<21 {
                                let x = Double(i) * 3.6
                                let amplitude = abs(sin(Double(i) * 0.47 + time * 3))
                                let h = 3 + 29 * amplitude * sin(Double(i) * .pi / 20)
                                let rect = CGRect(x: x, y: (size.height - h) / 2, width: 2, height: h)
                                context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(.indigo.opacity(0.7)))
                            }
                        }
                    }.frame(width: 76, height: 36).accessibilityHidden(true)
                }
                Label("戴上立体声耳机，从低音量开始试听。", systemImage: "headphones")
                    .font(.caption).foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120))], spacing: 8) {
                    ForEach(BeatPreset.allCases, id: \.self) { item in
                        let selected = item == audio.preset
                        Button { audio.preset = item } label: {
                            VStack(spacing: 4) {
                                Text(item.title).font(.subheadline.bold())
                                Text("\(item.rawValue) Hz").font(.caption.monospacedDigit())
                                Text(item.summary).font(.caption)
                            }.frame(maxWidth: .infinity).padding(.vertical, 9)
                            .foregroundStyle(selected ? Color.white : Color.indigo)
                            .background(selected ? Color.indigo : Color.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 13))
                        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }.disabled(audio.deadline != nil)
                Text("左耳 \(audio.preset.left) Hz    ·    右耳 \(audio.preset.right) Hz")
                    .font(.subheadline.monospacedDigit())
                Picker("定时停止", selection: $audio.minutes) {
                    ForEach([5, 15, 30], id: \.self) { Text("\($0) 分钟").tag($0) }
                }.pickerStyle(.segmented).disabled(audio.deadline != nil)
                Slider(value: $audio.volume, in: 0...1) { Text("节拍音量") }
                    minimumValueLabel: { Image(systemName: "speaker.fill") }
                    maximumValueLabel: { Image(systemName: "speaker.wave.3.fill") }
                    .onChange(of: audio.volume) { _, _ in audio.adjust() }
                if !enabled { Text("请先开启道具声音").font(.caption) }
                if let message = audio.error { Text(message).font(.caption) }
                Button(audio.deadline == nil ? "播放双耳节拍" : "停止播放",
                       systemImage: audio.deadline == nil ? "play.fill" : "stop.fill") {
                    if audio.deadline == nil { audio.start() } else { audio.stop() }
                }.buttonStyle(.borderedProminent).tint(TeaTheme.fill).disabled(!enabled)
            }.tint(.indigo)
        }
    }
}

// Keep the running beat and its interruption handlers alive across prop selections.
struct BeatLifecycle: ViewModifier {
    @ObservedObject var audio: BeatPlayer
    let enabled: Bool
    @Environment(\.scenePhase) private var scene

    func body(content: Content) -> some View {
        content
            .onChange(of: enabled) { _, on in if !on { audio.stop() } }
            .onChange(of: scene) { _, phase in if phase != .active { audio.stop() } }
            .onDisappear { audio.stop() }
#if os(iOS)
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in audio.stop() }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { note in
                if note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { audio.stop() }
            }
#endif
    }
}
