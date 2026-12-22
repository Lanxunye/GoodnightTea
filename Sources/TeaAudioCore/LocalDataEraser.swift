import Foundation

public struct LocalDataDeletionReport: Sendable, Equatable {
    public var removedFileCount: Int
    public var clearedPreferenceCount: Int
    public var clearedKeychain: Bool
    public init(removedFileCount: Int, clearedPreferenceCount: Int, clearedKeychain: Bool) {
        self.removedFileCount = removedFileCount
        self.clearedPreferenceCount = clearedPreferenceCount
        self.clearedKeychain = clearedKeychain
    }
}

public actor LocalDataEraser {
    private let applicationSupport: URL
    private let caches: URL
    private let temporaryDirectory: URL
    private let defaults: UserDefaults
    private let secretStore: any SecretStoring

    public init(applicationSupport: URL? = nil, caches: URL? = nil,
                temporaryDirectory: URL = FileManager.default.temporaryDirectory,
                defaultsSuiteName: String? = nil,
                secretStore: any SecretStoring = InMemorySecretStore()) {
        self.applicationSupport = applicationSupport ?? FileManager.default.urls(for: .applicationSupportDirectory,
                                                                                  in: .userDomainMask)[0]
        self.caches = caches ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        self.temporaryDirectory = temporaryDirectory
        defaults = defaultsSuiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        self.secretStore = secretStore
    }

    public static func live() -> LocalDataEraser {
        #if canImport(Security)
        LocalDataEraser(secretStore: KeychainSecretStore())
        #else
        LocalDataEraser()
        #endif
    }

    public func eraseAll() async throws -> LocalDataDeletionReport {
        let roots = [applicationSupport, caches].map { $0.appendingPathComponent("GoodnightTea", isDirectory: true) }
        var fileCount = 0
        for root in roots {
            guard root.lastPathComponent == "GoodnightTea" else { continue }
            fileCount += countFiles(at: root)
            if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
        }
        if let temporaryItems = try? FileManager.default.contentsOfDirectory(at: temporaryDirectory,
                                                                              includingPropertiesForKeys: nil) {
            for item in temporaryItems where item.lastPathComponent.hasPrefix("goodnight-tea-") {
                fileCount += countFiles(at: item); try? FileManager.default.removeItem(at: item)
            }
        }
        let keys = defaults.dictionaryRepresentation().keys.filter {
            $0.hasPrefix("safety.") || $0.hasPrefix("dailyRecommendation.") || $0.hasPrefix("GoodnightTea.")
        }
        keys.forEach { defaults.removeObject(forKey: $0) }
        try await secretStore.removeAll()
        return .init(removedFileCount: fileCount, clearedPreferenceCount: keys.count,
                     clearedKeychain: true)
    }

    private func countFiles(at url: URL) -> Int {
        guard FileManager.default.fileExists(atPath: url.path) else { return 0 }
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil) else { return 1 }
        return enumerator.reduce(0) { count, _ in count + 1 }
    }
}
