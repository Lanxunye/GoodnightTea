import Foundation

public enum LocalProtectionLevel: Sendable { case complete, afterFirstUnlock }

public enum ProtectedStorage {
    public static func secure(_ url: URL, level: LocalProtectionLevel,
                              excludeFromBackup: Bool = true) throws {
        guard url.isFileURL else { return }
        #if os(iOS)
        let protection: FileProtectionType = level == .complete
            ? .complete : .completeUntilFirstUserAuthentication
        try FileManager.default.setAttributes([.protectionKey: protection], ofItemAtPath: url.path)
        #endif
        if excludeFromBackup {
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            var mutableURL = url; try mutableURL.setResourceValues(values)
        }
    }
}
