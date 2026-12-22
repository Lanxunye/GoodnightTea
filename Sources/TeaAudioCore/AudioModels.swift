import Foundation

public struct AudioAsset: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public var location: URL
    public var metadata: AudioMetadata
    public init(id: UUID = UUID(), location: URL, metadata: AudioMetadata) {
        self.id = id; self.location = location; self.metadata = metadata
    }
}

public struct AudioMetadata: Codable, Sendable, Hashable {
    public var title: String
    public var artist: String?
    public var duration: Milliseconds
    public var sampleRateHz: Double?
    public var channelCount: Int?
    public var fileFormat: String?
    public var fileSizeBytes: Int64?
    public init(title: String, artist: String? = nil, duration: Milliseconds, sampleRateHz: Double? = nil,
                channelCount: Int? = nil, fileFormat: String? = nil, fileSizeBytes: Int64? = nil) {
        self.title = title; self.artist = artist; self.duration = duration
        self.sampleRateHz = sampleRateHz; self.channelCount = channelCount
        self.fileFormat = fileFormat; self.fileSizeBytes = fileSizeBytes
    }
}

public struct AudioQualityReport: Codable, Sendable, Equatable {
    public var assetID: UUID
    public var sampleRateHz: Double?
    public var channelCount: Int?
    public var encodingFormat: String?
    public var bitDepth: Int?
    public var averageLoudnessDBFS: Double?
    public var integratedLoudnessLUFS: Double?
    public var peakDBFS: Double?
    public var clippingDetected: Bool
    public var clippingRatio: Double?
    public var silenceRatio: Double?
    public var noiseFloorDBFS: Double?
    public var verdict: AudioQualityVerdict?
    public var notes: [String]
    public init(assetID: UUID, sampleRateHz: Double? = nil, channelCount: Int? = nil,
                encodingFormat: String? = nil, bitDepth: Int? = nil,
                averageLoudnessDBFS: Double? = nil, integratedLoudnessLUFS: Double? = nil,
                peakDBFS: Double? = nil, clippingDetected: Bool = false,
                clippingRatio: Double? = nil, silenceRatio: Double? = nil,
                noiseFloorDBFS: Double? = nil, verdict: AudioQualityVerdict? = nil,
                notes: [String] = []) {
        self.assetID = assetID; self.integratedLoudnessLUFS = integratedLoudnessLUFS
        self.sampleRateHz = sampleRateHz; self.channelCount = channelCount
        self.encodingFormat = encodingFormat; self.bitDepth = bitDepth
        self.averageLoudnessDBFS = averageLoudnessDBFS
        self.peakDBFS = peakDBFS; self.clippingDetected = clippingDetected
        self.clippingRatio = clippingRatio; self.silenceRatio = silenceRatio
        self.noiseFloorDBFS = noiseFloorDBFS; self.verdict = verdict; self.notes = notes
    }
}

public enum AudioQualityVerdict: String, Codable, Sendable, Equatable {
    case noProcessingNeeded, enhancementRecommended
}
