import Foundation
import CoreGraphics

/// Integer coordinates refer to the top-left of the oriented image. Right
/// and bottom edges are exclusive. Round outwards to include the same pixels
/// when switching between scale factors.
public struct ProofRegion: Codable, Equatable, Sendable {
    public let x: Int
    public let y: Int
    public let width: Int
    public let height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public func fits(width w: Int, height h: Int) -> Bool {
        x >= 0 && y >= 0 && x < w && y < h && width > 0 && height > 0 && width <= w - x && height <= h - y
    }

    public func scaled(from original: Int, to new: Int) -> Self? {
        guard (1...4).contains(original), (1...4).contains(new), fits(width: 32768, height: 32768) else { return nil }
        let left = x * new / original
        let top = y * new / original
        let right = ((x + width) * new + original - 1) / original
        let bottom = ((y + height) * new + original - 1) / original
        return Self(x: left, y: top, width: right - left, height: bottom - top)
    }

    public static func drawing(from: CGPoint, to: CGPoint, display: CGRect, width w: Int, height h: Int) -> Self? {
        guard display.width > 0, display.height > 0, w > 0, h > 0, w <= 32768, h <= 32768,
              from.x.isFinite, from.y.isFinite, to.x.isFinite, to.y.isFinite else { return nil }
        func x(_ location: CGPoint) -> CGFloat { min(1, max(0, (location.x-display.minX)/display.width)) * CGFloat(w) }
        func y(_ location: CGPoint) -> CGFloat { min(1, max(0, (location.y-display.minY)/display.height)) * CGFloat(h) }
        let left = Int(floor(min(x(from), x(to)))), right = Int(ceil(max(x(from), x(to))))
        let top = Int(floor(min(y(from), y(to)))), bottom = Int(ceil(max(y(from), y(to))))
        guard right > left && bottom > top else { return nil }
        return Self(x: left, y: top, width: right-left, height: bottom-top)
    }

    public func frame(in display: CGRect, pixelWidth w: Int, pixelHeight h: Int) -> CGRect {
        guard fits(width: w, height: h) else { return .zero }
        let sx = display.width / CGFloat(w)
        let sy = display.height / CGFloat(h)
        return CGRect(x: display.minX + sx * CGFloat(x), y: display.minY + sy * CGFloat(y),
                      width: sx * CGFloat(width), height: sy * CGFloat(height))
    }
}
