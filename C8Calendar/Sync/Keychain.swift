import Foundation
import Security

/// Server passwords live in the Keychain, never in the database.
///
/// Apps signed without an Apple team (the GitHub Mac download) get error -34018 from every keychain.
/// There the password goes in a file only this Mac user can read (0600), like the Windows/Linux app.
enum Keychain {
    private static let service = "com.c8server.calendar"

    /// Keychains to try, best first.
    private static var stores: [Bool] {
        #if targetEnvironment(macCatalyst)
        return [true, false] // data-protection keychain, then the login keychain
        #else
        return [true]
        #endif
    }

    private static func base(_ account: UUID, dataProtection: Bool) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account.uuidString]
        #if targetEnvironment(macCatalyst)
        q[kSecUseDataProtectionKeychain as String] = dataProtection
        #endif
        return q
    }

    /// Returns false only when the password couldn't be stored anywhere.
    @discardableResult
    static func set(_ password: String, for account: UUID) -> Bool {
        delete(account)
        for dp in stores {
            var add = base(account, dataProtection: dp)
            add[kSecValueData as String] = Data(password.utf8)
            if dp { add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock }
            if SecItemAdd(add as CFDictionary, nil) == errSecSuccess { return true }
        }
        if FileStore.write(password, for: account) { return true }
        #if DEBUG
        // Unsigned simulator debug builds have no keychain access at all; fall back so testing works.
        UserDefaults.standard.set(password, forKey: "debug-pw-\(account.uuidString)")
        return true
        #else
        return false
        #endif
    }

    static func get(_ account: UUID) -> String {
        for dp in stores {
            var q = base(account, dataProtection: dp)
            q[kSecReturnData as String] = true
            var out: AnyObject?
            if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data {
                return String(decoding: d, as: UTF8.self)
            }
        }
        if let p = FileStore.read(account) { return p }
        #if DEBUG
        return UserDefaults.standard.string(forKey: "debug-pw-\(account.uuidString)") ?? ""
        #else
        return ""
        #endif
    }

    static func delete(_ account: UUID) {
        for dp in stores { SecItemDelete(base(account, dataProtection: dp) as CFDictionary) }
        FileStore.remove(account)
        UserDefaults.standard.removeObject(forKey: "debug-pw-\(account.uuidString)")
    }
}

/// Fallback password file for the Mac build without a team signature. Unused elsewhere.
private enum FileStore {
    static func url(_ account: UUID) -> URL? {
        #if targetEnvironment(macCatalyst)
        guard let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("C8 Calendar/Passwords", isDirectory: true) else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir.appendingPathComponent(account.uuidString)
        #else
        return nil
        #endif
    }

    static func write(_ password: String, for account: UUID) -> Bool {
        guard let u = url(account) else { return false }
        let ok = FileManager.default.createFile(atPath: u.path, contents: Data(password.utf8), attributes: [.posixPermissions: 0o600])
        return ok
    }

    static func read(_ account: UUID) -> String? {
        guard let u = url(account), let d = try? Data(contentsOf: u) else { return nil }
        return String(decoding: d, as: UTF8.self)
    }

    static func remove(_ account: UUID) {
        if let u = url(account) { try? FileManager.default.removeItem(at: u) }
    }
}
