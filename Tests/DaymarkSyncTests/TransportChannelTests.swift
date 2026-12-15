import Foundation
import XCTest
@testable import DaymarkSync

final class TransportChannelTests: XCTestCase {
    private struct Pair {
        let first: UUID
        let second: UUID
        let caller: SyncChannel
        let responder: SyncChannel

        init(group: SyncInvitation, first: UUID = UUID(), second: UUID = UUID(),
             aliases: [SyncAlias]? = nil) {
            let names = aliases ?? [SyncAlias(invitation: group), SyncAlias(invitation: group)]
            let ordered = names.sorted { $0.dials($1) }
            self.first = first
            self.second = second
            caller = SyncChannel(invitation: group, local: ordered[0], deviceID: first, dialing: ordered[1])
            responder = SyncChannel(invitation: group, local: ordered[1], deviceID: second)
        }

        func connect() throws {
            let hello = try caller.opening()
            let response = try responder.receive(hello)
            XCTAssertNil(response.connected)
            let proof = try caller.receive(XCTUnwrap(response.reply))
            XCTAssertNil(proof.connected)
            let accepted = try responder.receive(XCTUnwrap(proof.reply))
            XCTAssertEqual(accepted.connected, first)
            let ready = try caller.receive(XCTUnwrap(accepted.reply))
            XCTAssertEqual(ready.connected, second)
            XCTAssertNil(ready.payload)
        }
    }

    func testInviteRoundTripRejectsShortAndAlteredCopiesAndRedactsDebugging() throws {
        let secret = try SyncInvitation.create()
        let exported = secret.export()
        let copy = try SyncInvitation(paste: " \n" + exported + "\t")
        XCTAssertEqual(copy.groupID, secret.groupID)
        XCTAssertTrue(copy.export() == exported)
        XCTAssertNotEqual(try SyncInvitation.create().groupID, secret.groupID)
        XCTAssertFalse(String(describing: secret).contains(exported))
        XCTAssertFalse(String(reflecting: secret).contains(exported))
        XCTAssertEqual(Mirror(reflecting: secret).children.count, 0)
        var edited = Array(exported)
        edited[22] = edited[22] == "A" ? "B" : "A"
        for bad in ["", "001234", String(edited), String(exported.dropLast()), exported + "=",
                    exported.replacingOccurrences(of: "v1", with: "v9"), String(repeating: " ", count: 300) + exported] {
            XCTAssertThrowsError(try SyncInvitation(paste: bad))
        }
    }

    func testThreeAliasesProduceOneDirectionForEveryPairAndNoCrossGroupDiscovery() throws {
        let group = try SyncInvitation.create()
        let foreign = try SyncInvitation.create()
        let aliases = (0..<3).map { _ in SyncAlias(invitation: group) }
        XCTAssertEqual(Set(aliases).count, 3)
        var links = 0
        for alias in aliases {
            XCTAssertEqual(alias.name.utf8.count, SyncAlias.byteCount)
            XCTAssertEqual(SyncAlias(name: alias.name, invitation: group), alias)
            XCTAssertNil(SyncAlias(name: alias.name, invitation: foreign))
            XCTAssertNil(SyncAlias(name: alias.name + "-2", invitation: group))
            XCTAssertFalse(alias.dials(alias))
            for peer in aliases where alias != peer {
                XCTAssertNotEqual(alias.dials(peer), peer.dials(alias))
                if alias.dials(peer) { links += 1 }
            }
        }
        XCTAssertEqual(links, 3)
    }

    func testBothEndpointsRequireProofBeforePayloadOrHeartbeat() throws {
        let pair = Pair(group: try SyncInvitation.create())
        let text = Data("Only after proof".utf8)
        XCTAssertThrowsError(try pair.caller.send(text))
        XCTAssertThrowsError(try pair.responder.send(text))
        let hello = try pair.caller.opening()
        XCTAssertThrowsError(try pair.caller.opening())
        XCTAssertThrowsError(try pair.responder.heartbeat())
        let serverProof = try XCTUnwrap(pair.responder.receive(hello).reply)
        let clientProof = try XCTUnwrap(pair.caller.receive(serverProof).reply)
        XCTAssertThrowsError(try pair.caller.send(text))
        XCTAssertThrowsError(try pair.responder.send(text))
        var altered = clientProof
        altered[altered.startIndex] ^= 1
        XCTAssertThrowsError(try pair.responder.receive(altered))
        XCTAssertThrowsError(try pair.responder.receive(clientProof))
        XCTAssertThrowsError(try pair.caller.receive(clientProof))
    }

    func testForeignGroupAlteredHandshakeAndSelfIdentityFailClosed() throws {
        let group = try SyncInvitation.create()
        let pair = Pair(group: group)
        let foreign = Pair(group: try SyncInvitation.create())
        let valid = try pair.caller.opening()
        XCTAssertThrowsError(try foreign.responder.receive(valid))
        var corrupted = valid
        corrupted[corrupted.count - 1] ^= 0x80
        XCTAssertThrowsError(try pair.responder.receive(corrupted))
        let malformed = Pair(group: group)
        XCTAssertThrowsError(try malformed.responder.receive(Data(repeating: 1, count: SyncFrame.maximumHandshake + 1)))
        let selfID = UUID()
        let echo = Pair(group: group, first: selfID, second: selfID)
        let reply = try XCTUnwrap(echo.responder.receive(echo.caller.opening()).reply)
        XCTAssertThrowsError(try echo.caller.receive(reply))
    }

    func testEncryptedPayloadOrderingAndReplayFailure() throws {
        let group = try SyncInvitation.create()
        let pair = Pair(group: group)
        try pair.connect()
        let text = Data("약속을 기록한 비공개 작업 payload 1".utf8)
        let packet = try pair.caller.send(text)
        XCTAssertNil(packet.range(of: text))
        XCTAssertEqual(try pair.responder.receive(packet).payload, text)
        let repeatText = try pair.caller.send(text)
        XCTAssertNotEqual(packet, repeatText)
        XCTAssertEqual(try pair.responder.receive(repeatText).payload, text)
        XCTAssertNil(try pair.caller.receive(pair.responder.heartbeat()).payload)
        XCTAssertEqual(try pair.caller.receive(pair.responder.send(text)).payload, text)
        XCTAssertThrowsError(try pair.responder.receive(packet))
        XCTAssertThrowsError(try pair.responder.send(text))
        let reordered = Pair(group: group)
        try reordered.connect()
        _ = try reordered.caller.send(text)
        let late = try reordered.caller.send(text)
        XCTAssertThrowsError(try reordered.responder.receive(late))
    }

    func testCiphertextModificationAndReflectionRejected() throws {
        let pair = Pair(group: try SyncInvitation.create())
        try pair.connect()
        let encrypted = try pair.caller.send(Data("signed and encrypted".utf8))
        var tampered = encrypted
        tampered[15] ^= 2
        XCTAssertThrowsError(try pair.responder.receive(tampered))
        XCTAssertThrowsError(try pair.caller.receive(encrypted))
    }

    func testReplayedOpeningCannotAuthenticateFreshResponder() throws {
        let group = try SyncInvitation.create()
        let names = [SyncAlias(invitation: group), SyncAlias(invitation: group)]
        let first = Pair(group: group, aliases: names)
        let second = Pair(group: group, first: first.first, second: first.second, aliases: names)
        let opening = try first.caller.opening()
        let old = try XCTUnwrap(first.responder.receive(opening).reply)
        let proof = try XCTUnwrap(first.caller.receive(old).reply)
        let fresh = try XCTUnwrap(second.responder.receive(opening).reply)
        XCTAssertNotEqual(old, fresh)
        XCTAssertThrowsError(try second.responder.receive(proof))
        let other = Pair(group: group, first: first.first, second: first.second, aliases: names)
        let original = Pair(group: group, first: first.first, second: first.second, aliases: names)
        try other.connect()
        try original.connect()
        let stale = try original.caller.send(Data("stale".utf8))
        XCTAssertThrowsError(try other.responder.receive(stale))
    }

    func testFramingRejectsEmptyHugeAndTruncatedLengthsBeforeDecryption() throws {
        XCTAssertThrowsError(try SyncFrame.packet(Data()))
        XCTAssertThrowsError(try SyncFrame.length(Data([0, 0, 0]), limit: 128))
        XCTAssertThrowsError(try SyncFrame.length(Data([0, 0, 0, 0]), limit: 128))
        XCTAssertThrowsError(try SyncFrame.length(Data([255, 255, 255, 255]), limit: .max))
        let packet = try SyncFrame.packet(Data(repeating: 1, count: 260))
        XCTAssertEqual(packet.prefix(4), Data([0, 0, 1, 4]))
        XCTAssertThrowsError(try SyncFrame.length(packet.prefix(4), limit: SyncFrame.maximumHandshake))
        XCTAssertEqual(try SyncFrame.length(packet.prefix(4), limit: SyncFrame.maximumBody), 260)
        let pair = Pair(group: try SyncInvitation.create())
        try pair.connect()
        XCTAssertThrowsError(try pair.caller.send(Data()))
        XCTAssertThrowsError(try pair.caller.send(Data(repeating: 0, count: SyncFrame.maximumPayload + 1)))
        let valid = try pair.caller.send(Data([7]))
        XCTAssertEqual(try pair.responder.receive(valid).payload, Data([7]))
    }
}
