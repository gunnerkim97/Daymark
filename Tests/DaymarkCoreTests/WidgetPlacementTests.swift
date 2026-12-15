import XCTest
@testable import DaymarkCore

final class WidgetPlacementTests: XCTestCase {
    func testEmptyPositionsKeepAutomaticExpansionAndManualCellsStayEmpty() throws {
        let sizes: [WidgetSize] = [.standard]
        let automatic = WidgetMosaic(width: 842, sizes: sizes, positions: [:], expandLast: true)
        XCTAssertEqual(automatic.bands.first?.tiles.first?.span, 3)
        let positions = [0: WidgetPosition(column: 1, row: 3)]
        let saved = try JSONEncoder().encode(positions)
        let restored = try JSONDecoder().decode([Int: WidgetPosition].self, from: saved)
        let manual = WidgetMosaic(width: 842, sizes: sizes, positions: restored, expandLast: true)
        XCTAssertEqual(manual.positions, positions)
        XCTAssertEqual(manual.bands.first?.tiles.first?.span, 1)
        XCTAssertEqual(manual.height, 5 * WidgetMosaic.pitch - WidgetMosaic.gap)
        XCTAssertEqual(manual.bands.first?.start, 0)
    }

    func testPersistentScrollbarsKeepTheSameColumnsAndSnapTargets() {
        for width in [556.0, 842, 1128] {
            let grid = WidgetMosaic(width: width, sizes: [.standard, .large, .tall, .glance])
            let smaller = grid.fitting(width: width - 17)
            XCTAssertEqual(smaller.columns, grid.columns)
            XCTAssertEqual(smaller.positions, grid.positions)
            for tile in smaller.bands.flatMap(\.tiles) {
                XCTAssertLessThanOrEqual(smaller.x(tile) + smaller.width(tile), width - 17 + 0.001)
                XCTAssertEqual(smaller.target(for: tile.index, x: smaller.x(tile), y: smaller.y(tile)), grid.positions[tile.index])
            }
        }
    }

    func testFirstFitReservesLaterCardsAndRecoversInvalidPositions() {
        let sizes: [WidgetSize] = [.standard, .glance, .large, .wide, .glance, .glance]
        let saved = [
            1: WidgetPosition(column: .min, row: .max),
            2: WidgetPosition(column: 1, row: 0),
            3: WidgetPosition(column: 0, row: 3), // Overlaps the lower half of Large.
            4: WidgetPosition(column: .max, row: 0),
            5: WidgetPosition(column: 0, row: 0)
        ]
        let grid = WidgetMosaic(width: 842, sizes: sizes, positions: saved)
        XCTAssertEqual(grid.positions, [
            0: WidgetPosition(column: 0, row: 1),
            1: WidgetPosition(column: 0, row: 3),
            2: WidgetPosition(column: 1, row: 0),
            3: WidgetPosition(column: 0, row: 4),
            4: WidgetPosition(column: 2, row: 4),
            5: WidgetPosition(column: 0, row: 0)
        ])
        XCTAssertEqual(grid.bands.flatMap(\.tiles).map(\.index), [5, 2, 0, 1, 3, 4])
    }

    func testSparseBandsRetainHalfRowOffsetsInLazyStack() {
        let grid = WidgetMosaic(width: 556, sizes: [.tall, .standard, .glance, .glance], positions: [
            0: WidgetPosition(column: 0, row: 2),
            1: WidgetPosition(column: 1, row: 5),
            2: WidgetPosition(column: 0, row: 9),
            3: WidgetPosition(column: 1, row: 10)
        ])
        XCTAssertEqual(grid.bands.map(\.start), [0, 7, 10])
        XCTAssertEqual(grid.bands.map(\.rows), [7, 3, 1])
        var top = 0.0
        for band in grid.bands {
            XCTAssertEqual(top, Double(band.start) * WidgetMosaic.pitch)
            for tile in band.tiles {
                XCTAssertLessThanOrEqual(top, grid.y(tile))
                XCTAssertLessThanOrEqual(grid.y(tile) + tile.size.height, top + band.height)
            }
            top += band.height + WidgetMosaic.gap
        }
        XCTAssertEqual(grid.height, top - WidgetMosaic.gap)
    }

    func testSnapAndPlacementShareBounds() {
        let grid = WidgetMosaic(width: 842, sizes: [.large])
        XCTAssertEqual(grid.target(for: 0, x: 142, y: 71), WidgetPosition(column: 0, row: 0))
        XCTAssertEqual(grid.target(for: 0, x: 143, y: 72), WidgetPosition(column: 1, row: 1))
        let far = grid.target(for: 0, x: .greatestFiniteMagnitude, y: .greatestFiniteMagnitude)
        XCTAssertEqual(far, WidgetPosition(column: 1, row: 5))
        XCTAssertEqual(grid.placing(0, at: WidgetPosition(column: .max, row: .max)).positions[0], far)
        XCTAssertEqual(grid.target(for: 0, x: .nan, y: .infinity), grid.positions[0])
        XCTAssertEqual(grid.placing(-1, at: far).positions, grid.positions)
    }

    func testRepeatedMovesPastTheBottomRemainBoundedAndRestorable() {
        let sizes: [WidgetSize] = [.wide, .tall]
        var grid = WidgetMosaic(width: 555, sizes: sizes, positions: [0: WidgetPosition(column: 0, row: .max)])
        XCTAssertEqual(grid.positions[0], WidgetPosition(column: 0, row: 0))
        let far = WidgetPosition(column: .max, row: .max)
        for _ in 0..<300 { grid = grid.placing(1, at: far) }
        XCTAssertEqual(grid.placing(1, at: far).positions, grid.positions)
        XCTAssertEqual(grid.positions.count, 2)
        XCTAssertEqual(WidgetMosaic(width: 555, sizes: sizes, positions: grid.positions).positions, grid.positions)
    }

    func testDroppingOnEmptyCellsLeavesTheSourceVacantAndOthersUntouched() {
        let grid = WidgetMosaic(width: 842, sizes: [.standard, .standard, .standard])
        let destination = WidgetPosition(column: 2, row: 3)
        var expected = grid.positions
        expected[0] = destination
        let moved = grid.placing(0, at: destination)
        XCTAssertEqual(moved.positions, expected)
        let swap = moved.placing(0, at: WidgetPosition(column: 1, row: 0))
        XCTAssertEqual(swap.positions[1], destination)
        XCTAssertEqual(swap.positions[2], expected[2])
    }

    func testLargeCardExchangesWithBlockOfSmallerCards() {
        let sizes: [WidgetSize] = [.large, .tall, .standard, .glance, .glance, .wide]
        let grid = WidgetMosaic(width: 1128, sizes: sizes, positions: [
            0: WidgetPosition(column: 0, row: 0),
            1: WidgetPosition(column: 2, row: 0),
            2: WidgetPosition(column: 3, row: 0),
            3: WidgetPosition(column: 3, row: 2),
            4: WidgetPosition(column: 3, row: 3),
            5: WidgetPosition(column: 0, row: 5)
        ])
        let moved = grid.placing(0, at: WidgetPosition(column: 2, row: 0))
        XCTAssertEqual(moved.positions, [
            0: WidgetPosition(column: 2, row: 0),
            1: WidgetPosition(column: 0, row: 0),
            2: WidgetPosition(column: 1, row: 0),
            3: WidgetPosition(column: 1, row: 2),
            4: WidgetPosition(column: 1, row: 3),
            5: WidgetPosition(column: 0, row: 5)
        ])
        XCTAssertEqual(moved.placing(0, at: WidgetPosition(column: 0, row: 0)).positions, grid.positions)
    }

    func testMixedDropsKeepExactSpansAndSurviveReloadAtEveryBreakpoint() {
        let sizes = WidgetSize.allCases + WidgetSize.allCases.reversed()
        for width in [555.0, 556, 842, 1128] {
            let automatic = WidgetMosaic(width: width, sizes: sizes)
            var grid = WidgetMosaic(width: width, sizes: sizes, positions: automatic.positions)
            for step in 0..<60 {
                let index = step % sizes.count
                let target = grid.target(for: index, x: Double(step * 179 % 1150), y: Double(step * 317 % 3100))
                grid = grid.placing(index, at: target)
                XCTAssertEqual(grid.positions[index], target)
                XCTAssertEqual(grid.positions.count, sizes.count)
                var occupied = Set<WidgetPosition>()
                for tile in grid.bands.flatMap(\.tiles) {
                    XCTAssertEqual(tile.span, min(tile.size.columns, grid.columns))
                    XCTAssertLessThanOrEqual(tile.column + tile.span, grid.columns)
                    for column in tile.column..<(tile.column + tile.span) {
                        for row in tile.row..<(tile.row + tile.size.rows) {
                            XCTAssertTrue(occupied.insert(WidgetPosition(column: column, row: row)).inserted)
                        }
                    }
                }
                let restored = WidgetMosaic(width: width, sizes: sizes, positions: grid.positions)
                XCTAssertEqual(restored.positions, grid.positions)
            }
        }
    }
}
