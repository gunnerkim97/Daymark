import AppKit

// A single geometric master, drawn at each pixel size. macOS icon artwork
// uses an 824 pt face in a 1024 pt canvas, leaving room for the drop shadow.
func draw(_ size: Int, to url: URL, mobile: Bool = false) throws {
    let scale = CGFloat(size) / 1024
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let ctx = context.cgContext
    ctx.scaleBy(x: scale, y: scale)
    let rect = mobile ? CGRect(x: 0, y: 0, width: 1024, height: 1024) : CGRect(x: 100, y: 100, width: 824, height: 824)
    let face = NSBezierPath(roundedRect: rect, xRadius: mobile ? 0 : 192, yRadius: mobile ? 0 : 192)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18 * scale), blur: 33 * scale, color: NSColor.black.withAlphaComponent(0.24).cgColor)
    NSColor.systemBlue.setFill()
    face.fill()
    ctx.restoreGState()
    NSGradient(colors: [
        NSColor(srgbRed: 0.13, green: 0.22, blue: 0.69, alpha: 1),
        NSColor(srgbRed: 0.24, green: 0.42, blue: 0.95, alpha: 1),
        NSColor(srgbRed: 0.45, green: 0.69, blue: 1, alpha: 1)
    ])!.draw(in: face, angle: 78)
    NSColor.white.withAlphaComponent(0.24).setStroke()
    face.lineWidth = 4
    face.stroke()
    let sun = NSBezierPath(ovalIn: NSRect(x: 505, y: 521, width: 259, height: 259))
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 10 * scale), blur: 77 * scale, color: NSColor.orange.withAlphaComponent(0.4).cgColor)
    NSColor.systemOrange.setFill()
    sun.fill()
    ctx.restoreGState()
    NSGradient(starting: NSColor(srgbRed: 1, green: 0.71, blue: 0.26, alpha: 1), ending: NSColor(srgbRed: 1, green: 0.9, blue: 0.59, alpha: 1))!.draw(in: sun, angle: 100)
    for i in 0...1 {
        let y = CGFloat(i * 140)
        let wave = NSBezierPath()
        wave.move(to: NSPoint(x: 257, y: 496 - y))
        wave.curve(to: NSPoint(x: 767, y: 504 - y), controlPoint1: NSPoint(x: 389, y: 653 - y), controlPoint2: NSPoint(x: 553, y: 306 - y))
        wave.lineCapStyle = .round
        wave.lineWidth = size <= 32 ? 77 : 68
        ctx.setShadow(offset: CGSize(width: 0, height: -9 * scale), blur: 13 * scale, color: NSColor.black.withAlphaComponent(0.12).cgColor)
        NSColor.white.withAlphaComponent(i == 0 ? 1 : 0.78).setStroke()
        wave.stroke()
    }
    NSGraphicsContext.restoreGraphicsState()
    if mobile {
        let solid = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                     samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: size * 3, bitsPerPixel: 24)!
        for row in 0..<size {
            let source = bitmap.bitmapData! + row * bitmap.bytesPerRow
            let target = solid.bitmapData! + row * solid.bytesPerRow
            for x in 0..<size {
                target[3*x] = source[4*x]
                target[3*x+1] = source[4*x+1]
                target[3*x+2] = source[4*x+2]
            }
        }
        try solid.representation(using: .png, properties: [:])!.write(to: url)
    } else {
        try bitmap.representation(using: .png, properties: [:])!.write(to: url)
    }
}

let base = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
if CommandLine.arguments.contains("--mobile") {
    try draw(1024, to: base.appendingPathComponent("Daymark.png"), mobile: true)
    exit(0)
}
for points in [16,32,128,256,512] {
    for factor in [1,2] {
        let suffix = factor == 2 ? "@2x" : ""
        try draw(points * factor, to: base.appendingPathComponent("icon_\(points)x\(points)\(suffix).png"))
    }
}
