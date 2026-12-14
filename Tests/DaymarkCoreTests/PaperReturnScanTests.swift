import XCTest
import CoreGraphics
@testable import DaymarkCore

/// Independent grayscale drawing of printed geometry. Production import
/// also has an offscreen test that rasterizes the app's real PDF.
struct PaperFixtureImage {
    var width = 900
    var height = 1190
    var pixels: [UInt8]

    init(_ layout: PaperReturnLayout, testMarks: Bool = true,
         hiddenTarget: Int? = nil, omitBox: Int? = nil, wrongStamp: Int? = nil) throws {
        pixels = [UInt8](repeating: 255, count: width * height)
        try pixels.withUnsafeMutableBytes { pointer in
            let g = try XCTUnwrap(CGContext(data: pointer.baseAddress, width: 900, height: 1190,
                                           bitsPerComponent: 8, bytesPerRow: 900,
                                           space: CGColorSpaceCreateDeviceGray(),
                                           bitmapInfo: CGImageAlphaInfo.none.rawValue))
            g.translateBy(x: 0, y: 1190)
            g.scaleBy(x: 1, y: -1)
            g.translateBy(x: 69, y: 79)
            g.scaleBy(x: 1.5, y: 1.5)
            func ink(_ level: CGFloat = 0.05) {
                g.setFillColor(gray: level, alpha: 1)
                g.setStrokeColor(gray: level, alpha: 1)
            }
            for (index, point) in PaperReturnLayout.points.enumerated() where index != hiddenTarget {
                for (ring, size) in [22.0, 14.0, 6.0].enumerated() {
                    ink(ring == 1 ? 1 : 0.05)
                    g.fill(CGRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size))
                }
            }
            func code(_ bits: [Bool], at rect: CGRect, columns: Int) {
                ink()
                for i in bits.indices where bits[i] {
                    g.fill(CGRect(x: rect.minX + 4.5 * Double(i % columns), y: rect.minY + 4.5 * Double(i / columns),
                                  width: 4.5, height: 4.5))
                }
            }
            code(layout.headerBits, at: PaperReturnLayout.header, columns: 44)
            for i in 0..<layout.count {
                var bits = layout.stampBits(i)
                if wrongStamp == i { bits[4].toggle() }
                code(bits, at: PaperReturnLayout.stamp(i), columns: 6)
                guard i != omitBox else { continue }
                let rect = PaperReturnLayout.box(i)
                g.stroke(rect, width: 1.5)
                if !testMarks { continue }
                if i % 3 == 0 {
                    g.setLineWidth(2.6)
                    g.move(to: CGPoint(x: rect.minX + 3, y: rect.midY))
                    g.addLine(to: CGPoint(x: rect.midX - 2, y: rect.maxY - 4))
                    g.addLine(to: CGPoint(x: rect.maxX - 1, y: rect.minY + 2))
                    g.strokePath()
                } else if i % 3 == 1 {
                    ink(0.62)
                    g.fillEllipse(in: CGRect(x: rect.midX - 2, y: rect.midY - 2, width: 4, height: 4))
                }
            }
        }
    }

    func scan() throws -> PaperRaster { try PaperRaster(width: width, height: height, pixels: pixels) }

    func tilted() throws -> PaperRaster {
        var values = [UInt8](repeating: 250, count: pixels.count)
        // Inverse homography, synthetic shadow and deterministic sensor noise.
        for y in 0..<height {
            for x in 0..<width {
                let u = Double(x) - 450, v = Double(y) - 595
                let divisor = 1 + v * 0.000078
                let xx = Int((1.12 * u + 0.084 * v) / divisor + 450.5)
                let yy = Int((1.12 * v - 0.088 * u) / divisor + 595.5)
                if (0..<width).contains(xx), (0..<height).contains(yy) {
                    let noise = (x * 257 + y * 751 + x * y) % 15 - 7
                    let shadow = 43 * y / height
                    let gray = Int(pixels[yy * width + xx]) * (250 - shadow) / 255 + noise
                    values[y * width + x] = UInt8(clamping: gray)
                }
            }
        }
        return try PaperRaster(width: width, height: height, pixels: values)
    }
}

final class PaperReturnScanTests: XCTestCase {
    func testOpaqueHeaderRejectsEverySingleBitChange() throws {
        let token = UUID()
        let layout = PaperReturnLayout(token: token, count: 12)
        XCTAssertEqual(PaperReturnLayout.decode(layout.headerBits)?.token, token)
        for i in layout.headerBits.indices {
            var bits = layout.headerBits
            bits[i].toggle()
            XCTAssertNil(PaperReturnLayout.decode(bits))
        }
        XCTAssertNil(PaperReturnLayout.decode([]))
    }

    func testMarkedBlankAndSmudgedBoxesAcrossTwelveRows() throws {
        let layout = PaperReturnLayout(token: UUID(), count: 12)
        let image = try PaperFixtureImage(layout).scan()
        let scan = try image.read()
        XCTAssertEqual(scan.layout, layout)
        XCTAssertEqual(scan.boxes.map(\.mark), Array(repeating: [PaperScan.Mark.marked, .uncertain, .blank], count: 4).flatMap { $0 })
        XCTAssertEqual(scan.boxes[0].pixels.count, 90 * 90)
        XCTAssertNotEqual(scan.boxes[0].pixels, scan.boxes[2].pixels)
    }

    func testObliquePhotographWithNoiseAndShadow() throws {
        let layout = PaperReturnLayout(token: UUID(), count: 12)
        let image = try PaperFixtureImage(layout).tilted()
        let scan = try image.read()
        XCTAssertEqual(scan.layout, layout)
        XCTAssertEqual(scan.count(.marked), 4)
        XCTAssertEqual(scan.count(.uncertain), 4)
        XCTAssertEqual(scan.count(.blank), 4)
    }

    func testUpsideDownSheetAndManualChecks() throws {
        let layout = PaperReturnLayout(token: UUID(), count: 5)
        let original = try PaperFixtureImage(layout).scan()
        let rotated = try PaperRaster(width: original.width, height: original.height,
                                      pixels: Array(original.pixels.reversed()))
        let reading = try rotated.read()
        XCTAssertEqual(reading.layout, layout)
        XCTAssertEqual(try rotated.read(corners: reading.corners).boxes[0].mark, .marked)
        XCTAssertThrowsError(try original.read(corners: reading.corners))
        XCTAssertThrowsError(try rotated.read(corners: Array(reading.corners.reversed())))
        XCTAssertThrowsError(try rotated.read(corners: [.zero]))
        XCTAssertThrowsError(try rotated.read(corners: Array(repeating: CGPoint(x: Double.nan, y: 12), count: 4)))
    }

    func testSmallRingShapedCharactersDoNotCrowdOutTheTargets() throws {
        let layout = PaperReturnLayout(token: UUID(), count: 12)
        var fixture = try PaperFixtureImage(layout)
        for x in stride(from: 200, through: 700, by: 20) {
            for j in -6...6 {
                for i in -6...6 {
                    let radius = max(abs(i), abs(j))
                    if radius <= 1 || radius >= 5 { fixture.pixels[(j + 300) * fixture.width + i + x] = 20 }
                }
            }
        }
        let reading = try fixture.scan().read()
        XCTAssertEqual(reading.layout, layout)
        XCTAssertEqual(reading.count(.marked), 4)
    }

    func testManualApproximateTapsNeedTheRealMarkersAndCodes() throws {
        let layout = PaperReturnLayout(token: UUID(), count: 8)
        let source = try PaperFixtureImage(layout).scan()
        let near = [CGPoint(x: 76, y: 73), CGPoint(x: 826, y: 86),
                    CGPoint(x: 836, y: 1118), CGPoint(x: 74, y: 1105)]
        let reread = try source.read(corners: near)
        XCTAssertEqual(reread.layout, layout)
        XCTAssertEqual(reread.boxes.map(\.mark), try source.read().boxes.map(\.mark))
        XCTAssertThrowsError(try PaperFixtureImage(layout, hiddenTarget: 1).scan().read(corners: near))
        XCTAssertThrowsError(try PaperFixtureImage(layout, wrongStamp: 6).scan().read(corners: near))
        var unrelated = near
        unrelated[0] = CGPoint(x: 120, y: 120)
        XCTAssertThrowsError(try source.read(corners: unrelated))
    }

    func testSidewaysPageAndMirror() throws {
        let layout = PaperReturnLayout(token: UUID(), count: 7)
        let source = try PaperFixtureImage(layout)
        let w = source.width, h = source.height
        var rotated = source.pixels, mirrored = source.pixels
        for y in 0..<h {
            for x in 0..<w {
                rotated[x * h + h - 1 - y] = source.pixels[y * w + x]
                mirrored[y * w + w - 1 - x] = source.pixels[y * w + x]
            }
        }
        let reading = try PaperRaster(width: h, height: w, pixels: rotated).read()
        XCTAssertEqual(reading.layout, layout)
        XCTAssertEqual(reading.count(.uncertain), 2)
        XCTAssertEqual(reading.count(.marked), 3)
        XCTAssertThrowsError(try PaperRaster(width: w, height: h, pixels: mirrored).read())
    }

    func testFoldMissingBoxWrongPageAndBadInput() throws {
        let layout = PaperReturnLayout(token: UUID(), count: 4)
        XCTAssertThrowsError(try PaperFixtureImage(layout, hiddenTarget: 2).scan().read())
        XCTAssertThrowsError(try PaperFixtureImage(layout, omitBox: 2).scan().read())
        XCTAssertThrowsError(try PaperFixtureImage(layout, wrongStamp: 1).scan().read())
        XCTAssertThrowsError(try PaperRaster(width: 400, height: 600, pixels: Array(repeating: 255, count: 240000)).read())
        XCTAssertThrowsError(try PaperRaster(width: 400, height: 600, pixels: Array(repeating: 0, count: 240000)).read())
        XCTAssertThrowsError(try PaperRaster(width: Int.max, height: Int.max, pixels: []))
        XCTAssertThrowsError(try PaperRaster(width: 600, height: 650, pixels: [0, 1]))
    }
}
