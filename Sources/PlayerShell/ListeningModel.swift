import Foundation
import SwiftUI
import TeaAudioCore
import TeaLibrary
import FeaturePlayback

@MainActor
package final class ListeningModel: ObservableObject {
    private static let key = "GoodnightTea.listening.v1"
    package let library: AudioLibrary
    private let player: LocalAudioPlayer
    private let defaults: UserDefaults
    @Published private(set) var queue: ListeningQueue
    @Published private(set) var session: PlaybackSession?
    @Published private(set) var deadline: Date?
    @Published private(set) var stopAtEnd = false
    @Published private(set) var importing = false
    @Published private(set) var loading = true
    @Published var message: String?
    private var observer: Task<Void, Never>?
    private var commands: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var refreshID = UUID()
    private var lastSequence: UInt64 = 0
    private var handledCompletion: UUID?
    private var resumePosition: Int64 = 0
    private var currentID: UUID? { queue.preferences.selectedID }
    var playing: Bool { session?.state == .playing }
    var duration: Int64 { session?.clock.duration?.rawValue ?? queue.current?.asset.metadata.duration.rawValue ?? 0 }
    var position: Int64 { session?.clock.position.rawValue ?? resumePosition }
    var rate: Double { queue.preferences.rate }

    package init(library: AudioLibrary, player: LocalAudioPlayer = LocalAudioPlayer(), defaults: UserDefaults = .standard) {
        self.library = library
        self.player = player
        self.defaults = defaults
        let saved = defaults.data(forKey: Self.key).flatMap {
            try? JSONDecoder().decode(ListeningQueue.Preferences.self, from: $0)
        }
        queue = .init(preferences: saved ?? .init())
    }

    private func persist() {
        defaults.set(try? JSONEncoder().encode(queue.preferences), forKey: Self.key)
    }

    // Commands are serialized across preparation, fades, and natural completion.
    private func submit(_ work: @escaping @MainActor (ListeningModel) async throws -> Void) {
        let prior = commands
        commands = Task { [weak self] in
            await prior?.value
            guard let self else { return }
            do { try await work(self) }
            catch is CancellationError { }
            catch { self.message = "无法播放这条音声，请检查文件或重新导入。" }
        }
    }

    func settle() async { await commands?.value }

    func resetPreferences() {
        refreshID = UUID()
        queue = .init()
        resumePosition = 0
        message = nil
        defaults.removeObject(forKey: Self.key)
        for key in ["mode", "start", "end"] {
            defaults.removeObject(forKey: "GoodnightTea.listening.appearance.\(key)")
        }
    }

    package func reload() async {
        let token = UUID()
        refreshID = token
        defer { if refreshID == token { loading = false } }
        let order = queue.order
        do {
            let items = try await library.items(sort: order.sort, ascending: order.ascending)
            guard token == refreshID, queue.order == order else { return }
            let old = currentID
            queue.replace(with: items)
            if old != currentID {
                resumePosition = 0
                if session != nil { await releasePlayback() }
            }
            persist()
        } catch { message = "无法读取本机资料库。" }
    }

    func setOrder(_ order: TrackOrder) {
        queue.setOrder(order)
        persist()
        Task { await reload() }
    }
    func move(from offsets: IndexSet, to destination: Int) {
        queue.move(from: offsets, to: destination)
        persist()
    }
    func setMode(_ mode: ListeningMode) { queue.setMode(mode); persist() }
    func setRate(_ value: Double) {
        guard LocalAudioPlayer.supportedRates.contains(value) else { return }
        queue.setRate(value)
        persist()
        submit { model in
            if let id = model.session?.id {
                model.session = try await model.player.setRate(sessionID: id, rate: value)
            }
        }
    }

    func importFiles(_ urls: [URL]) async {
        guard !importing, !urls.isEmpty else { return }
        importing = true
        defer { importing = false }
        var failed = 0, duplicates = 0
        var first: UUID?
        for url in urls {
            do {
                switch try await library.importFile(at: url) {
                case .imported(let item): first = first ?? item.id
                case .duplicate(let id): duplicates += 1; first = first ?? id
                }
            } catch { failed += 1 }
        }
        let wasEmpty = queue.tracks.isEmpty
        await reload()
        if wasEmpty, let first { queue.select(first); persist() }
        if failed + duplicates > 0 {
            message = "新增 \(urls.count - failed - duplicates) 条，重复 \(duplicates) 条，导入失败 \(failed) 条。"
        }
    }

    package func playLibraryItem(_ id: UUID) {
        submit { model in
            if !model.queue.tracks.contains(where: { $0.id == id }) { await model.reload() }
            guard model.queue.tracks.contains(where: { $0.id == id }) else {
                model.message = "这条音声已不可用。"; return
            }
            model.queue.select(id)
            try await model.startCurrent()
        }
    }

    func toggle() {
        submit { model in
            if let session = model.session {
                switch session.state {
                case .playing: model.session = try await model.player.pause(sessionID: session.id)
                case .paused, .stopped:
                    model.session = try await model.player.play(sessionID: session.id)
                case .interrupted: model.message = "音频已中断，请在通话或其他音频结束后重试。"
                default: try await model.startCurrent()
                }
            } else { try await model.startCurrent(at: model.resumePosition) }
        }
    }

    func skip(previous: Bool) {
        submit { model in
            guard model.queue.advance(previous: previous) != nil else { return }
            try await model.startCurrent()
        }
    }
    func seek(_ value: Double) {
        guard value.isFinite else { return }
        let target = Int64(min(Double(duration), max(0, value)))
        let selected = currentID
        submit { model in
            guard selected == model.currentID else { return }
            if let id = model.session?.id {
                model.session = try await model.player.seek(sessionID: id, to: .init(rawValue: target))
            } else { model.resumePosition = target; model.objectWillChange.send() }
        }
    }

    private func startCurrent(at position: Int64 = 0) async throws {
        guard let item = queue.current else { return }
        observer?.cancel()
        session = nil
        resumePosition = 0
        persist()
        await player.setSkipHandler { [weak self] previous in await self?.skip(previous: previous) }
        do {
            let prepared = try await player.prepare(asset: item.asset)
            let id = prepared.id
            _ = try await player.setRate(sessionID: id, rate: rate)
            if position > 0 && position < (prepared.clock.duration?.rawValue ?? 0) {
                _ = try await player.seek(sessionID: id, to: .init(rawValue: position))
            }
            if let deadline, deadline <= Date() { await finishTimer(); return }
            session = prepared
            let updates = await player.updates(sessionID: id)
            observer = Task { [weak self] in
                for await update in updates {
                    guard !Task.isCancelled, let self, self.session?.id == id else { return }
                    self.receive(update)
                }
            }
            session = try await player.play(sessionID: id)
        } catch {
            observer?.cancel()
            session = nil
            await player.unload()
            throw error
        }
    }

    private func receive(_ update: PlaybackUpdate) {
        guard update.sequence > lastSequence else { return }
        lastSequence = update.sequence
        session = update.session
        if update.session.clock.rate != rate, LocalAudioPlayer.supportedRates.contains(update.session.clock.rate) {
            queue.setRate(update.session.clock.rate)
            persist()
        }
        switch update.session.state {
        case .completed:
            let id = update.session.id
            // Foreground reconciliation and remote rate changes can republish a completed session.
            guard handledCompletion != id else { return }
            handledCompletion = id
            submit { model in
                guard model.session?.id == id, model.session?.state == .completed else { return }
                if model.stopAtEnd || (model.deadline.map { $0 <= Date() } ?? false) {
                    model.cancelTimer()
                    return
                }
                guard model.queue.advance(automatic: true) != nil else { model.cancelTimer(); return }
                try await model.startCurrent()
            }
        case .failed: message = "播放中断，请检查音频文件。"
        default: break
        }
    }

    func cancelTimer() {
        timer?.cancel()
        timer = nil
        deadline = nil
        stopAtEnd = false
    }
    func setTimer(minutes: Int) {
        cancelTimer()
        if minutes == -1 { stopAtEnd = true; return }
        guard (1...720).contains(minutes) else { return }
        let end = Date().addingTimeInterval(Double(minutes * 60))
        deadline = end
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(minutes * 60)) } catch { return }
            self?.submit { model in
                guard model.deadline == end else { return }
                await model.finishTimer()
            }
        }
    }
    private func finishTimer() async {
        cancelTimer()
        if let session, session.state == .playing {
            handledCompletion = session.id
            self.session = try? await player.pause(sessionID: session.id)
            if self.session?.state == .paused { handledCompletion = nil }
        }
    }

    package func releasePlayback() async {
        submit { model in
            model.cancelTimer()
            model.observer?.cancel()
            model.observer = nil
            if model.session?.assetID == model.currentID { model.resumePosition = model.position }
            model.session = nil
            await model.player.unload()
        }
        await settle()
    }
}
