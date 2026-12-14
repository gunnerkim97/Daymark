import AppKit
import DaymarkCore
import ImageIO
import UniformTypeIdentifiers

/// Read an explicitly selected local file once. Keep the decoded pixels
/// and box crops in memory only, with no external URL requests.
enum PaperReturnFile {
    static let allowed: [UTType] = [.png, .jpeg, .heic, .tiff, .pdf]
    static let byteLimit = 40 * 1024 * 1024
    static let dimension = 2100
    private static let gray = CGColorSpaceCreateDeviceGray()
    private static var failed: DaymarkError {
        DaymarkError("Choose one checklist as a JPEG, PNG, HEIC, TIFF or single-page PDF up to 40 MiB.")
    }

    static func read(_ url: URL) throws -> PaperRaster {
        guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost" else { throw failed }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let fd = url.withUnsafeFileSystemRepresentation { path in
            path.map { Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC) } ?? -1
        }
        guard fd >= 0 else { throw failed }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var status = stat()
        guard fstat(fd, &status) == 0, status.st_mode & S_IFMT == S_IFREG,
              status.st_size > 0, status.st_size <= byteLimit,
              let data = try handle.read(upToCount: byteLimit + 1), data.count == status.st_size else { throw failed }
        return try decode(data)
    }

    static func decode(_ data: Data) throws -> PaperRaster {
        try Task.checkCancellation()
        guard !data.isEmpty, data.count <= byteLimit else { throw failed }
        if data.starts(with: "%PDF-".utf8) { return try pdf(data) }
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions),
              let type = CGImageSourceGetType(source),
              allowed.dropLast().contains(where: { $0.identifier == (type as String) }),
              CGImageSourceGetCount(source) == 1,
              let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, sourceOptions) as? [CFString: Any],
              let w = metadata[kCGImagePropertyPixelWidth] as? Int,
              let h = metadata[kCGImagePropertyPixelHeight] as? Int,
              (350...18_000).contains(w), (350...18_000).contains(h), w * h <= 65_000_000 else { throw failed }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: dimension,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw failed }
        return try draw(width: image.width, height: image.height) { context, rect in
            context.draw(image, in: rect)
        }
    }

    private static func pdf(_ data: Data) throws -> PaperRaster {
        guard let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider), !document.isEncrypted, document.numberOfPages == 1,
              let page = document.page(at: 1) else { throw failed }
        let box = page.getBoxRect(.cropBox)
        guard (60...10_000).contains(box.width), (60...10_000).contains(box.height) else { throw failed }
        let ratio = Double(dimension) / max(box.width, box.height)
        let sideways = page.rotationAngle % 180 != 0
        let width = Int((sideways ? box.height : box.width) * ratio)
        let height = Int((sideways ? box.width : box.height) * ratio)
        return try draw(width: width, height: height) { context, rect in
            // Quartz may centre a small page at 1:1. Scale explicitly so
            // every box is sampled at scanner resolution on either stock.
            let sheet = CGRect(x: 0, y: 0, width: sideways ? box.height : box.width,
                               height: sideways ? box.width : box.height)
            context.scaleBy(x: rect.width / sheet.width, y: rect.height / sheet.height)
            context.concatenate(page.getDrawingTransform(.cropBox, rect: sheet, rotate: 0, preserveAspectRatio: true))
            context.drawPDFPage(page)
        }
    }

    private static func draw(width: Int, height: Int,
                             paint: (CGContext, CGRect) -> Void) throws -> PaperRaster {
        guard (350...dimension).contains(width), (350...dimension).contains(height) else { throw failed }
        var values = [UInt8](repeating: 255, count: width * height)
        try values.withUnsafeMutableBytes { data in
            guard let context = CGContext(data: data.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: gray, bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
                throw failed
            }
            context.interpolationQuality = .high
            paint(context, CGRect(x: 0, y: 0, width: width, height: height))
        }
        try Task.checkCancellation()
        return try PaperRaster(width: width, height: height, pixels: values)
    }

    static func bitmap(_ pixels: [UInt8], width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0, width <= 2400, height <= 2400, pixels.count == width * height,
              let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                       space: gray, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
