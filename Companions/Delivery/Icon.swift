import AppKit

// Blue parcel with a folded paper band and a receipt check.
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
          colors: [color(0.01, 0.19, 0.37), color(0.02, 0.44, 0.54), color(0.3, 0.79, 0.74)],
          angle: 73, drop: 18, blur: 33, shade: .black.withAlphaComponent(0.24))
    func face(_ pairs: [(CGFloat, CGFloat)], _ fill: NSColor) {
        let p = NSBezierPath()
        for (idx, pair) in pairs.enumerated() {
            let point = NSPoint(x: pair.0, y: pair.1)
            if idx == 0 { p.move(to: point) } else { p.line(to: point) }
        }
        p.close()
        fill.setFill()
        fill.setStroke()
        p.lineJoinStyle = .round
        p.lineWidth = small ? 20 : 30
        p.stroke()
        p.fill()
    }
    face([(512,803),(774,673),(512,541),(250,673)], .white)
    face([(250,621),(486,499),(486,215),(250,350)], color(0.87,0.97,0.97))
    face([(538,499),(774,621),(774,350),(538,215)], color(0.55,0.86,0.9))
    face([(371,728),(438,761),(674,642),(607,609)], color(0.99,0.77,0.33))
    face([(607,529),(674,565),(674,461),(607,424)], color(0.99,0.65,0.15))
    let check = NSBezierPath()
    check.move(to: NSPoint(x: 296,y: 437))
    check.line(to: NSPoint(x: 359,y: 353))
    check.line(to: NSPoint(x: 439,y: 470))
    check.lineWidth = tiny ? 46 : 39
    check.lineCapStyle = .round
    check.lineJoinStyle = .round
    color(0.01,0.39,0.48).setStroke()
    check.stroke()
    try bitmap.representation(using: .png, properties: [:])!.write(to: url)
}

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("Usage: swift Icon.swift path/to/Delivery.iconset\n".utf8))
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
