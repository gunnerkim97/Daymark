import CryptoKit
import Foundation

/// Geometry in PDF points from the centre of the upper-left target. This
/// block fits both stocks. A new layout needs a distinct format number.
public struct PaperReturnLayout: Sendable, Equatable {
    public static let format = 1
    public static let capacity = 12
    public static let block = CGSize(width: 508, height: 688)
    public static let points = [CGPoint.zero, CGPoint(x: 508, y: 0),
                                CGPoint(x: 508, y: 688), CGPoint(x: 0, y: 688)]
    public static let rings: [Double] = [22, 14, 6]
    public static let header = CGRect(x: 300, y: 42, width: 198, height: 18)
    public static let columns = 44
    public static let pitch = 4.5
    public static let rowPitch = 43.0

    public let token: UUID
    public let count: Int

    init(token: UUID, count: Int) {
        self.token = token
        self.count = count
    }

    public static func box(_ slot: Int) -> CGRect {
        CGRect(x: 17, y: 131 + rowPitch * Double(slot), width: 22, height: 22)
    }

    public static func stamp(_ slot: Int) -> CGRect {
        CGRect(x: 471, y: box(slot).midY - 4.5, width: 27, height: 9)
    }

    /// The header contains a random page ID, never task IDs, titles, dates or account details.
    /// Checksums detect reading errors. They do not authenticate a page.
    private var payload: [UInt8] {
        let version = (Self.format << 4) | count
        return [0xB2, UInt8(truncatingIfNeeded: version)] + withUnsafeBytes(of: token.uuid) { Array($0) }
    }

    public var headerBits: [Bool] {
        let bytes = payload + SHA256.hash(data: Data(payload)).prefix(4)
        return bytes.flatMap { byte in (0..<8).map { bit in byte & (0x80 >> bit) != 0 } }
    }

    /// A second marker beside every title rejects displaced rows and local
    /// folds. The fixed high and low cells provide local contrast references.
    public func stampBits(_ slot: Int) -> [Bool] {
        let digest = Array(SHA256.hash(data: Data(payload + [UInt8(truncatingIfNeeded: slot)])))
        let row = UInt8(truncatingIfNeeded: slot)
        return [true] + (0..<4).map { row & (1 << $0) != 0 } + [false, false]
            + (0..<4).map { digest[0] & (1 << $0) != 0 } + [true]
    }

    static func decode(_ bits: [Bool]) -> Self? {
        guard bits.count == 176 else { return nil }
        var bytes = [UInt8](repeating: 0, count: 22)
        for (index, bit) in bits.enumerated() where bit { bytes[index / 8] |= 0x80 >> (index % 8) }
        guard bytes[0] == 0xB2, Int(bytes[1] >> 4) == format else { return nil }
        let count = Int(bytes[1] & 15)
        guard (1...capacity).contains(count) else { return nil }
        let token = UUID(uuid: (bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8], bytes[9],
                                bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15], bytes[16], bytes[17]))
        let value = Self(token: token, count: count)
        return value.headerBits == bits ? value : nil
    }
}

/// Project a unit square onto a convex quadrilateral, then express input
/// coordinates in physical layout points. Clockwise in an image with y down.
struct PaperProjection {
    private let a, b, c, d, e, f, g, h: Double
    let corners: [CGPoint]

    init?(_ points: [CGPoint], width: Int, height: Int) {
        guard points.count == 4, points.allSatisfy({
            $0.x.isFinite && $0.y.isFinite && $0.x >= 0 && $0.x < Double(width) && $0.y >= 0 && $0.y < Double(height)
        }) else { return nil }
        var lengths = [Double]()
        for i in 0..<4 {
            let p = points[i], q = points[(i + 1) % 4], r = points[(i + 2) % 4]
            let u = q.x - p.x, v = q.y - p.y, x = r.x - q.x, y = r.y - q.y
            let span = hypot(u, v)
            // Angles outside about 36–144 degrees make sampling unreliable.
            guard span >= (i % 2 == 0 ? 320 : 440),
                  u * y - v * x > 0.59 * span * hypot(x, y) else { return nil }
            lengths.append(span)
        }
        let ratio = (lengths[0] + lengths[2]) / (lengths[1] + lengths[3])
        guard (0.49...1.06).contains(ratio) else { return nil }
        let p = points[0], q = points[1], r = points[2], s = points[3]
        let dx1 = q.x - r.x, dy1 = q.y - r.y
        let dx2 = s.x - r.x, dy2 = s.y - r.y
        let dx3 = p.x - q.x + r.x - s.x, dy3 = p.y - q.y + r.y - s.y
        let det = dx1 * dy2 - dx2 * dy1
        guard abs(det) > 1 else { return nil }
        g = (dx3 * dy2 - dx2 * dy3) / det
        h = (dx1 * dy3 - dx3 * dy1) / det
        guard [g, h, g + h].allSatisfy({ (-0.40...0.65).contains($0) }) else { return nil }
        a = q.x - p.x + g * q.x
        b = s.x - p.x + h * s.x
        c = p.x
        d = q.y - p.y + g * q.y
        e = s.y - p.y + h * s.y
        f = p.y
        corners = points
    }

    func project(_ x: Double, _ y: Double) -> CGPoint {
        let u = x / PaperReturnLayout.block.width, v = y / PaperReturnLayout.block.height
        let w = g * u + h * v + 1
        return CGPoint(x: (a * u + b * v + c) / w, y: (d * u + e * v + f) / w)
    }
}
