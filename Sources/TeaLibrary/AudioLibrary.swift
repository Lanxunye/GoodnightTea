import AVFoundation
import TeaAudioCore
import CryptoKit
import Foundation
import UniformTypeIdentifiers

public enum AudioLibraryFileState: String, Codable, Sendable, Equatable {
    case available, missing
}

public struct AudioLibraryItem: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var asset: AudioAsset
    public var summary: String
    public var tags: [String]
    public var artworkFileName: String?
    public var isFavorite: Bool
    public let contentHash: String
    public let importedAt: Date
    public var updatedAt: Date
    public var fileState: AudioLibraryFileState

    public init(id: UUID? = nil, asset: AudioAsset, summary: String = "", tags: [String] = [],
                artworkFileName: String? = nil, isFavorite: Bool = false, contentHash: String,
                importedAt: Date = Date(), updatedAt: Date = Date(),
                fileState: AudioLibraryFileState = .available) {
        self.id = id ?? asset.id; self.asset = asset; self.summary = summary
        self.tags = tags; self.artworkFileName = artworkFileName; self.isFavorite = isFavorite
        self.contentHash = contentHash; self.importedAt = importedAt; self.updatedAt = updatedAt
        self.fileState = fileState
    }
}

public struct AudioLibraryEdits: Sendable, Equatable {
    public var title: String
    public var artist: String?
    public var summary: String
    public var tags: [String]
    public var isFavorite: Bool

    public init(title: String, artist: String? = nil, summary: String = "",
                tags: [String] = [], isFavorite: Bool = false) {
        self.title = title; self.artist = artist; self.summary = summary
        self.tags = tags; self.isFavorite = isFavorite
    }
}

public enum AudioLibraryImportResult: Sendable, Equatable {
    case imported(AudioLibraryItem)
    case duplicate(existingID: UUID)
}

public enum AudioLibraryFilter: Sendable, Equatable {
    case all, favorites, missing, tag(String)
}

public enum AudioLibrarySort: String, CaseIterable, Codable, Sendable {
    case title, importedAt, duration, fileSize
}

public enum AudioLibraryError: Error, Sendable, Equatable {
    case unsupportedFormat
    case permissionExpired
    case insufficientSpace(requiredBytes: Int64, availableBytes: Int64)
    case invalidAudio
    case duplicate(UUID)
    case notFound(UUID)
    case repairContentMismatch
    case persistenceCorrupted
    case ioFailure(operation: String)
}

public actor AudioLibrary {
    public static let schemaVersion = 2
    public static let supportedExtensions: Set<String> = [
        "aac", "aif", "aiff", "alac", "caf", "flac", "m4a", "mp3", "mp4", "wav"
    ]

    private struct Manifest: Codable {
        var schemaVersion: Int
        var items: [AudioLibraryItem]
    }

    private struct LegacyManifestV1: Codable {
        var schemaVersion: Int
        var assets: [AudioAsset]
    }

    private let root: URL
    private let audioDirectory: URL
    private let artworkDirectory: URL
    private let manifestURL: URL
    private let availableCapacity: @Sendable (URL) throws -> Int64?
    private var records: [UUID: AudioLibraryItem] = [:]
    private var isLoaded = false

    public init(rootDirectory: URL? = nil,
                availableCapacity: @escaping @Sendable (URL) throws -> Int64? = AudioLibrary.volumeCapacity) {
        let base = rootDirectory ?? FileManager.default.urls(for: .applicationSupportDirectory,
                                                              in: .userDomainMask)[0]
            .appendingPathComponent("GoodnightTea", isDirectory: true)
            .appendingPathComponent("AudioLibrary", isDirectory: true)
        root = base
        audioDirectory = base.appendingPathComponent("Audio", isDirectory: true)
        artworkDirectory = base.appendingPathComponent("Artwork", isDirectory: true)
        manifestURL = base.appendingPathComponent("library-v2.json")
        self.availableCapacity = availableCapacity
    }

    public func importFile(at source: URL, recordingTitle: String? = nil) async throws -> AudioLibraryImportResult {
        try Task.checkCancellation()
        try ensureLoaded()
        guard Self.isSupported(source) else { throw AudioLibraryError.unsupportedFormat }
        let accessed = source.startAccessingSecurityScopedResource()
        defer { if accessed { source.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.isReadableFile(atPath: source.path) else {
            throw AudioLibraryError.permissionExpired
        }

        let size = try safeFileSize(source)
        if let capacity = try availableCapacity(root), capacity < size + 1_048_576 {
            throw AudioLibraryError.insufficientSpace(requiredBytes: size + 1_048_576,
                                                       availableBytes: capacity)
        }
        let id = UUID(), ext = source.pathExtension.lowercased()
        let staging = audioDirectory.appendingPathComponent(".import-\(id.uuidString).\(ext)")
        do {
            try FileManager.default.copyItem(at: source, to: staging)
        } catch {
            throw mapWriteError(error, operation: "copyAudio")
        }
        do {
            try Task.checkCancellation()
            let hash = try contentHash(staging)
            if let duplicate = records.values.first(where: { $0.contentHash == hash }) {
                try? FileManager.default.removeItem(at: staging)
                return .duplicate(existingID: duplicate.id)
            }
            let destination = audioDirectory.appendingPathComponent("\(id.uuidString).\(ext)")
            var metadata = try await readMetadata(staging, fallbackName: source.deletingPathExtension().lastPathComponent,
                                                  fileSize: size)
            if let title = recordingTitle?.nilIfBlank {
                guard metadata.duration.rawValue > 0 else { throw AudioLibraryError.invalidAudio }
                metadata.title = title
                metadata.artist = "茶间录音"
            }
            try FileManager.default.moveItem(at: staging, to: destination)
            try ProtectedStorage.secure(destination, level: .afterFirstUnlock)
            let asset = AudioAsset(id: id, location: destination, metadata: metadata)
            let item = AudioLibraryItem(asset: asset, contentHash: hash)
            records[id] = item
            do { try persist() }
            catch {
                records[id] = nil
                try? FileManager.default.removeItem(at: destination)
                throw error
            }
            return .imported(item)
        } catch let error as AudioLibraryError {
            try? FileManager.default.removeItem(at: staging)
            throw error
        } catch is CancellationError {
            try? FileManager.default.removeItem(at: staging)
            throw CancellationError()
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw AudioLibraryError.ioFailure(operation: "finalizeImport")
        }
    }

    public func item(id: UUID) throws -> AudioLibraryItem {
        try ensureLoaded(); try refreshAvailability()
        guard let item = records[id] else { throw AudioLibraryError.notFound(id) }
        return item
    }

    public func items(search: String = "", filter: AudioLibraryFilter = .all,
                      sort: AudioLibrarySort = .importedAt, ascending: Bool = false) throws -> [AudioLibraryItem] {
        try ensureLoaded(); try refreshAvailability()
        let needle = search.trimmingCharacters(in: .whitespacesAndNewlines)
        var values = records.values.filter { item in
            let matchesSearch = needle.isEmpty || item.asset.metadata.title.localizedCaseInsensitiveContains(needle)
                || (item.asset.metadata.artist?.localizedCaseInsensitiveContains(needle) ?? false)
                || item.summary.localizedCaseInsensitiveContains(needle)
                || item.tags.contains { $0.localizedCaseInsensitiveContains(needle) }
            guard matchesSearch else { return false }
            switch filter {
            case .all: return true
            case .favorites: return item.isFavorite
            case .missing: return item.fileState == .missing
            case let .tag(tag): return item.tags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }
            }
        }
        values.sort { lhs, rhs in
            let comparison: ComparisonResult
            switch sort {
            case .title: comparison = lhs.asset.metadata.title.localizedStandardCompare(rhs.asset.metadata.title)
            case .importedAt: comparison = lhs.importedAt == rhs.importedAt ? .orderedSame : (lhs.importedAt < rhs.importedAt ? .orderedAscending : .orderedDescending)
            case .duration: comparison = lhs.asset.metadata.duration == rhs.asset.metadata.duration ? .orderedSame : (lhs.asset.metadata.duration < rhs.asset.metadata.duration ? .orderedAscending : .orderedDescending)
            case .fileSize:
                let left = lhs.asset.metadata.fileSizeBytes ?? 0, right = rhs.asset.metadata.fileSizeBytes ?? 0
                comparison = left == right ? .orderedSame : (left < right ? .orderedAscending : .orderedDescending)
            }
            if comparison == .orderedSame { return lhs.id.uuidString < rhs.id.uuidString }
            return ascending ? comparison == .orderedAscending : comparison == .orderedDescending
        }
        return values
    }

    public func audioAsset(id: UUID) throws -> AudioAsset { try item(id: id).asset }
    public func audioAssets() throws -> [AudioAsset] { try items().map(\.asset) }

    @discardableResult
    public func edit(id: UUID, edits: AudioLibraryEdits) throws -> AudioLibraryItem {
        try edit(id: id, edits: edits, cover: .keep)
    }

    package func edit(id: UUID, edits: AudioLibraryEdits, cover: CoverChange) throws -> AudioLibraryItem {
        try ensureLoaded()
        guard var item = records[id] else { throw AudioLibraryError.notFound(id) }
        let title = edits.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw AudioLibraryError.ioFailure(operation: "validateTitle") }
        item.asset.metadata.title = title
        item.asset.metadata.artist = edits.artist?.nilIfBlank
        item.summary = edits.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        item.tags = Self.normalizedTags(edits.tags)
        item.isFavorite = edits.isFavorite
        let original = records[id]
        var newURL: URL?
        do {
            switch cover {
            case .keep: break
            case .remove: item.artworkFileName = nil
            case .replace(let jpeg):
                let name = UUID().uuidString + ".jpg"
                let url = artworkDirectory.appendingPathComponent(name)
                newURL = url
                try jpeg.write(to: url, options: .atomic)
                try ProtectedStorage.secure(url, level: .complete)
                item.artworkFileName = name
            }
            item.updatedAt = Date()
            records[id] = item
            try persist()
        } catch {
            records[id] = original
            if let newURL { try? FileManager.default.removeItem(at: newURL) }
            throw error
        }
        if let old = original?.artworkFileName, old != item.artworkFileName {
            let oldURL = artworkDirectory.appendingPathComponent(old)
            if isDescendant(oldURL, of: artworkDirectory) { try? FileManager.default.removeItem(at: oldURL) }
        }
        return item
    }

    @discardableResult
    public func setArtwork(id: UUID, source: URL?) throws -> AudioLibraryItem {
        try ensureLoaded()
        guard let item = records[id] else { throw AudioLibraryError.notFound(id) }
        let cover: CoverChange
        if let source {
            let accessed = source.startAccessingSecurityScopedResource()
            defer { if accessed { source.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: source, options: .mappedIfSafe)
            cover = .replace(try CoverCodec.jpeg(data: data))
        } else { cover = .remove }
        return try edit(id: id, edits: .init(title: item.asset.metadata.title, artist: item.asset.metadata.artist,
            summary: item.summary, tags: item.tags, isFavorite: item.isFavorite), cover: cover)
    }

    public func artworkURL(id: UUID) throws -> URL? {
        guard let name = try item(id: id).artworkFileName else { return nil }
        let url = artworkDirectory.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Deletes one library item as a unit: its managed audio copy, artwork and searchable record.
    /// External/original files are never deleted, even if a migrated record points outside this store.
    public func deleteItem(id: UUID) throws {
        try ensureLoaded()
        guard let item = records[id] else { throw AudioLibraryError.notFound(id) }
        let audioURL = item.asset.location.standardizedFileURL
        if isDescendant(audioURL, of: audioDirectory),
           FileManager.default.fileExists(atPath: audioURL.path) {
            do { try FileManager.default.removeItem(at: audioURL) }
            catch { throw AudioLibraryError.ioFailure(operation: "deleteAudioAndRecord") }
        }
        if let name = item.artworkFileName {
            let artworkURL = artworkDirectory.appendingPathComponent(name).standardizedFileURL
            if isDescendant(artworkURL, of: artworkDirectory),
               FileManager.default.fileExists(atPath: artworkURL.path) {
                do { try FileManager.default.removeItem(at: artworkURL) }
                catch { throw AudioLibraryError.ioFailure(operation: "deleteArtworkAndRecord") }
            }
        }
        records[id] = nil
        try persist()
    }

    @discardableResult
    public func repairMissingFile(id: UUID, using source: URL) async throws -> AudioLibraryItem {
        try Task.checkCancellation(); try ensureLoaded()
        guard var item = records[id] else { throw AudioLibraryError.notFound(id) }
        guard !FileManager.default.fileExists(atPath: item.asset.location.path) else {
            item.fileState = .available; records[id] = item; return item
        }
        guard Self.isSupported(source) else { throw AudioLibraryError.unsupportedFormat }
        let accessed = source.startAccessingSecurityScopedResource()
        defer { if accessed { source.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.isReadableFile(atPath: source.path) else { throw AudioLibraryError.permissionExpired }
        guard try contentHash(source) == item.contentHash else { throw AudioLibraryError.repairContentMismatch }
        let size = try safeFileSize(source)
        if let capacity = try availableCapacity(root), capacity < size + 1_048_576 {
            throw AudioLibraryError.insufficientSpace(requiredBytes: size + 1_048_576, availableBytes: capacity)
        }
        do {
            try FileManager.default.copyItem(at: source, to: item.asset.location)
            try ProtectedStorage.secure(item.asset.location, level: .afterFirstUnlock)
        }
        catch { throw mapWriteError(error, operation: "repairAudio") }
        item.fileState = .available; item.updatedAt = Date(); records[id] = item
        try persist(); return item
    }

    private func ensureLoaded() throws {
        guard !isLoaded else { return }
        do {
            try FileManager.default.createDirectory(at: audioDirectory, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: artworkDirectory, withIntermediateDirectories: true)
            try ProtectedStorage.secure(root, level: .afterFirstUnlock)
            if FileManager.default.fileExists(atPath: manifestURL.path) {
                let data = try Data(contentsOf: manifestURL)
                if let manifest = try? Self.decoder.decode(Manifest.self, from: data), manifest.schemaVersion <= Self.schemaVersion {
                    records = Dictionary(uniqueKeysWithValues: manifest.items.map { ($0.id, $0) })
                    if relocateManagedAudioURLs() { try persistLoadedRecords() }
                } else if let legacy = try? Self.decoder.decode(LegacyManifestV1.self, from: data), legacy.schemaVersion == 1 {
                    records = try migrate(legacy)
                    _ = relocateManagedAudioURLs()
                    try persistLoadedRecords()
                } else {
                    throw AudioLibraryError.persistenceCorrupted
                }
            }
            isLoaded = true
            try refreshAvailability()
        } catch let error as AudioLibraryError { throw error }
        catch { throw AudioLibraryError.ioFailure(operation: "loadLibrary") }
    }

    /// The filename is stable inside AudioLibrary/Audio even when iOS changes the app container
    /// prefix during an update. Only missing managed URLs are relocated; external files are not.
    private func relocateManagedAudioURLs() -> Bool {
        var changed = false
        for (id, var item) in records where !FileManager.default.isReadableFile(atPath: item.asset.location.path) {
            let candidate = audioDirectory.appendingPathComponent(item.asset.location.lastPathComponent)
            guard FileManager.default.isReadableFile(atPath: candidate.path) else { continue }
            item.asset.location = candidate
            item.fileState = .available
            item.updatedAt = Date()
            records[id] = item
            changed = true
        }
        return changed
    }

    private func migrate(_ legacy: LegacyManifestV1) throws -> [UUID: AudioLibraryItem] {
        var migrated: [UUID: AudioLibraryItem] = [:]
        for asset in legacy.assets {
            let exists = FileManager.default.isReadableFile(atPath: asset.location.path)
            let hash = exists ? (try? contentHash(asset.location)) ?? "legacy-unavailable-\(asset.id.uuidString)"
                              : "legacy-unavailable-\(asset.id.uuidString)"
            migrated[asset.id] = AudioLibraryItem(asset: asset, contentHash: hash,
                                                  fileState: exists ? .available : .missing)
        }
        return migrated
    }

    private func refreshAvailability() throws {
        var changed = false
        for (id, var item) in records {
            let state: AudioLibraryFileState = FileManager.default.isReadableFile(atPath: item.asset.location.path)
                ? .available : .missing
            if item.fileState != state { item.fileState = state; records[id] = item; changed = true }
        }
        if changed { try persistLoadedRecords() }
    }

    private func persist() throws { try ensureLoaded(); try persistLoadedRecords() }
    private func persistLoadedRecords() throws {
        let manifest = Manifest(schemaVersion: Self.schemaVersion,
                                items: records.values.sorted { $0.importedAt < $1.importedAt })
        do {
            try Self.encoder.encode(manifest).write(to: manifestURL, options: .atomic)
            try ProtectedStorage.secure(manifestURL, level: .complete)
        }
        catch { throw mapWriteError(error, operation: "saveLibrary") }
    }

    /// Removes all managed audio, artwork, and metadata while leaving unrelated app data untouched.
    public func eraseAllManagedData() throws {
        records.removeAll(); isLoaded = false
        guard root.lastPathComponent == "AudioLibrary" else {
            throw AudioLibraryError.ioFailure(operation: "eraseLibraryScope")
        }
        if FileManager.default.fileExists(atPath: root.path) {
            do { try FileManager.default.removeItem(at: root) }
            catch { throw AudioLibraryError.ioFailure(operation: "eraseLibrary") }
        }
    }

    private func readMetadata(_ url: URL, fallbackName: String, fileSize: Int64) async throws -> AudioMetadata {
        let asset = AVURLAsset(url: url)
        do {
            let duration = try await asset.load(.duration)
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            guard !tracks.isEmpty else { throw AudioLibraryError.invalidAudio }
            let common = try await asset.load(.commonMetadata)
            var title: String?, artist: String?
            for metadata in common {
                if metadata.commonKey == .commonKeyTitle { title = try? await metadata.load(.stringValue) }
                if metadata.commonKey == .commonKeyArtist { artist = try? await metadata.load(.stringValue) }
            }
            let audioFile = try? AVAudioFile(forReading: url)
            let format = audioFile?.processingFormat
            let safeTitle = title?.nilIfBlank ?? fallbackName.nilIfBlank ?? "未命名音频"
            let milliseconds = duration.isNumeric
                ? max(0, Int64((CMTimeGetSeconds(duration) * 1_000).rounded())) : 0
            return AudioMetadata(title: safeTitle, artist: artist?.nilIfBlank, duration: .init(rawValue: milliseconds),
                                 sampleRateHz: format?.sampleRate,
                                 channelCount: format.map { Int($0.channelCount) },
                                 fileFormat: url.pathExtension.lowercased(), fileSizeBytes: fileSize)
        } catch let error as AudioLibraryError { throw error }
        catch { throw AudioLibraryError.invalidAudio }
    }

    private func contentHash(_ url: URL) throws -> String {
        guard let stream = InputStream(url: url) else { throw AudioLibraryError.permissionExpired }
        stream.open(); defer { stream.close() }
        var hasher = SHA256(), buffer = [UInt8](repeating: 0, count: 64 * 1_024)
        while stream.hasBytesAvailable {
            try Task.checkCancellation()
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count < 0 { throw AudioLibraryError.permissionExpired }
            if count == 0 { break }
            hasher.update(data: Data(buffer[0..<count]))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func safeFileSize(_ url: URL) throws -> Int64 {
        do {
            let value = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
            guard let value, value >= 0 else { throw AudioLibraryError.permissionExpired }
            return Int64(value)
        } catch let error as AudioLibraryError { throw error }
        catch { throw AudioLibraryError.permissionExpired }
    }

    private func mapWriteError(_ error: Error, operation: String) -> AudioLibraryError {
        let cocoa = error as NSError
        if cocoa.domain == NSCocoaErrorDomain && cocoa.code == CocoaError.fileWriteOutOfSpace.rawValue {
            return .insufficientSpace(requiredBytes: 0, availableBytes: 0)
        }
        return .ioFailure(operation: operation)
    }

    private func isDescendant(_ candidate: URL, of directory: URL) -> Bool {
        let rootPath = directory.standardizedFileURL.path
        return candidate.standardizedFileURL.path.hasPrefix(rootPath + "/")
    }

    private static func isSupported(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        guard supportedExtensions.contains(ext) else { return false }
        return UTType(filenameExtension: ext)?.conforms(to: .audio) ?? true
    }

    private static func normalizedTags(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        return tags.compactMap { value in
            let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, seen.insert(clean.folding(options: [.caseInsensitive, .diacriticInsensitive],
                                                            locale: .current)).inserted else { return nil }
            return clean
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    public static func volumeCapacity(_ url: URL) throws -> Int64? {
        try url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601; return encoder
    }()
    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601; return decoder
    }()
}

private extension String {
    var nilIfBlank: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
