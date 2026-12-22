import Foundation

public enum SecretStoreError: Error, Sendable, Equatable {
    case unavailable
    case unexpectedStatus(Int32)
}

public protocol SecretStoring: Sendable {
    func save(_ data: Data, account: String) async throws
    func read(account: String) async throws -> Data?
    func remove(account: String) async throws
    func removeAll() async throws
}

public actor InMemorySecretStore: SecretStoring {
    private var values: [String: Data] = [:]
    public init() {}
    public func save(_ data: Data, account: String) { values[account] = data }
    public func read(account: String) -> Data? { values[account] }
    public func remove(account: String) { values[account] = nil }
    public func removeAll() { values.removeAll() }
}

#if canImport(Security)
import Security

public actor KeychainSecretStore: SecretStoring {
    public static let defaultService = "com.goodnighttea.secrets"
    private let service: String

    public init(service: String = defaultService) { self.service = service }

    public func save(_ data: Data, account: String) throws {
        try remove(account: account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: data
        ]
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw SecretStoreError.unexpectedStatus(status) }
    }

    public func read(account: String) throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw SecretStoreError.unexpectedStatus(status) }
        return result as? Data
    }

    public func remove(account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SecretStoreError.unexpectedStatus(status)
        }
    }

    public func removeAll() throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SecretStoreError.unexpectedStatus(status)
        }
    }
}
#endif
