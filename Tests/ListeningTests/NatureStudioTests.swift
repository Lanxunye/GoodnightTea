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

@Test func studioBeatHasExactStereoFrequencies() throws {
    for preset in BeatPreset.allCases {
        let pcm = try StudioMix.beatBuffer(preset)
        let channels = try #require(pcm.floatChannelData)
        for (index, frequency) in [preset.left, preset.right].enumerated() {
            let x = channels[index]
            let crossings = (1..<Int(pcm.frameLength)).filter { x[$0-1] <= 0 && x[$0] > 0 }
            #expect(crossings.count == frequency)
        }
    }
}

@Test func studioRecordsRepeatVoicesAndStereoBeat() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).m4a")
    defer { try? FileManager.default.removeItem(at: url) }
    let mix = try StudioMix(url: url, kind: .pink, tone: .silver, nature: .rain, flame: .fire)
    mix.engine.mainMixerNode.outputVolume = 0
    mix.levels(noise: 0, candle: 0)
    try mix.start()
    mix.selectBeat(.theta, volume: 0.3)
    try await Task.sleep(for: .milliseconds(1200))
    mix.selectBeat(nil, volume: 0)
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
    for (index, hz) in [177, 183].enumerated() {
        func magnitude(_ frequency: Int) -> Double {
            var re = 0.0, im = 0.0
            for j in 0..<22050 {
                let angle = Double(j * frequency) * 2 * .pi / 44100
                let value = Double(ch[index][j + 12000])
                re += value * cos(angle)
                im += value * sin(angle)
            }
            return hypot(re, im)
        }
        #expect(magnitude(hz) > 4 * magnitude(360 - hz))
    }
    #expect((78000..<92000).contains { abs(ch[0][$0]) > 0.0001 })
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
