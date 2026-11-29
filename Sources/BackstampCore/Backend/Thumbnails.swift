import Foundation
import CryptoKit
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers

public struct ThumbnailPaths: Sendable {
    public var small: URL
    public var large: URL
}

/// SHA-256 keyed thumbnail generation. Two sizes per photo: 400px (grid) and
/// 2560px (large tiles, preview). Both JPEG at 85% quality.
public enum Thumbnails {
    public static let smallPx = 400
    public static let largePx = 2560
    /// 65,535 is the hard maximum for JPEG; a TIFF beyond that is almost
    /// certainly corrupt rather than a real scan.
    public static let maxDimensionPx = 65_535

    public static func pathKey(_ filePath: String) -> String {
        let digest = SHA256.hash(data: Data(filePath.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func paths(for filePath: String, in thumbnailsDir: URL) -> ThumbnailPaths {
        let key = pathKey(filePath)
        return ThumbnailPaths(
            small: thumbnailsDir.appendingPathComponent("\(key)_small.jpg"),
            large: thumbnailsDir.appendingPathComponent("\(key)_large.jpg"))
    }

    public static func generate(filePath: String, thumbnailsDir: URL, exiftool: ExifToolProcess) throws -> ThumbnailPaths {
        let out = paths(for: filePath, in: thumbnailsDir)
        let fm = FileManager.default
        if fm.fileExists(atPath: out.small.path) && fm.fileExists(atPath: out.large.path) {
            return out
        }

        let file = URL(fileURLWithPath: filePath)
        let source = try loadSource(file: file, exiftool: exiftool)

        // Resize before applying orientation so the rotation copy is made at
        // 2560px rather than at the source's full size.
        var large = try resize(source: source, maxPixel: largePx)
        let orientation = (try? exiftool.readOrientation(file: file)) ?? 1
        large = applyOrientation(large, orientation)
        try saveJPEG(large, to: out.large)

        let small = downscale(large, maxPixel: smallPx)
        try saveJPEG(small, to: out.small)
        return out
    }

    // MARK: Source loading

    enum Source {
        case file(URL)
        case data(Data)
    }

    static func loadSource(file: URL, exiftool: ExifToolProcess) throws -> CGImageSource {
        let ext = file.pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg":
            return try imageSource(for: .file(file))
        case "tif", "tiff":
            // Try the embedded preview first — scanner TIFFs typically include a
            // JPEG preview and extracting it is orders of magnitude faster than
            // decoding the full multi-hundred-megapixel file.
            if let preview = try extractPreview(file: file, exiftool: exiftool) {
                return try imageSource(for: .data(preview))
            }
            return try imageSource(for: .file(file))
        default:
            // HEIC and all RAW formats: embedded preview is the only option.
            guard let preview = try extractPreview(file: file, exiftool: exiftool) else {
                throw ExifToolError("no embedded preview in \(file.path)")
            }
            return try imageSource(for: .data(preview))
        }
    }

    static func extractPreview(file: URL, exiftool: ExifToolProcess) throws -> Data? {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("backstamp-preview-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard try exiftool.extractPreview(file: file, output: tmp) else { return nil }
        return try Data(contentsOf: tmp)
    }

    static func imageSource(for source: Source) throws -> CGImageSource {
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        let src: CGImageSource?
        switch source {
        case .file(let url): src = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary)
        case .data(let data): src = CGImageSourceCreateWithData(data as CFData, options as CFDictionary)
        }
        guard let src, CGImageSourceGetCount(src) > 0 else {
            throw ExifToolError("decode: unrecognised image data")
        }
        if let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
            let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
            let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
            if w > maxDimensionPx || h > maxDimensionPx {
                throw ExifToolError("decode: image dimensions \(w)x\(h) exceed the supported maximum")
            }
        }
        return src
    }

    // MARK: Resizing

    /// Decode at no more than `maxPixel` on the longest edge, never upscaling and
    /// never applying the embedded orientation (that is done separately).
    static func resize(source: CGImageSource, maxPixel: Int) throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: false,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let img = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw ExifToolError("decode: could not create image")
        }
        return img
    }

    static func downscale(_ img: CGImage, maxPixel: Int) -> CGImage {
        let w = img.width, h = img.height
        let longest = max(w, h)
        if longest <= maxPixel { return img }
        let scale = Double(maxPixel) / Double(longest)
        let nw = max(1, Int((Double(w) * scale).rounded()))
        let nh = max(1, Int((Double(h) * scale).rounded()))
        return draw(img, size: CGSize(width: nw, height: nh)) { ctx in
            ctx.interpolationQuality = .high
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: nw, height: nh))
        } ?? img
    }

    static func draw(_ img: CGImage, size: CGSize, _ body: (CGContext) -> Void) -> CGImage? {
        let w = Int(size.width), h = Int(size.height)
        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        else { return nil }
        body(ctx)
        return ctx.makeImage()
    }

    /// Apply an EXIF orientation value (1–8) to the pixel data.
    static func applyOrientation(_ img: CGImage, _ orientation: Int) -> CGImage {
        switch orientation {
        case 2: return flipH(img)
        case 3: return rotate180(img)
        case 4: return flipV(img)
        case 5: return flipH(rotate90CW(img))
        case 6: return rotate90CW(img)
        case 7: return flipH(rotate90CCW(img))
        case 8: return rotate90CCW(img)
        default: return img
        }
    }

    static func rotate90CW(_ img: CGImage) -> CGImage {
        let w = CGFloat(img.width), h = CGFloat(img.height)
        return draw(img, size: CGSize(width: h, height: w)) { ctx in
            ctx.translateBy(x: 0, y: w)
            ctx.rotate(by: -.pi / 2)
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        } ?? img
    }

    static func rotate90CCW(_ img: CGImage) -> CGImage {
        let w = CGFloat(img.width), h = CGFloat(img.height)
        return draw(img, size: CGSize(width: h, height: w)) { ctx in
            ctx.translateBy(x: h, y: 0)
            ctx.rotate(by: .pi / 2)
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        } ?? img
    }

    static func rotate180(_ img: CGImage) -> CGImage {
        let w = CGFloat(img.width), h = CGFloat(img.height)
        return draw(img, size: CGSize(width: w, height: h)) { ctx in
            ctx.translateBy(x: w, y: h)
            ctx.rotate(by: .pi)
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        } ?? img
    }

    static func flipH(_ img: CGImage) -> CGImage {
        let w = CGFloat(img.width), h = CGFloat(img.height)
        return draw(img, size: CGSize(width: w, height: h)) { ctx in
            ctx.translateBy(x: w, y: 0)
            ctx.scaleBy(x: -1, y: 1)
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        } ?? img
    }

    static func flipV(_ img: CGImage) -> CGImage {
        let w = CGFloat(img.width), h = CGFloat(img.height)
        return draw(img, size: CGSize(width: w, height: h)) { ctx in
            ctx.translateBy(x: 0, y: h)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        } ?? img
    }

    static func saveJPEG(_ img: CGImage, to url: URL) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ExifToolError("create \(url.path): could not open destination")
        }
        let props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.85]
        CGImageDestinationAddImage(dest, img, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw ExifToolError("jpeg encode: failed to write \(url.path)")
        }
    }

    /// Write raw image bytes (e.g. a fetched map snapshot) as a JPEG file.
    public static func writeJPEG(cgImage: CGImage, to url: URL) throws {
        try saveJPEG(cgImage, to: url)
    }
}
