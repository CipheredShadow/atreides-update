import Foundation
import Security

/// Where logins are kept.
protocol Secrets: AnyObject, Sendable {
    func read(_ name: String) -> Data?
    func write(_ data: Data?, _ name: String)
}

final class Keychain: Secrets {
    static let shared = Keychain()

    private func query(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "app.atreides.ios", kSecAttrAccount: name]
    }

    func read(_ name: String) -> Data? {
        var query = query(name)
        query[kSecReturnData] = true
        var found: CFTypeRef?
        return SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess ? found as? Data : nil
    }

    func write(_ data: Data?, _ name: String) {
        SecItemDelete(query(name) as CFDictionary)
        guard let data else { return }
        var item = query(name)
        item[kSecValueData] = data
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }
}
