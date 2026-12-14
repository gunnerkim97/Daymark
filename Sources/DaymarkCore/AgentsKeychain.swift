import Foundation
import Security
import CryptoKit

protocol AgentSecrets: Sendable {
    func read(_ profile: AgentProfile) throws -> String?
    func set(_ key: String?, for profile: AgentProfile) throws
}

extension AgentProfile {
    /// A profile copied to another origin cannot borrow its original credential.
    var credentialScope: String {
        let input = [id.uuidString, provider.rawValue, endpoint].joined(separator: "\n")
        return Data(SHA256.hash(data: Data(input.utf8))).base64EncodedString()
    }
}

struct AgentKeychain: AgentSecrets {
    private func query(_ profile: AgentProfile) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "Daymark.Agent",
         kSecAttrAccount: profile.credentialScope, kSecAttrSynchronizable: false]
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            let description = SecCopyErrorMessageString(status, nil) as String? ?? "Error \(status)"
            throw DaymarkError("Keychain access failed. \(description)")
        }
    }

    func read(_ profile: AgentProfile) throws -> String? {
        var query = query(profile)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status)
        return (result as? Data).flatMap { String(data: $0, encoding: .utf8) }
    }

    func set(_ key: String?, for profile: AgentProfile) throws {
        let query = query(profile)
        guard let key else {
            let status = SecItemDelete(query as CFDictionary)
            if status != errSecItemNotFound { try check(status) }
            return
        }
        var newItem = query
        newItem[kSecValueData] = Data(key.utf8)
        newItem[kSecAttrLabel] = "Daymark · \(profile.name)"
        newItem[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(newItem as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let updates = [kSecValueData: Data(key.utf8)] as CFDictionary
            try check(SecItemUpdate(query as CFDictionary, updates))
        } else {
            try check(status)
        }
    }
}
