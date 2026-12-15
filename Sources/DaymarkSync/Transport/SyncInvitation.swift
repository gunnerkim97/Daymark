import CryptoKit
import Foundation
import Security

public enum SyncTransportError: LocalizedError, Equatable, Sendable {
    case invalidInvitation, keychain, unavailable, notConnected, invalidPayload, busy

    public var errorDescription: String? {
        switch self {
        case .invalidInvitation: return "Check that you copied the complete Daymark invitation."
        case .keychain: return "Daymark couldn’t access this device’s sync key in Keychain."
        case .unavailable: return "Check local network access before trying to sync again."
        case .notConnected: return "No paired device is connected."
        case .invalidPayload: return "Send a nonempty sync frame of at most 1 MiB."
        case .busy: return "The sync queue is full. Try again after the previous batch finishes."
        }
    }
}

/// A bearer credential. Anyone with the exported invitation is a group member.
/// Pair only over a private channel. The value deliberately has no Codable conformance.
public struct SyncInvitation: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    private static let prefix = "daymark-sync-v1."
    private static let keySize = 32
    private static let checksumSize = 8
    let key: SymmetricKey

    public var description: String { "<Daymark sync invitation>" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: EmptyCollection<Mirror.Child>()) }

    public var groupID: UUID {
        let digest = Self.tag(key, label: "group")
        return UUID(uuid: digest.withUnsafeBytes { $0.loadUnaligned(as: uuid_t.self) })
    }

    public static func create() throws -> Self {
        var secret = Data(count: keySize)
        let result = secret.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, buffer.count, buffer.baseAddress!)
        }
        guard result == errSecSuccess else { throw SyncTransportError.unavailable }
        return Self(key: SymmetricKey(data: secret))
    }

    /// This is the only public path that reveals the key. Use for an explicit
    /// pairing action, never for diagnostic output or a workspace backup.
    public func export() -> String {
        Self.prefix + stored.base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "=", with: "")
    }

    public init(paste: String) throws {
        guard paste.utf8.count <= 256 else { throw SyncTransportError.invalidInvitation }
        let text = paste.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix(Self.prefix) else { throw SyncTransportError.invalidInvitation }
        let encoded = String(text.dropFirst(Self.prefix.count))
            .replacingOccurrences(of: "_", with: "/")
            .replacingOccurrences(of: "-", with: "+")
        guard let bytes = Data(base64Encoded: encoded + "==") else {
            throw SyncTransportError.invalidInvitation
        }
        try self.init(stored: bytes)
        guard text == export() else { throw SyncTransportError.invalidInvitation }
    }

    private init(key: SymmetricKey) { self.key = key }

    private static func tag(_ key: SymmetricKey, label: String) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data("daymark/sync/v1/\(label)".utf8), using: key))
    }

    // The checksum catches truncation and transcription errors. Peers prove
    // possession during a fresh handshake, independently of this checksum.
    fileprivate var stored: Data {
        key.withUnsafeBytes { Data($0) } + Self.tag(key, label: "checksum").prefix(Self.checksumSize)
    }

    fileprivate init(stored: Data) throws {
        guard stored.count == Self.keySize + Self.checksumSize else {
            throw SyncTransportError.invalidInvitation
        }
        let key = SymmetricKey(data: stored.prefix(Self.keySize))
        guard stored.suffix(Self.checksumSize) == Self.tag(key, label: "checksum").prefix(Self.checksumSize)
        else { throw SyncTransportError.invalidInvitation }
        self.key = key
    }
}

/// Stores only the current invitation for this installation. The credential
/// cannot migrate to another device via iCloud Keychain or a device backup.
public struct SyncKeychain: Sendable {
    private let service: String
    public init(service: String = "Daymark.Sync.LocalGroup.v1") { self.service = service }

    private var item: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
         kSecAttrAccount: "paired-group", kSecAttrSynchronizable: false]
    }

    public func load() throws -> SyncInvitation? {
        var query = item
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = result as? Data else { throw SyncTransportError.keychain }
        do { return try SyncInvitation(stored: bytes) }
        catch { throw SyncTransportError.keychain }
    }

    public func save(_ invitation: SyncInvitation) throws {
        let attributes = [kSecValueData: invitation.stored,
                          kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly] as [CFString: Any]
        let record = item.merging(attributes) { _, new in new }
        var status = SecItemAdd(record as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(item as CFDictionary, attributes as CFDictionary)
        }
        guard status == errSecSuccess else { throw SyncTransportError.keychain }
    }

    public func erase() throws {
        let status = SecItemDelete(item as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SyncTransportError.keychain }
    }
}
