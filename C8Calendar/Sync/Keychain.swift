import Foundation
import Security

/// Server passwords live in the Keychain, never in the database.
enum Keychain {
    private static let service = "com.c8server.calendar"

    static func set(_ password: String, for account: UUID) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: account.uuidString]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(password.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(add as CFDictionary, nil)
        #if DEBUG
        // Unsigned simulator/Mac debug builds have no keychain access (-34018); fall back so testing works.
        if status != errSecSuccess { UserDefaults.standard.set(password, forKey: "debug-pw-\(account.uuidString)") }
        #else
        _ = status
        #endif
    }

    static func get(_ account: UUID) -> String {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account.uuidString,
                                kSecReturnData as String: true]
        var out: AnyObject?
        if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data {
            return String(decoding: d, as: UTF8.self)
        }
        #if DEBUG
        return UserDefaults.standard.string(forKey: "debug-pw-\(account.uuidString)") ?? ""
        #else
        return ""
        #endif
    }

    static func delete(_ account: UUID) {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                       kSecAttrAccount as String: account.uuidString] as CFDictionary)
        UserDefaults.standard.removeObject(forKey: "debug-pw-\(account.uuidString)")
    }
}
