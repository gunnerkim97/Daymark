import AppKit

// Daymark's 824-point face, ocean colors and two paper versions. The
// opposing strokes follow the waves in Daymark's main application icon.
func render(pixels: Int, to url: URL) throws {
    let scale = CGFloat(pixels) / 1024
    let small = pixels <= 32
    let tiny = pixels == 16
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels,
        pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    let drawing = context.cgContext
    drawing.scaleBy(x: scale, y: scale)

    func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ opacity: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: opacity)
    }
    func layer(_ frame: CGRect, radius: CGFloat, colors: [NSColor], angle: CGFloat,
               drop: CGFloat, blur: CGFloat, shade: NSColor) {
        let path = NSBezierPath(roundedRect: frame, xRadius: radius, yRadius: radius)
        drawing.saveGState()
        drawing.setShadow(offset: CGSize(width: 0, height: -drop * scale),
                          blur: blur * scale, color: shade.cgColor)
        colors[0].setFill()
        path.fill()
        drawing.restoreGState()
        NSGradient(colors: colors)!.draw(in: path, angle: angle)
        NSColor.white.withAlphaComponent(0.25).setStroke()
        path.lineWidth = 4
        path.stroke()
    }
    layer(CGRect(x: 100, y: 100, width: 824, height: 824), radius: 192,
          colors: [color(0, 0.24, 0.33), color(0, 0.54, 0.59), color(0.35, 0.82, 0.81)],
          angle: 78, drop: 18, blur: 33, shade: .black.withAlphaComponent(0.24))
    drawing.saveGState()
    drawing.translateBy(x: small ? 432 : 449, y: small ? 598 : 570)
    drawing.rotate(by: .pi / 16)
    layer(CGRect(x: -227, y: -216, width: 454, height: 432), radius: 74,
          colors: [color(0.98, 0.55, 0.09), color(1, 0.72, 0.26), color(1, 0.91, 0.61)],
          angle: 98, drop: 16, blur: 24, shade: color(0, 0.16, 0.2, 0.36))
    drawing.restoreGState()
    // The 16 px front page starts on (5, 3). Both arrows land on
    // half-pixels there for crisp, single-pixel horizontal strokes.
    drawing.saveGState()
    drawing.translateBy(x: small ? 576 : 557, y: small ? 448 : 455)
    let paper = small ? CGRect(x: -256, y: tiny ? -256 : -224, width: 512, height: tiny ? 512 : 448)
                      : CGRect(x: -246, y: -222, width: 492, height: 444)
    layer(paper, radius: small ? 84 : 74,
          colors: [color(0.96, 0.94, 0.86), color(1, 0.99, 0.95), .white],
          angle: 106, drop: 18, blur: 33, shade: color(0, 0.18, 0.2, 0.38))

    for i in 0...1 {
        drawing.saveGState()
        if i == 1 { drawing.rotate(by: .pi) }
        let arrow = NSBezierPath()
        if small {
            let y: CGFloat = tiny ? 96 : 80
            arrow.move(to: CGPoint(x: -160, y: y))
            arrow.curve(to: CGPoint(x: 160, y: y),
                        controlPoint1: CGPoint(x: -42, y: y + (tiny ? 0 : 61)),
                        controlPoint2: CGPoint(x: 29, y: y - (tiny ? 0 : 24)))
            arrow.move(to: CGPoint(x: 96, y: y + 64))
            arrow.line(to: CGPoint(x: 160, y: y))
            arrow.line(to: CGPoint(x: 96, y: y - 64))
        } else {
            arrow.move(to: CGPoint(x: -142, y: 57))
            arrow.curve(to: CGPoint(x: 142, y: 76),
                        controlPoint1: CGPoint(x: -35, y: 147), controlPoint2: CGPoint(x: 24, y: 44))
            arrow.move(to: CGPoint(x: 71, y: 131))
            arrow.line(to: CGPoint(x: 142, y: 76))
            arrow.line(to: CGPoint(x: 87, y: 5))
        }
        arrow.lineCapStyle = .round
        arrow.lineJoinStyle = .round
        arrow.lineWidth = tiny ? 64 : (small ? 52 : 42)
        (i == 0 ? color(0, 0.35, 0.41) : color(0.06, 0.60, 0.63)).setStroke()
        arrow.stroke()
        drawing.restoreGState()
    }
    drawing.restoreGState()
    try bitmap.representation(using: .png, properties: [:])!.write(to: url)
}

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("Usage: swift Icon.swift path/to/Changes.iconset\n".utf8))
    exit(2)
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for density in [1, 2] {
        let suffix = density == 2 ? "@2x" : ""
        try render(pixels: points * density,
                   to: folder.appendingPathComponent("icon_\(points)x\(points)\(suffix).png"))
    }
}
