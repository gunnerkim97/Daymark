import XCTest
import Foundation
import Network
@testable import DaymarkSync

/// Real Network.framework sockets restricted to 127.0.0.1. Discovery supplies
/// the listener ports directly, so this never registers or browses DNS-SD.
final class TransportLoopbackTests: XCTestCase {
    private final class Device: @unchecked Sendable {
        let id = UUID()
        private let lock = NSLock()
        private var live: Set<UUID> = []
        private var connections = 0
        private var inbox: [(Data, UUID)] = []
        lazy var transport = SyncTransport(deviceID: id, loopbackOnly: true) { [weak self] event in
            self?.record(event)
        }

        private func record(_ event: SyncTransportEvent) {
            lock.lock()
            defer { lock.unlock() }
            switch event {
            case let .connected(peer):
                live.insert(peer)
                connections += 1
            case let .disconnected(peer): live.remove(peer)
            case let .received(data, from: peer): inbox.append((data, peer))
            case .unavailable: break
            }
        }

        var peers: Set<UUID> { lock.withLock { live } }
        var count: Int { lock.withLock { connections } }
        var received: Int { lock.withLock { inbox.count } }

        func got(_ data: Data, from peer: UUID) -> Bool {
            lock.withLock { inbox.contains { $0.0 == data && $0.1 == peer } }
        }
    }

    private func eventually(_ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(6)
        while !condition() && Date() < deadline { Thread.sleep(forTimeInterval: 0.015) }
        return condition()
    }

    private func discover(_ devices: [Device]) throws {
        XCTAssertTrue(eventually { devices.allSatisfy { $0.transport.loopbackRecord != nil } })
        let records = try devices.map { try XCTUnwrap($0.transport.loopbackRecord) }
        for device in devices {
            // Includes self and repeats to exercise simultaneous rediscovery.
            device.transport.discoverLoopback(records + records)
            device.transport.discoverLoopback(Array(records.reversed()))
        }
    }

    func testThreeDeviceLoopbackBroadcastTargetedSendAndMacLeaving() throws {
        let mac = Device(), phone = Device(), tablet = Device()
        let devices = [mac, phone, tablet]
        defer { devices.forEach { $0.transport.stop() } }
        let invitation = try SyncInvitation.create()
        for device in devices {
            try device.transport.start(SyncInvitation(paste: invitation.export()))
        }
        try discover(devices)
        XCTAssertTrue(eventually { devices.allSatisfy { $0.peers.count == 2 } })
        let greeting = Data("오늘 기록".utf8)
        try mac.transport.send(greeting)
        XCTAssertTrue(eventually { phone.got(greeting, from: mac.id) && tablet.got(greeting, from: mac.id) })
        let privateFrame = Data("Only for the tablet".utf8)
        try phone.transport.send(privateFrame, to: tablet.id)
        XCTAssertTrue(eventually { tablet.got(privateFrame, from: phone.id) })
        XCTAssertEqual(mac.received, 0)
        XCTAssertTrue(devices.allSatisfy { $0.count == 2 })
        mac.transport.stop()
        XCTAssertTrue(eventually { phone.peers == [tablet.id] && tablet.peers == [phone.id] })
        let afterLeaving = Data("Mac offline".utf8)
        try tablet.transport.send(afterLeaving, to: phone.id)
        XCTAssertTrue(eventually { phone.got(afterLeaving, from: tablet.id) })
        XCTAssertThrowsError(try phone.transport.send(greeting, to: mac.id))
        XCTAssertThrowsError(try mac.transport.send(greeting))
    }

    func testLoopbackReconnectRotationAndMaximumBody() throws {
        let a = Device(), b = Device()
        defer { a.transport.stop(); b.transport.stop() }
        let first = try SyncInvitation.create()
        try a.transport.start(first)
        try b.transport.start(first)
        try discover([a, b])
        XCTAssertTrue(eventually { a.peers == [b.id] && b.peers == [a.id] })
        a.transport.interruptLoopback(b.id)
        XCTAssertTrue(eventually { a.count == 2 && b.count == 2 })
        let full = Data(repeating: 0xAD, count: SyncTransport.maximumPayloadBytes)
        try b.transport.send(full, to: a.id)
        XCTAssertTrue(eventually { a.got(full, from: b.id) })
        XCTAssertThrowsError(try a.transport.send(Data()))
        XCTAssertThrowsError(try a.transport.send(full + Data([0])))
        let second = try SyncInvitation.create()
        try b.transport.start(second)
        try discover([a, b])
        XCTAssertTrue(eventually { a.peers.isEmpty })
        XCTAssertThrowsError(try a.transport.send(Data([1])))
        XCTAssertThrowsError(try b.transport.send(Data([1])))
        try a.transport.start(second)
        try discover([a, b])
        XCTAssertTrue(eventually { a.count == 3 && b.count == 3 })
        let fresh = Data("Rotated".utf8)
        try a.transport.send(fresh, to: b.id)
        XCTAssertTrue(eventually { b.got(fresh, from: a.id) })
    }
}
