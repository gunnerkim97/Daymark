import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Decoding and conversion belong on a background task. Only the resulting
/// bitmap is persisted. The original file and its location stay with the user.
public struct ProofRaster: Sendable {
    public let image: ProofImage
    public let width: Int
    public let height: Int

    public init(file: URL) throws {
        guard file.isFileURL, try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw DaymarkError("Choose a local image file.")
        }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let limit = 32 * 1024 * 1024
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        try self.init(data: data)
    }

    public init(data: Data) throws {
        let invalid = DaymarkError("Choose one PNG or JPEG up to 32 MB, 8,192 pixels per side and 25 megapixels.")
        guard !data.isEmpty, data.count <= 32 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let kind = CGImageSourceGetType(source) as String?,
              [UTType.png.identifier, UTType.jpeg.identifier].contains(kind),
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = properties[kCGImagePropertyPixelWidth] as? Int,
              let h = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...8192).contains(w), (1...8192).contains(h), w * h <= 25_000_000 else { throw invalid }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(w, h),
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let oriented = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              (oriented.width == w && oriented.height == h) || (oriented.width == h && oriented.height == w) else { throw invalid }
        try self.init(bitmap: oriented)
    }

    public init(bitmap: CGImage) throws {
        width = bitmap.width
        height = bitmap.height
        let bytes = NSMutableData()
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        guard (1...8192).contains(width), (1...8192).contains(height), width * height <= 25_000_000,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let writer = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil) else {
            throw DaymarkError("Could not prepare an image at this size.")
        }
        canvas.interpolationQuality = .none
        canvas.draw(bitmap, in: bounds)
        guard let result = canvas.makeImage() else { throw DaymarkError("Could not copy this image.") }
        CGImageDestinationAddImage(writer, result, nil)
        guard CGImageDestinationFinalize(writer), (1...ProofImage.byteLimit).contains(bytes.length) else {
            throw DaymarkError("The local PNG must fit within 16 MB. Try a smaller image.")
        }
        image = ProofImage(png: bytes as Data)
    }

    public func version(name: String, scale: Int) -> VisualProof.Version {
        .init(name: name, image: image, width: width, height: height, scale: scale)
    }
}

public extension ProofImage {
    func decode(against value: VisualProof.Version) throws -> CGImage {
        guard value.valid, value.id == id, png.count == value.bytes, fingerprint == value.hash,
              let source = CGImageSourceCreateWithData(png as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              properties[kCGImagePropertyPixelWidth] as? Int == value.width,
              properties[kCGImagePropertyPixelHeight] as? Int == value.height,
              let output = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
            throw DaymarkError("This image does not match its saved revision. Check your backup.")
        }
        return output
    }
}
