import Foundation

public actor RedactedAuditLogger {
    private struct Manifest: Codable { var version: Int; var records: [PrivacyAuditRecord] }
    private let fileURL: URL
    private let retention: TimeInterval
    private let maximumRecords: Int
    private var records: [PrivacyAuditRecord] = []
    private var loaded = false

    public init(rootDirectory: URL? = nil, retentionDays: Int = 30, maximumRecords: Int = 1_000) {
        let root = rootDirectory ?? FileManager.default.urls(for: .applicationSupportDirectory,
                                                              in: .userDomainMask)[0]
            .appendingPathComponent("GoodnightTea/Audit", isDirectory: true)
        fileURL = root.appendingPathComponent("audit-v1.json")
        retention = TimeInterval(max(1, retentionDays) * 86_400)
        self.maximumRecords = max(1, maximumRecords)
    }

    public func record(event: SecurityAuditEvent, outcome: SecurityAuditOutcome,
                       reasonCode: String? = nil, resourceToken: String? = nil) throws {
        try loadIfNeeded()
        let safeReason = Self.safeCode(reasonCode)
        let safeToken = Self.safeToken(resourceToken)
        records.append(.init(event: event, outcome: outcome, reasonCode: safeReason,
                             resourceToken: safeToken))
        try pruneAndPersist()
    }

    public func allRecords() throws -> [PrivacyAuditRecord] {
        try loadIfNeeded(); try pruneAndPersist(); return records.sorted { $0.timestamp > $1.timestamp }
    }

    public func clear() throws {
        records.removeAll(); loaded = true
        if FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.removeItem(at: fileURL)
        }
    }

    private func loadIfNeeded() throws {
        guard !loaded else { return }
        defer { loaded = true }
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: fileURL))
        guard manifest.version == 1 else { return }
        records = manifest.records
    }

    private func pruneAndPersist() throws {
        let cutoff = Date(timeIntervalSinceNow: -retention)
        records = Array(records.filter { $0.timestamp >= cutoff }
            .sorted { $0.timestamp < $1.timestamp }.suffix(maximumRecords))
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(Manifest(version: 1, records: records))
            .write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        try ProtectedStorage.secure(fileURL, level: .afterFirstUnlock)
    }

    private static func safeCode(_ value: String?) -> String? {
        guard let value, value.range(of: "^[a-zA-Z0-9._-]{1,64}$", options: .regularExpression) != nil else { return nil }
        return value
    }

    private static func safeToken(_ value: String?) -> String? {
        guard let value, value.range(of: "^[a-f0-9]{12,64}$", options: .regularExpression) != nil else { return nil }
        return value
    }
}
