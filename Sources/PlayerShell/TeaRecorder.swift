import SwiftUI
import AVFoundation
import FeatureProps
import FeaturePlayback
import FeatureWhiteNoise
import TeaAudioCore
import TeaLibrary

private func prepareMix(_ url: URL, source: WhiteNoiseSource, tone: BellTone, flame: CandleSound) async throws -> sending StudioMix {
    switch source {
    case .procedural(let kind): return try StudioMix(url: url, kind: kind, tone: tone, flame: flame)
    case .nature(let nature): return try StudioMix(url: url, kind: .pink, tone: tone, nature: nature, flame: flame)
    case .environment: throw StudioError.sample
    }
}

@MainActor final class TeaRecorder: ObservableObject {
    enum State { case idle, busy, recording, ready, preview }
    @Published private(set) var state = State.idle
    @Published var microphone = false
    @Published var source = WhiteNoiseSource.procedural(.pink)
    @Published var flame = CandleSound.soft
    @Published var tone = BellTone.brass { didSet { mix?.selectEffects(tone, texture) } }
    @Published var texture = GelSound.organic { didSet { mix?.selectEffects(tone, texture) } }
    @Published var beat: BeatPreset? { didSet { applyBeat() } }
    @Published var beatVolume = 0.12 { didSet { applyBeat() } }
    lazy var bellTimer = StudioEffectTimer { [weak self] enabled in
        self?.mix?.repeatEffect(isBell: true, enabled: enabled)
    }
    lazy var gelTimer = StudioEffectTimer { [weak self] enabled in
        self?.mix?.repeatEffect(isBell: false, enabled: enabled)
    }
    @Published var noise = 0.18 { didSet { applyLevels() } }
    @Published var candle = 0.0 { didSet { applyLevels() } }
    @Published var title = ""
    @Published var message: String?
    @Published var seconds = 0.0
    @Published var previewPosition = 0.0
    private let session = PlaybackAudioSessionController.shared
    private var mix: StudioMix?
    private var mic: AVAudioRecorder?
    private var preview: AVAudioPlayer?
    private var began: TimeInterval = 0
    private var interrupted = false
    private var file: URL?
    var hasDraft: Bool { state == .ready || state == .preview }
    private func applyLevels() { mix?.levels(noise: noise, candle: candle) }
    private func applyBeat() { mix?.selectBeat(beat, volume: beatVolume) }

    func trigger(bell: Bool) { mix?.accent(isBell: bell) }

    func start(prepare: () async -> Void) async {
        guard state == .idle else { return }
        state = .busy
        interrupted = false
        message = nil
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("TeaTake-\(UUID()).m4a")
        let client: AudioSessionClient = microphone ? .studioMicrophone : .studioMix
        var acquired = false
        do {
            #if os(iOS)
            if microphone {
                guard await AVAudioApplication.requestRecordPermission() else { throw StudioError.permission }
            }
            #endif
            guard !interrupted else { throw CancellationError() }
            await prepare()
            try await session.acquire(for: client)
            acquired = true
            guard !interrupted else { throw CancellationError() }
            if microphone {
                let recorder = try AVAudioRecorder(url: url, settings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100.0,
                    AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96000
                ])
                mic = recorder
                guard recorder.record() else { throw StudioError.start }
            } else {
                mix = try await prepareMix(url, source: source, tone: tone, flame: flame)
                guard !interrupted else { throw CancellationError() }
                applyLevels()
                try mix?.start()
                mix?.selectEffects(tone, texture)
                applyBeat()
            }
            try ProtectedStorage.secure(url, level: .afterFirstUnlock)
            file = url
            began = ProcessInfo.processInfo.systemUptime
            seconds = 0
            state = .recording
        } catch {
            mic?.stop()
            mic = nil
            try? mix?.stop()
            mix = nil
            if acquired { await session.release(for: client) }
            try? FileManager.default.removeItem(at: url)
            message = (error as? StudioError) == .permission
                ? "未获麦克风权限。可在系统设置中允许，或切换为茶间内录。"
                : "未能开始录音，请检查音频设备和可用空间。"
            state = .idle
        }
    }

    func tick() async {
        if state == .recording {
            seconds = max(0, ProcessInfo.processInfo.systemUptime - began)
            if mix?.failed == true || mic?.isRecording == false || mix?.engine.isRunning == false {
                await stop()
            }
        } else if state == .preview {
            previewPosition = preview?.currentTime ?? 0
            if preview?.isPlaying != true { await stop() }
        }
    }

    func interrupt() async {
        interrupted = true
        await stop()
    }

    func stop() async {
        if state == .preview {
            state = .busy
            preview?.stop()
            preview = nil
            await session.release(for: .studioPreview)
            state = .ready
            return
        }
        guard state == .recording, let url = file else { return }
        state = .busy
        mic?.stop()
        mic = nil
        bellTimer.stop()
        gelTimer.stop()
        let result = Result { try mix?.stop() }
        mix = nil
        await session.release(for: microphone ? .studioMicrophone : .studioMix)
        do {
            _ = try result.get()
            let audio = try AVAudioFile(forReading: url)
            guard audio.length > 0 else { throw StudioError.empty }
            seconds = Double(audio.length) / audio.processingFormat.sampleRate
            if title.isEmpty {
                let date = Date().formatted(.dateTime.month().day().hour().minute())
                title = (microphone ? "环境录音 " : "茶间声轨 ") + date
            }
            state = .ready
        } catch {
            removeDraft()
            message = (error as? StudioError) == .empty ? "没有录到声音，请调高底声或在录制时轻点音效。" : "录音写入失败，请检查剩余空间。"
            state = .idle
        }
    }

    func listen() async {
        guard state == .ready, let file else { return }
        state = .busy
        interrupted = false
        do {
            try await session.acquire(for: .studioPreview)
            let player = try AVAudioPlayer(contentsOf: file)
            guard !interrupted, player.play() else { throw StudioError.start }
            previewPosition = 0
            preview = player
            state = .preview
        } catch {
            await session.release(for: .studioPreview)
            message = "暂时无法试听，请检查音频输出。"
            state = .ready
        }
    }

    private func removeDraft() {
        if let file { try? FileManager.default.removeItem(at: file) }
        file = nil
        seconds = 0
    }

    func discard() async {
        await stop()
        guard state == .ready else { return }
        removeDraft()
        message = nil
        state = .idle
    }

    func save(to library: AudioLibrary) async -> Bool {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard state == .ready, let file, !name.isEmpty else { return false }
        state = .busy
        do {
            let result = try await library.importFile(at: file, recordingTitle: name)
            if case .duplicate = result {
                state = .ready
                message = "资料库中已有相同录音，未重复保存。"
                return false
            }
            removeDraft()
            state = .idle
            return true
        } catch {
            message = "保存失败，录音仍在。请检查可用空间后重试。"
            state = .ready
            return false
        }
    }
}
