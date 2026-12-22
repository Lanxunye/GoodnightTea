import AVFoundation
import FeatureProps
import FeatureWhiteNoise
import Foundation
import Testing
@testable import PlayerShell

@Test func bundledNatureTracksDecodeAndRestoreWithoutAbsolutePaths() throws {
    for sound in NatureSound.allCases {
        let source = WhiteNoiseSource.nature(sound)
        let data = try JSONEncoder().encode(source)
        #expect(!String(decoding: data, as: UTF8.self).contains("file:"))
        #expect(try JSONDecoder().decode(WhiteNoiseSource.self, from: data) == source)
        let file = try AVAudioFile(forReading: #require(sound.fileURL))
        #expect(file.processingFormat.channelCount == 2)
        #expect(file.length > 441000)
        let pcm = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 44100))
        try file.read(into: pcm)
        let channel = try #require(pcm.floatChannelData?[0])
        #expect((0..<Int(pcm.frameLength)).contains { abs(channel[$0]) > 0.0001 })
    }
}

@Test func studioRecordsRepeatVoicesAndNaturalAudio() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).m4a")
    defer { try? FileManager.default.removeItem(at: url) }
    let mix = try StudioMix(url: url, tone: .silver, nature: .rain, flame: .fire)
    mix.engine.mainMixerNode.outputVolume = 0
    mix.levels(noise: 0, candle: 0)
    try mix.start()
    try await Task.sleep(for: .milliseconds(1200))
    mix.repeatEffect(isBell: true, enabled: true)
    mix.repeatEffect(isBell: false, enabled: true)
    try await Task.sleep(for: .milliseconds(350))
    mix.selectEffects(.natural, .rub)
    mix.repeatEffect(isBell: true, enabled: false)
    try await Task.sleep(for: .milliseconds(800))
    mix.repeatEffect(isBell: false, enabled: false)
    mix.selectEffects(.brass, .knead)
    mix.accent(isBell: true)
    mix.accent(isBell: true)
    mix.levels(noise: 0.2, candle: 0.1)
    try await Task.sleep(for: .milliseconds(450))
    try mix.stop()
    let file = try AVAudioFile(forReading: url)
    let pcm = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
    try file.read(into: pcm)
    try #require(pcm.frameLength > 95000)
    try #require(pcm.format.channelCount == 2)
    let ch = try #require(pcm.floatChannelData)
    for index in 0..<2 {
        #expect((0..<Int(pcm.frameLength)).contains { abs(ch[index][$0]) > 0.0001 })
    }
}

@Test func recordedPropsMatchStudioChannels() throws {
    for sound in GelSound.allCases {
        let file = try AVAudioFile(forReading: #require(sound.url))
        #expect(file.processingFormat.channelCount == 2)
        #expect(file.processingFormat.sampleRate == 44100)
        #expect(file.length > 44100)
    }
    for sound in CandleSound.allCases {
        let file = try AVAudioFile(forReading: #require(sound.url))
        #expect(file.length >= 29 * Int64(file.processingFormat.sampleRate))
    }
}
