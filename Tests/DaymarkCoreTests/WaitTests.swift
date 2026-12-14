import XCTest
@testable import DaymarkCore

final class WaitTests: XCTestCase {
    private func workspace() throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try Database(url: folder.appendingPathComponent("Waiting.sqlite"))
    }

    func testCycleSampleApprovalAndRevision() throws {
        let board = try WaitBoard.example()
        let proof = board.items[0].id, cover = board.items[1].id, title = board.items[2].id
        let original = try board.analysis()
        XCTAssertEqual(original.loops, [[proof, cover, title]])
        XCTAssertEqual(original.rows(.ready).count, 0)
        XCTAssertEqual(original.released(byAlternativeFor: cover).count, 3)
        XCTAssertThrowsError(try board.applying(.record(cover, using: nil)))
        let chosen = try board.applying(.alternative(cover, sample: "Approved draft"))
        XCTAssertEqual(try board.analysis().rows(.ready).count, 0)
        let preview = try chosen.analysis()
        XCTAssertEqual(preview.rows(.ready).map(\.id), [cover])
        XCTAssertEqual(preview.rounds[proof], 2)
        XCTAssertEqual(preview.rounds[title], 3)
        XCTAssertTrue(preview.loops.isEmpty)
        let arrived = try chosen.applying(.record(cover, using: nil))
        XCTAssertEqual(try arrived.analysis().rows(.ready).map(\.id), [proof])
        let finished = try arrived.applying(.record(proof, using: nil)).applying(.record(title, using: nil))
        XCTAssertEqual(try finished.analysis().current.count, 4)
        let sample = try XCTUnwrap(chosen.items.last?.id)
        XCTAssertThrowsError(try finished.applying(.record(cover, using: nil)))
        let revision = try finished.applying(.record(cover, using: [sample]))
        XCTAssertEqual(try revision.analysis().stale, Set([proof, title]))
        XCTAssertEqual(try revision.analysis().rows(.ready).map(\.id), [proof])
        XCTAssertEqual(try revision.analysis().rows(.later).map(\.id), [title])
        XCTAssertEqual(try finished.analysis().invalidated(by: revision.analysis()).count, 2)
    }

    func testReportGapIsNotAClosedLoop() throws {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        let rows = [
            WaitItem(.init("Cover", alternatives: [[b], [c]]), id: a),
            WaitItem(.init("Proof", alternatives: [[a]]), id: b),
            WaitItem(.init("Outside", outside: true), id: c),
            WaitItem(.init("Inside"), id: d)
        ]
        let board = try WaitBoard("Close", items: rows)
        let view = try board.analysis()
        XCTAssertTrue(view.loops.isEmpty)
        XCTAssertEqual(view.states[c], .outside)
        XCTAssertEqual(view.rows(.unknown).map(\.id), [a, b])
        XCTAssertEqual(view.rows(.ready).map(\.id), [d])
        let next = try board.applying(.record(c, using: nil)).analysis()
        XCTAssertEqual(next.rows(.ready).map(\.id), [a, d])
        XCTAssertEqual(next.rows(.later).map(\.id), [b])
    }

    func testUnrelatedLoopCannotHideTheSmallerClosedCore() throws {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID(), e = UUID()
        let board = try WaitBoard("Wait", items: [
            WaitItem(.init("A", alternatives: [[b]]), id: a),
            WaitItem(.init("B", alternatives: [[a, c]]), id: b),
            WaitItem(.init("C", alternatives: [[a], [d]]), id: c),
            WaitItem(.init("D", alternatives: [[e]]), id: d),
            WaitItem(.init("E", alternatives: [[d]]), id: e)
        ])
        let view = try board.analysis()
        XCTAssertEqual(view.loops.count, 2)
        XCTAssertEqual(view.group(a).map(\.id), [a, b])
        XCTAssertEqual(view.group(e).map(\.id), [d, e])
        XCTAssertEqual(view.states[c], .behind)
        XCTAssertTrue(view.released(byAlternativeFor: a).map(\.id).contains(c))
    }

    func testAlternativePreservesOtherBoundReceipt() throws {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        let board = try WaitBoard("Series", items: [
            WaitItem(.init("A"), id: a), WaitItem(.init("B"), id: b), WaitItem(.init("C"), id: c),
            WaitItem(.init("D", alternatives: [[a, b], [c]]), id: d)
        ])
        let one = try board.applying(.record(a, using: nil))
        XCTAssertTrue(try one.analysis().readyOptions(d).isEmpty)
        let two = try one.applying(.record(b, using: nil))
        let recorded = try two.applying(.record(d, using: [a, b])).applying(.record(c, using: nil))
        XCTAssertTrue(try recorded.analysis().current.contains(d))
        XCTAssertTrue(try recorded.applying(.withdraw(c)).analysis().current.contains(d))
        let lost = try recorded.applying(.withdraw(a))
        XCTAssertEqual(try lost.analysis().states[d], .ready)
        XCTAssertTrue(try lost.analysis().stale.contains(d))
        XCTAssertThrowsError(try lost.applying(.record(d, using: [a, b])))
        let updated = try lost.applying(.record(d, using: [c]))
        XCTAssertTrue(try updated.analysis().current.contains(d))
        XCTAssertEqual(updated.item(d)?.receipt?.inputs.map(\.id), [c])
    }

    func testInvalidNamesBrokenRoutesAndReferences() throws {
        let a = UUID(), b = UUID()
        let board = try WaitBoard("This", items: [WaitItem(.init("One"), id: a), WaitItem(.init("Two"), id: b)])
        for bad in [
            WaitRequirement(" ONE "), .init("   "), .init("C", alternatives: [[]]),
            .init("Bad", alternatives: [[UUID()]]), .init("D", alternatives: [[a, a]]),
            .init("E", outside: true, alternatives: [[a]]), .init("F", alternatives: [[a,b],[b,a]])
        ] { XCTAssertThrowsError(try board.applying(.add(bad))) }
        XCTAssertThrowsError(try board.applying(.edit(b, .init("B", alternatives: [[b]]))))
        let after = try board.applying(.edit(b, .init("B", alternatives: [[a]])))
        XCTAssertThrowsError(try after.applying(.remove(a)))
        XCTAssertEqual(try after.applying(.remove(b)).items.count, 1)
    }

    func testRacingEditsClearReportsAndRejectStaleSaves() throws {
        let db = try workspace(), service = WaitService(db)
        let writer = WaitService(try Database(url: db.url))
        let board = try service.create(title: "Korean", deliveries: ["교정", "책 표지"])
        let id = board.items[0].id
        let changed = try writer.apply(.record(id, using: nil), to: board)
        XCTAssertThrowsError(try service.apply(.rename("Conflicting"), to: board))
        XCTAssertThrowsError(try service.delete(board))
        XCTAssertThrowsError(try service.issue(id, on: board))
        XCTAssertEqual(try db.get(WaitBoard.self, id: board.id), changed)
        let updated = try service.apply(.edit(id, .init("New proof")), to: changed)
        XCTAssertNil(updated.item(id)?.receipt)
        try service.delete(updated)
        XCTAssertNil(try db.get(WaitBoard.self, id: board.id))
    }

    func testOneReportPerTicketAndNoAutomaticApproval() throws {
        let db = try workspace(), service = WaitService(db)
        let board = try service.create(title: "Team", deliveries: ["Poster", "Copy"])
        let id = board.items[0].id
        let invite = try service.issue(id, on: board)
        func status() throws -> WaitAvailability {
            try service.status(board: board.id, delivery: id, ticket: invite.ticket)
        }
        XCTAssertTrue(try status().canReportDelivery)
        XCTAssertThrowsError(try service.status(board: board.id, delivery: board.items[1].id, ticket: invite.ticket))
        XCTAssertThrowsError(try service.report(board: board.id, delivery: id, ticket: invite.ticket,
                                                revision: board.revision, signal: .delivered))
        let revision = try status().revision
        try service.report(board: board.id, delivery: id, ticket: invite.ticket, revision: revision, signal: .delivered)
        XCTAssertThrowsError(try status())
        XCTAssertThrowsError(try service.report(board: board.id, delivery: id, ticket: invite.ticket,
                                                revision: revision, signal: .waiting))
        let pending = try XCTUnwrap(db.get(WaitBoard.self, id: board.id))
        XCTAssertNil(pending.item(id)?.receipt)
        XCTAssertEqual(pending.item(id)?.report?.signal, .delivered)
        XCTAssertThrowsError(try service.issue(id, on: pending))
        let signed = try service.apply(.accept(id), to: pending)
        XCTAssertEqual(try signed.analysis().states[id], .received)
        XCTAssertNil(signed.item(id)?.report)
    }

    func testChangedPrerequisiteStopsWorkerConfirmation() throws {
        let db = try workspace(), service = WaitService(db)
        let board = try service.create(title: "Project", example: true)
        let id = board.items[1].id
        let resolved = try service.apply(.alternative(id, sample: "Draft"), to: board)
        let sample = try XCTUnwrap(resolved.items.last?.id)
        let invitation = try service.issue(id, on: resolved)
        try service.report(board: board.id, delivery: id, ticket: invitation.ticket,
                           revision: invitation.revision, signal: .delivered)
        let pending = try XCTUnwrap(db.get(WaitBoard.self, id: board.id))
        let changed = try service.apply(.record(sample, using: nil), to: pending)
        XCTAssertThrowsError(try service.apply(.accept(id), to: pending))
        XCTAssertThrowsError(try service.apply(.accept(id), to: changed))
        XCTAssertNil(try service.apply(.dismiss(id), to: changed).item(id)?.report)
    }

    func testDisabledModuleDeniesWorkerAndSecondWindow() throws {
        struct Settings: Record {
            static let kind = "preferences"
            let id: UUID
            var disabled: [String]
        }
        let db = try workspace(), service = WaitService(db)
        let board = try service.create(title: "Closed", deliveries: ["A"])
        let id = board.items[0].id
        let invitation = try service.issue(id, on: board)
        let copy = try XCTUnwrap(db.get(WaitBoard.self, id: board.id))
        let flag = Settings(id: UUID(), disabled: ["waits"])
        try db.save(flag)
        XCTAssertThrowsError(try service.status(board: board.id, delivery: id, ticket: invitation.ticket))
        XCTAssertThrowsError(try service.apply(.add(.init("B")), to: copy))
        XCTAssertThrowsError(try service.delete(copy))
        XCTAssertEqual(try db.get(WaitBoard.self, id: board.id), copy)
    }

    // For every three-item board, walk complete legal histories. The oracle
    // has no waves, components, optimistic reachability or graph operations.
    func testAll216SmallBoardsAgainstPossibleDeliveryOrders() throws {
        let ids = [UUID(), UUID(), UUID()]
        var checked = 0
        for code in 0..<216 {
            let rules = [code % 6, (code / 6) % 6, code / 36]
            let list = (0..<3).map { i -> WaitItem in
                let x = ids[(i + 1) % 3], y = ids[(i + 2) % 3]
                let options: [[[UUID]]] = [[], [], [[x]], [[y]], [[x, y]], [[x], [y]]]
                return WaitItem(.init("Item \(i)", outside: rules[i] == 1,
                                      alternatives: options[rules[i]]), id: ids[i])
            }
            let board = try WaitBoard("Order \(code)", items: list)
            let view = try board.analysis()
            func reachable(_ done: Int, reports: Bool) -> Int {
                var result = done
                for i in 0..<3 where done & (1 << i) == 0 {
                    let x = (done & (1 << ((i + 1) % 3))) != 0
                    let y = (done & (1 << ((i + 2) % 3))) != 0
                    if [true, reports, x, y, x && y, x || y][rules[i]] {
                        result |= reachable(done | (1 << i), reports: reports)
                    }
                }
                return result
            }
            let counts = view.alternativeCounts()
            let plain = reachable(0, reports: false)
            let supplied = reachable(0, reports: true)
            for i in ids.indices {
                let mask = 1 << i, id = ids[i]
                XCTAssertEqual(view.rounds[id] != nil, plain & mask != 0)
                let state = try XCTUnwrap(view.states[id])
                XCTAssertEqual(state == .outside || state == .unknown, (supplied & ~plain & mask) != 0)
                XCTAssertEqual(state == .behind || state == .loop, supplied & mask == 0)
                XCTAssertEqual(state == .ready, rules[i] == 0)
                if plain & mask == 0 && rules[i] != 1 {
                    let freed = reachable(mask, reports: false) & ~plain
                    let expected = ids.indices.filter { freed & (1 << $0) != 0 }.map { ids[$0] }
                    XCTAssertEqual(view.released(byAlternativeFor: id).map(\.id), expected)
                    XCTAssertEqual(counts[id], expected.count)
                    let changed = try board.applying(.alternative(id, sample: "Stand-in")).analysis()
                    XCTAssertEqual(ids.filter { changed.rounds[$0] != nil && view.rounds[$0] == nil }, expected)
                }
            }
            for group in view.loops {
                XCTAssertTrue(group.count >= 2)
                for id in group {
                    let row = try XCTUnwrap(board.item(id))
                    XCTAssertFalse(row.requirement.alternatives.isEmpty)
                    XCTAssertTrue(row.requirement.alternatives.allSatisfy { $0.contains(where: group.contains) })
                }
            }
            if supplied != 7 { XCTAssertFalse(view.loops.isEmpty) }
            checked += 1
        }
        XCTAssertEqual(checked, 216)
    }

    func testLongChainInvalidatesEveryDependentReceiptAndSurvivesReopen() throws {
        let db = try workspace(), ids = (0..<WaitBoard.limit).map { _ in UUID() }
        let rows = ids.indices.map { i in
            WaitItem(.init("Proof \(i)", alternatives: i > 0 ? [[ids[i - 1]]] : []), id: ids[i])
        }
        var board = try WaitBoard("Long chain", items: rows.reversed())
        XCTAssertEqual(try board.analysis().rounds[ids[47]], WaitBoard.limit)
        XCTAssertTrue(try board.analysis().alternativeCounts().isEmpty)
        XCTAssertThrowsError(try board.applying(.add(.init("Extra"))))
        for id in ids { board = try board.applying(.record(id, using: nil)) }
        XCTAssertEqual(try board.analysis().current.count, 48)
        board = try board.applying(.record(ids[0], using: nil))
        try db.save(board)
        let copy = try XCTUnwrap(Database(url: db.url).get(WaitBoard.self, id: board.id))
        XCTAssertEqual(board, copy)
        let analysis = try copy.analysis()
        XCTAssertEqual(analysis.stale, Set(ids.dropFirst()))
        XCTAssertEqual(analysis.rows(.ready).map(\.id), [ids[1]])
        XCTAssertEqual(analysis.rows(.later).count, 46)
    }
}
