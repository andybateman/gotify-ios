import Foundation
import Security

/// Small secrets, shared between the app and its notification extension.
enum Keychain {
    enum Item: String {
        case pushKey, clientToken
    }

    struct Failure: LocalizedError {
        let status: OSStatus
        var errorDescription: String? { "Keychain error \(status)" }
    }

    private static func query(_ item: Item) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "gotify", kSecAttrAccount: item.rawValue]
    }

    static func read(_ item: Item) throws -> Data? {
        var query = query(item)
        query[kSecReturnData] = true
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Failure(status: status) }
        return found as? Data
    }

    static func write(_ data: Data, to item: Item) throws {
        var status = SecItemUpdate(query(item) as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            var new = query(item)
            new[kSecValueData] = data
            // Alerts land while the phone is locked, so "when unlocked" would leave them locked out too.
            new[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(new as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }
}
