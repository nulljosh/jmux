import Foundation
import Security

/// The pairing key, where the app and its alert extension can both read it (a shared Keychain group, this device only).
enum AlertKey {
    private static var base: [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.jaybulb.jmux.alerts",
                                kSecAttrAccount as String: "key"]
        if let g = Bundle.main.object(forInfoDictionaryKey: "JmuxKeychainGroup") as? String, !g.hasPrefix(".") { q[kSecAttrAccessGroup as String] = g }
        return q
    }

    static func load() -> Data? {
        var q = base, out: AnyObject?
        q[kSecReturnData as String] = true
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }

    @discardableResult
    static func save(_ key: Data?) -> Bool {
        SecItemDelete(base as CFDictionary)
        guard let key else { return true }
        var add = base
        add[kSecValueData as String] = key
        // After the first unlock, so an alert can be opened while the phone is locked.
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}
