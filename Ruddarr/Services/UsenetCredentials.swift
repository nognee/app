import Foundation
import Security

struct UsenetCredentials: Codable {
    var spotweb = UsenetConnection()
    var sabnzbd = UsenetConnection()
    var category = "*"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Ruddarr") + ".usenet",
         kSecAttrAccount as String: "connections"]
    }

    static func load() throws -> Self {
        var query = Self.query
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return Self() }
        guard status == errSecSuccess, let data = result as? Data,
              let credentials = try? JSONDecoder().decode(Self.self, from: data) else { throw UsenetError.storage }
        return credentials
    }

    func save() throws {
        let data = try JSONEncoder().encode(self)
        let updates = [kSecValueData as String: data]
        let status = SecItemUpdate(Self.query as CFDictionary, updates as CFDictionary)
        if status == errSecItemNotFound {
            var item = Self.query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw UsenetError.storage }
        } else if status != errSecSuccess {
            throw UsenetError.storage
        }
    }

    static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw UsenetError.storage }
    }
}
