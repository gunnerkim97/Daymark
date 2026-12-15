import CryptoKit
import Foundation

enum SyncWireFault: Error { case invalidFrame }

/// The service name changes on every start. No persistent device ID or group
/// name is advertised. A tag filters unrelated services before connecting.
struct SyncAlias: Hashable, Sendable {
    static let byteCount = 57
    let name: String

    init(invitation: SyncInvitation) {
        let random = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        name = Self.signed(random, invitation)
    }

    init?(name: String, invitation: SyncInvitation) {
        guard name.utf8.count == Self.byteCount, name.hasPrefix("dm1-") else { return nil }
        let random = String(name.dropFirst(4).prefix(32))
        guard random.utf8.count == 32, random.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              name == Self.signed(random, invitation) else { return nil }
        self.name = name
    }

    private static func signed(_ random: String, _ invitation: SyncInvitation) -> String {
        let input = Data("daymark/sync/v1/discovery/\(random)".utf8)
        let tag = HMAC<SHA256>.authenticationCode(for: input, using: invitation.key)
        return "dm1-\(random)-" + tag.prefix(10).map { String(format: "%02x", $0) }.joined()
    }

    // Both endpoints choose the same initiator, independent of discovery order.
    func dials(_ remote: SyncAlias) -> Bool { name < remote.name }
}

/// TCP length prefix is checked before receiving or allocating a body.
enum SyncFrame {
    static let maximumPayload = 1_048_576
    static let maximumBody = maximumPayload + 1 + 12 + 16 // opcode, nonce, tag
    static let maximumHandshake = 192

    static func packet(_ body: Data) throws -> Data {
        guard (1...maximumBody).contains(body.count) else { throw SyncWireFault.invalidFrame }
        var length = UInt32(body.count).bigEndian
        return withUnsafeBytes(of: &length) { Data($0) } + body
    }

    static func length(_ prefix: Data, limit: Int) throws -> Int {
        guard prefix.count == 4 else { throw SyncWireFault.invalidFrame }
        let size = prefix.withUnsafeBytes { Int(UInt32(bigEndian: $0.loadUnaligned(as: UInt32.self))) }
        guard size > 0, size <= min(limit, maximumBody) else { throw SyncWireFault.invalidFrame }
        return size
    }
}

/// All methods are confined to the transport queue. A key is unique to this
/// handshake and direction. Every packet, including proofs, consumes one nonce.
private final class SyncCipher {
    private let key: SymmetricKey
    private let transcript: Data
    private var sequence: UInt64 = 0

    init(key: SymmetricKey, transcript: Data) {
        self.key = key
        self.transcript = transcript
    }

    private func nextNonce() throws -> ChaChaPoly.Nonce {
        guard sequence < .max else { throw SyncWireFault.invalidFrame }
        var count = sequence.bigEndian
        let bytes = Data(repeating: 0, count: 4) + withUnsafeBytes(of: &count) { Data($0) }
        return try ChaChaPoly.Nonce(data: bytes)
    }

    func seal(_ plain: Data) throws -> Data {
        let box = try ChaChaPoly.seal(plain, using: key, nonce: nextNonce(), authenticating: transcript)
        sequence += 1
        return box.combined
    }

    func open(_ packet: Data) throws -> Data {
        let box = try ChaChaPoly.SealedBox(combined: packet)
        let expected = try nextNonce().withUnsafeBytes { Data($0) }
        guard packet.prefix(expected.count) == expected else { throw SyncWireFault.invalidFrame }
        let data = try ChaChaPoly.open(box, using: key, authenticating: transcript)
        sequence += 1
        return data
    }
}

/// Ephemeral X25519 public keys act as fresh challenges. The opener MAC binds
/// the two discovery aliases. The reply MAC binds the complete opening and
/// response. A replayed opener can never complete a fresh responder's proof.
final class SyncChannel {
    struct Step {
        var reply: Data?
        var connected: UUID?
        var payload: Data?
    }

    private enum State {
        case idle, awaitingOpening
        case awaitingReply(Data, Curve25519.KeyAgreement.PrivateKey)
        case awaitingProof, awaitingAck(UUID), active, failed
    }

    private static let opening = Data([0x44, 0x4D, 0x53, 1, 1])
    private static let response = Data([0x44, 0x4D, 0x53, 1, 2])
    private static let identity: UInt8 = 1
    private static let accept = Data([2])
    private static let payload: UInt8 = 3
    private static let heartbeat = Data([4])

    private var state: State
    private let invitation: SyncInvitation
    private let local: SyncAlias
    private let identity: UUID
    private(set) var remote: SyncAlias?
    private var sender: SyncCipher?
    private var receiver: SyncCipher?

    init(invitation: SyncInvitation, local: SyncAlias, deviceID: UUID, dialing remote: SyncAlias? = nil) {
        self.invitation = invitation
        self.local = local
        self.identity = deviceID
        self.remote = remote
        state = remote == nil ? .awaitingOpening : .idle
    }

    var receiveLimit: Int {
        if case .active = state { return SyncFrame.maximumBody }
        return SyncFrame.maximumHandshake
    }

    private func mac(_ message: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: message, using: invitation.key))
    }

    private func verify(_ signature: Data, message: Data) throws {
        guard HMAC<SHA256>.isValidAuthenticationCode(signature, authenticating: message, using: invitation.key)
        else { throw SyncWireFault.invalidFrame }
    }

    func opening() throws -> Data {
        guard case .idle = state, let remote, local.dials(remote) else { throw SyncWireFault.invalidFrame }
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let bytes = Self.opening + Data(local.name.utf8) + Data(remote.name.utf8)
            + ephemeral.publicKey.rawRepresentation
        let packet = bytes + mac(bytes)
        state = .awaitingReply(packet, ephemeral)
        return packet
    }

    private func derive(_ secret: Curve25519.KeyAgreement.PrivateKey, publicBytes: Data,
                        exchange: Data, initiator: Bool) throws {
        let other = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: publicBytes)
        let shared = try secret.sharedSecretFromKeyAgreement(with: other)
        let transcript = Data(SHA256.hash(data: exchange))
        let salt = mac(Data("daymark/sync/v1/extract".utf8) + transcript)
        func cipher(_ direction: UInt8) -> SyncCipher {
            let key = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt,
                sharedInfo: Data("daymark/sync/v1/records".utf8) + Data([direction]) + transcript,
                outputByteCount: 32)
            return SyncCipher(key: key, transcript: transcript)
        }
        sender = cipher(initiator ? 1 : 2)
        receiver = cipher(initiator ? 2 : 1)
    }

    private func proof() throws -> Data {
        guard let sender else { throw SyncWireFault.invalidFrame }
        var bytes = identity.uuid
        return try sender.seal(Data([Self.identity]) + withUnsafeBytes(of: &bytes) { Data($0) })
    }

    private func peer(_ proof: Data) throws -> UUID {
        guard let receiver else { throw SyncWireFault.invalidFrame }
        let bytes = try receiver.open(proof)
        guard bytes.count == 17, bytes.first == Self.identity else { throw SyncWireFault.invalidFrame }
        let value = UUID(uuid: bytes.dropFirst().withUnsafeBytes { $0.loadUnaligned(as: uuid_t.self) })
        guard value != identity else { throw SyncWireFault.invalidFrame }
        return value
    }

    func receive(_ body: Data) throws -> Step {
        do {
            guard (1...receiveLimit).contains(body.count) else { throw SyncWireFault.invalidFrame }
            return try process(body)
        } catch {
            state = .failed
            sender = nil
            receiver = nil
            throw SyncWireFault.invalidFrame
        }
    }

    private func process(_ body: Data) throws -> Step {
        switch state {
        case .awaitingOpening:
            let count = SyncAlias.byteCount
            guard body.count == Self.opening.count + count * 2 + 32 + 32,
                  body.starts(with: Self.opening) else { throw SyncWireFault.invalidFrame }
            try verify(body.suffix(32), message: body.dropLast(32))
            let names = body.dropFirst(Self.opening.count)
            guard let first = String(data: names.prefix(count), encoding: .utf8),
                  let caller = SyncAlias(name: first, invitation: invitation),
                  names.dropFirst(count).prefix(count) == Data(local.name.utf8),
                  caller.dials(local) else { throw SyncWireFault.invalidFrame }
            remote = caller
            let secret = Curve25519.KeyAgreement.PrivateKey()
            let head = Self.response + secret.publicKey.rawRepresentation
            let reply = head + mac(body + head)
            try derive(secret, publicBytes: body.dropLast(32).suffix(32), exchange: body + reply, initiator: false)
            state = .awaitingProof
            return Step(reply: try reply + proof())

        case let .awaitingReply(opening, secret):
            let size = Self.response.count + 32 + 32
            guard body.count == size + 45, body.starts(with: Self.response) else {
                throw SyncWireFault.invalidFrame
            }
            let head = body.prefix(size - 32)
            try verify(body.prefix(size).suffix(32), message: opening + head)
            try derive(secret, publicBytes: head.suffix(32), exchange: opening + body.prefix(size), initiator: true)
            state = .awaitingAck(try peer(body.suffix(45)))
            return Step(reply: try proof())

        case .awaitingProof:
            let id = try peer(body)
            guard let sender else { throw SyncWireFault.invalidFrame }
            let approval = try sender.seal(Self.accept)
            state = .active
            return Step(reply: approval, connected: id)

        case let .awaitingAck(id):
            guard let receiver, try receiver.open(body) == Self.accept else { throw SyncWireFault.invalidFrame }
            state = .active
            return Step(connected: id)

        case .active:
            guard let receiver else { throw SyncWireFault.invalidFrame }
            let data = try receiver.open(body)
            if data == Self.heartbeat { return Step() }
            guard data.first == Self.payload, data.count > 1 else { throw SyncWireFault.invalidFrame }
            return Step(payload: Data(data.dropFirst()))

        case .idle, .failed:
            throw SyncWireFault.invalidFrame
        }
    }

    func send(_ bytes: Data) throws -> Data {
        guard case .active = state, let sender else { throw SyncWireFault.invalidFrame }
        guard (1...SyncFrame.maximumPayload).contains(bytes.count) else { throw SyncTransportError.invalidPayload }
        return try sender.seal(Data([Self.payload]) + bytes)
    }

    func heartbeat() throws -> Data {
        guard case .active = state, let sender else { throw SyncWireFault.invalidFrame }
        return try sender.seal(Self.heartbeat)
    }
}
