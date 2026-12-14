import XCTest
@testable import DaymarkCore

final class WidgetMosaicTests: XCTestCase {
    func testStandardLayoutsRetainTheirFrames() {
        let sizes: [WidgetSize] = [.wide, .standard, .standard, .standard, .wide, .wide, .standard]
        for width in [0.0, 270, 555, 556, 841, 842, 1127, 1128, 1350.5] {
            for expandLast in [true, false] {
                let layout = WidgetMosaic(width: width, sizes: sizes, expandLast: expandLast)
                let old = WidgetGrid(width: width, spans: sizes.map(\.columns), expandLast: expandLast)
                XCTAssertEqual(layout.columns, old.columns)
                XCTAssertEqual(layout.bands.count, old.rows.count)
                XCTAssertEqual(layout.height, Double(old.rows.count * 287 - 16))
                for (i, band) in layout.bands.enumerated() {
                    XCTAssertEqual(band.height, 271)
                    XCTAssertEqual(band.tiles.map(\.index), old.rows[i].map(\.index))
                    for (slot, tile) in zip(old.rows[i], band.tiles) {
                        XCTAssertEqual(layout.width(tile), old.width(for: slot), accuracy: 0.001)
                    }
                }
            }
        }
        XCTAssertEqual(WidgetMosaic(width: 650, sizes: []).height, 0)
    }

    func testTwoGlancesFitBesideStandardAndTallCards() {
        let mosaic = WidgetMosaic(width: 842, sizes: [.tall, .glance, .standard, .glance, .wide])
        XCTAssertEqual(mosaic.height, 558)
        XCTAssertEqual(mosaic.bands.count, 1)
        let cards = mosaic.bands.flatMap(\.tiles)
        XCTAssertEqual(cards.map(\.column), [0, 1, 2, 1, 1])
        XCTAssertEqual(cards.map(\.row), [0, 0, 0, 1, 2])
        XCTAssertEqual(cards.map { mosaic.x($0) }, [0, 286, 572, 286, 286])
        XCTAssertEqual(cards.map { mosaic.y($0) }, [0, 0, 0, 143.5, 287])
        XCTAssertEqual(cards.map { mosaic.width($0) }, [270, 270, 270, 270, 556])
        XCTAssertEqual(WidgetSize.glance.height * 2 + WidgetMosaic.gap, WidgetSize.standard.height)
        XCTAssertEqual(WidgetSize.wide.height * 2 + WidgetMosaic.gap, WidgetSize.large.height)
    }

    func testMixedLayoutsStayOrderedAndNeverOverlapAtBreakpoints() {
        var seed: UInt64 = 0xAC77240
        for count in 1...35 {
            let sizes = (0..<count).map { _ -> WidgetSize in
                seed = seed &* 6_364_136_223_846_793_005 &+ 1
                return WidgetSize.allCases[Int((seed >> 23) % 5)]
            }
            for width in [270.0, 555, 556, 841, 842, 1127, 1128, 1489.5] {
                let layout = WidgetMosaic(width: width, sizes: sizes)
                let tiles = layout.bands.flatMap(\.tiles)
                XCTAssertEqual(tiles.map(\.size), sizes)
                XCTAssertEqual(tiles.map(\.index), Array(sizes.indices))
                let origins = tiles.map { $0.row * layout.columns + $0.column }
                XCTAssertEqual(origins, origins.sorted())
                var levels = Array(repeating: 0, count: layout.columns)
                var start = 0
                for band in layout.bands {
                    XCTAssertEqual(band.start, start)
                    start += band.rows
                    for tile in band.tiles {
                        XCTAssertLessThanOrEqual(min(tile.size.columns, layout.columns), tile.span)
                        XCTAssertLessThanOrEqual(tile.column + tile.span, layout.columns)
                        XCTAssertLessThanOrEqual(layout.x(tile) + layout.width(tile), width + 0.001)
                        XCTAssertLessThanOrEqual(tile.row + tile.size.rows, start)
                        for x in tile.column..<(tile.column + tile.span) {
                            XCTAssertEqual(levels[x], tile.row)
                            levels[x] += tile.size.rows
                        }
                    }
                    if band.start != layout.bands.last?.start {
                        XCTAssertTrue(levels.allSatisfy { $0 == start })
                    }
                }
                XCTAssertEqual(layout.height, Double(start) * WidgetMosaic.pitch - WidgetMosaic.gap)
            }
        }
    }
}
