import AVFoundation
import Foundation
import Testing
import TeaAudioCore
import TeaLibrary
import FeaturePlayback
@testable import PlayerShell

private func track(_ name: String, missing: Bool = false) -> AudioLibraryItem {
    .init(asset: .init(location: URL(fileURLWithPath: "/tmp/\(name).wav"),
                       metadata: .init(title: name, duration: 500)),
          contentHash: name, fileState: missing ? .missing : .available)
}

@Test func automaticAndExplicitAdvanceHaveDifferentBoundaries() {
    let a = track("A"), b = track("B")
    var queue = ListeningQueue()
    #expect(queue.advance() == nil)
    queue.replace(with: [a, track("missing", missing: true), b])
    #expect(queue.advance(automatic: true)?.id == b.id)
    #expect(queue.advance(automatic: true) == nil)
    #expect(queue.current?.id == b.id)
    queue.setMode(.repeatAll)
    #expect(queue.advance(automatic: true)?.id == a.id)
    queue.setMode(.repeatOne)
    #expect(queue.advance(automatic: true)?.id == a.id)
    #expect(queue.advance()?.id == b.id)
    queue.setMode(.once)
    #expect(queue.advance(automatic: true) == nil)
    #expect(queue.advance(previous: true)?.id == a.id)
    queue.replace(with: [b])
    #expect(queue.current?.id == b.id)
    queue.replace(with: [])
    #expect(queue.current == nil)
}

@Test func shuffleVisitsEveryTrackBeforeRepeatingAndCanGoBack() throws {
    let tracks = (1...15).map { track(String($0)) }
    var queue = ListeningQueue()
    queue.replace(with: tracks)
    queue.setMode(.shuffle)
    var seen = [try #require(queue.current?.id)]
    for _ in 1..<tracks.count { seen.append(try #require(queue.advance(automatic: true)?.id)) }
    #expect(Set(seen) == Set(tracks.map(\.id)))
    #expect(queue.advance(previous: true)?.id == seen[seen.count - 2])
    #expect(queue.advance()?.id == seen.last)
    #expect(queue.advance()?.id != seen.last)
}

@Test func customOrderSurvivesReloadAndResortingKeepsTheSelection() throws {
    let a = track("A"), b = track("B"), c = track("C"), d = track("D")
    var queue = ListeningQueue()
    queue.replace(with: [a,b,c])
    queue.select(b.id)
    queue.move(from: IndexSet(integer: 2), to: 0)
    #expect(queue.tracks.map(\.id) == [c.id,a.id,b.id])
    let saved = try JSONEncoder().encode(queue.preferences)
    var restored = ListeningQueue(preferences: try JSONDecoder().decode(ListeningQueue.Preferences.self, from: saved))
    restored.replace(with: [d,b,c])
    #expect(restored.tracks.map(\.id) == [c.id,b.id,d.id])
    #expect(restored.current?.id == b.id)
    restored.setOrder(.title)
    restored.replace(with: [b,c,d])
    #expect(restored.current?.id == b.id)
    #expect(restored.advance(automatic: true)?.id == c.id)
}

private func makeAudio(_ url: URL, frames: UInt32) throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
    buffer.frameLength = frames
    buffer.floatChannelData?[0].initialize(repeating: 0, count: Int(frames))
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    try file.write(from: buffer)
}

@MainActor
@Test func realFileCompletionAdvancesOnlyOnceAndSleepAtEndBeatsRepeat() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let suite = "listening.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    let library = AudioLibrary(rootDirectory: root.appendingPathComponent("Library"))
    for (name, frames) in [("A", 8_000), ("B", 16_000)] {
        let url = root.appendingPathComponent(name + ".wav")
        try makeAudio(url, frames: UInt32(frames))
        _ = try await library.importFile(at: url)
    }
    let model = ListeningModel(library: library, player: LocalAudioPlayer(fade: .disabled), defaults: defaults)
    await model.reload()
    let first = try #require(model.queue.current)
    let second = try #require(model.queue.tracks.last)
    model.setTimer(minutes: 15)
    let deadline = model.deadline
    model.toggle()
    await model.settle()
    for _ in 0..<120 {
        if model.session?.assetID == second.id && model.playing { break }
        try await Task.sleep(for: .milliseconds(25))
    }
    #expect(model.session?.assetID == second.id)
    #expect(model.playing)
    #expect(model.deadline == deadline)
    model.setMode(.repeatAll)
    model.setTimer(minutes: -1)
    for _ in 0..<100 {
        if model.session?.state == .completed && !model.stopAtEnd { break }
        try await Task.sleep(for: .milliseconds(25))
    }
    #expect(model.session?.state == .completed)
    #expect(model.queue.current?.id == second.id)
    #expect(!model.stopAtEnd)
    model.toggle()
    await model.settle()
    #expect(model.playing)
    model.skip(previous: true)
    await model.settle()
    #expect(model.session?.assetID == first.id)
    await model.releasePlayback()
    #expect(model.session == nil)
    let restored = ListeningModel(library: library, defaults: defaults)
    await restored.reload()
    #expect(restored.queue.mode == .repeatAll)
    #expect(restored.queue.current?.id == first.id)
    #expect(!restored.playing)
}

@Test func customBellTimeValidatesFieldsAndRestoresSavedSeconds() {
    for value in [1, 5, 300, 301, 3723, 86399, 86400] {
        #expect(BellTimeInput(value).total == value)
    }
    var time = BellTimeInput(0)
    #expect(time.total == nil)
    time.hours = "24"
    time.seconds = "1"
    #expect(time.total == nil)
    time.hours = ""
    time.minutes = "60"
    #expect(time.total == nil)
    time.minutes = "12"
    #expect(time.total == 721)
    time.seconds = "-1"
    #expect(time.total == nil)
}
