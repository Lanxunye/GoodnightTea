import Foundation

public enum BeatPreset: Int, CaseIterable, Sendable {
    case delta = 2, theta = 6, alpha = 10, beta = 16

    public var title: String {
        switch self {
        case .delta: "δ  德尔塔"
        case .theta: "θ  西塔"
        case .alpha: "α  阿尔法"
        case .beta: "β  贝塔"
        }
    }
    public var summary: String {
        switch self {
        case .delta: "低缓节拍伴眠"
        case .theta: "轻柔节拍静心"
        case .alpha: "舒缓节拍放松"
        case .beta: "明快节拍专注"
        }
    }
    public var left: Int { 180 - rawValue / 2 }
    public var right: Int { left + rawValue }

    // Integer cycles per second keep phase continuous at the loop boundary.
    public var audio: Data {
        PropTones.wave(seconds: 1) { t in
            (0.24 * sin(2 * .pi * Double(left) * t),
             0.24 * sin(2 * .pi * Double(right) * t))
        }
    }
}

enum PropTones {
    static let rate = 44100
    static let bell: Data = {
        let modes: [(Double, Double, Double)] = [
            (1240, 0.29, 3.6), (1244, 0.13, 4.2), (2508, 0.15, 6),
            (3351, 0.09, 9), (5170, 0.06, 18), (7240, 0.05, 64)
        ]
        return wave(seconds: 2) { t in
            var sample = 0.0
            for (hz, gain, decay) in modes {
                sample += gain * exp(-decay * t) * sin(2 * .pi * hz * t)
            }
            sample *= min(1, t * 600, (2 - t) * 40)
            return (sample, sample)
        }
    }()

    // Stereo PCM16 WAV, interleaved little-endian.
    static func wave(seconds: Int, frame: (Double) -> (Double, Double)) -> Data {
        let frames = seconds * rate
        var data = Data("RIFF".utf8)
        func word(_ value: Int) {
            var n = UInt32(value).littleEndian
            withUnsafeBytes(of: &n) { data.append(contentsOf: $0) }
        }
        word(36 + frames * 4)
        data.append(contentsOf: "WAVEfmt ".utf8)
        word(16)
        word(1 | (2 << 16))
        word(rate)
        word(rate * 4)
        word(4 | (16 << 16))
        data.append(contentsOf: "data".utf8)
        word(frames * 4)
        var pcm = [Int16]()
        pcm.reserveCapacity(frames * 2)
        for i in 0..<frames {
            let (l, r) = frame(Double(i) / Double(rate))
            pcm.append(Int16(l * 32767).littleEndian)
            pcm.append(Int16(r * 32767).littleEndian)
        }
        pcm.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }
}

package enum CandleSound: String, CaseIterable, Sendable {
    case soft = "CandleCrackleLoop", fire = "CandleCrackleLong"
    package var title: String { self == .soft ? "烛火一" : "烛火二" }
    package var url: URL? { Bundle.module.url(forResource: rawValue, withExtension: "mp3") }
}

package enum GelSound: String, CaseIterable, Sendable {
    case organic = "GelOrganic", knead = "GelGelKnead", rub = "GelWetRub"
    package var title: String {
        switch self {
        case .organic: "咕叽"
        case .knead: "揉捏"
        case .rub: "湿润摩擦"
        }
    }
    package var url: URL? { Bundle.module.url(forResource: rawValue, withExtension: "wav") }
}
