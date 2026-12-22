import AVFoundation
import Foundation
import Testing
import TeaLibrary
import FeaturePlayback
@testable import PlayerShell

@Test func teaStudioCapturesOnlyItsBusAndBindsArtwork() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("take.m4a")
    let mix = try StudioMix(url: url, kind: .white, tone: .brass)
    mix.engine.mainMixerNode.outputVolume = 0
    mix.levels(noise: 0.2, candle: 0)
    try mix.start()
    try await Task.sleep(for: .milliseconds(450))
    mix.levels(noise: 0, candle: 0.3)
    try await Task.sleep(for: .milliseconds(450))
    mix.accent(isBell: true)
    mix.accent(isBell: false)
    try await Task.sleep(for: .milliseconds(650))
    try mix.stop()
    let audio = try AVAudioFile(forReading: url)
    #expect(audio.length > 44100)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length)))
    try audio.read(into: buffer)
    let data = try #require(buffer.floatChannelData?[0])
    let pcm = UnsafeBufferPointer(start: data, count: Int(buffer.frameLength))
    #expect(pcm.prefix(15000).contains { abs($0) > 0.001 })
    #expect(pcm.dropFirst(24000).prefix(10000).contains { abs($0) > 0.00001 })
    #expect(pcm.suffix(16000).contains { abs($0) > 0.001 })
    let library = AudioLibrary(rootDirectory: root.appendingPathComponent("Library"))
    guard case .imported(let item) = try await library.importFile(at: url, recordingTitle: "  深夜小雨  ")
    else { Issue.record("未保存录音"); return }
    #expect(item.asset.metadata.title == "深夜小雨")
    #expect(item.asset.metadata.artist == "茶间录音")
    #expect(try await library.importFile(at: url) == .duplicate(existingID: item.id))
    let edits = AudioLibraryEdits(title: "深夜小雨")
    let image = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
    let photo = root.appendingPathComponent("photo.png")
    try image.write(to: photo)
    _ = try await library.setArtwork(id: item.id, source: photo)
    let artwork = try #require(try await library.artworkURL(id: item.id))
    let jpeg = try Data(contentsOf: artwork)
    #expect(jpeg.starts(with: [0xff, 0xd8]))
    _ = try await library.edit(id: item.id, edits: edits, cover: .replace(jpeg))
    #expect(!FileManager.default.fileExists(atPath: artwork.path))
    let reopened = AudioLibrary(rootDirectory: root.appendingPathComponent("Library"))
    let current = try #require(try await reopened.artworkURL(id: item.id))
    #expect(try AVAudioFile(forReading: item.asset.location).length == audio.length)
    try await reopened.deleteItem(id: item.id)
    #expect(!FileManager.default.fileExists(atPath: current.path))
    #expect(!FileManager.default.fileExists(atPath: item.asset.location.path))
    #expect(FileManager.default.fileExists(atPath: url.path))
}

@Test func teaStudioRejectsSilentMix() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).m4a")
    defer { try? FileManager.default.removeItem(at: url) }
    let writer = try TrackWriter(url: url)
    #expect(throws: StudioError.empty) { try writer.finish() }
}
