#if DEBUG
import AppKit
import DaymarkCore

enum PaperReturnMarking {
    /// Draw pen strokes on a rasterized copy of the *actual* generated PDF.
    /// Production reading has no synthetic marks or test image overrides.
    static func marked(_ proof: PaperReturnProof) throws -> PaperRaster {
        let pdf = try PaperReturnDocument(proof)
        let original = try PaperReturnFile.decode(pdf.bytes)
        var pixels = original.pixels
        let width = original.width, height = original.height
        let offset = PaperReturnDocument.offset(proof.page.stock)
        try pixels.withUnsafeMutableBytes { bytes in
            guard let draw = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                       bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                       bitmapInfo: CGImageAlphaInfo.none.rawValue) else { throw DaymarkError("Missing scan fixture.") }
            draw.translateBy(x: 0, y: CGFloat(height))
            draw.scaleBy(x: CGFloat(width) / proof.page.stock.points.width, y: -CGFloat(height) / proof.page.stock.points.height)
            draw.translateBy(x: offset.x, y: offset.y)
            draw.setLineCap(.round)
            for slot in proof.page.slots.indices {
                let rect = PaperReturnLayout.box(slot)
                if slot % 3 == 0 {
                    draw.setStrokeColor(gray: 0.08, alpha: 1)
                    draw.setLineWidth(2.25)
                    draw.move(to: CGPoint(x: rect.minX + 3, y: rect.midY))
                    draw.addLine(to: CGPoint(x: rect.midX - 2, y: rect.maxY - 4))
                    draw.addLine(to: CGPoint(x: rect.maxX + 1, y: rect.minY + 3))
                    draw.strokePath()
                } else if slot % 3 == 1 {
                    draw.setStrokeColor(gray: 0.55, alpha: 1)
                    draw.setLineWidth(1.25)
                    draw.move(to: CGPoint(x: rect.midX - 4, y: rect.midY))
                    draw.addLine(to: CGPoint(x: rect.midX, y: rect.midY + 4))
                    draw.strokePath()
                }
            }
        }
        return try PaperRaster(width: width, height: height, pixels: pixels)
    }
}
#endif
