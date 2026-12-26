import CoreGraphics
import Foundation
import ImageIO

/// An image held in memory as straight (non-premultiplied) sRGB floats, 0...1, four channels per pixel.
public struct RasterImage {
    public let width: Int
    public let height: Int
    /// RGBA, row-major, top row first.
    public var pixels: [Float]

    public init(width: Int, height: Int, pixels: [Float]) {
        precondition(pixels.count == width * height * 4)
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    public var count: Int { width * height }

    @inline(__always) public func rgb(_ i: Int) -> SIMD3<Float> {
        SIMD3(pixels[i * 4], pixels[i * 4 + 1], pixels[i * 4 + 2])
    }

    @inline(__always) public func alpha(_ i: Int) -> Float { pixels[i * 4 + 3] }
}

public enum RasterError: LocalizedError, CustomStringConvertible {
    case unreadable(URL)
    case cannotDraw
    case cannotWrite(URL, String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let url):
            return String(format: NSLocalizedString("Cannot read image: %@", comment: ""), url.lastPathComponent)
        case .cannotDraw:
            return NSLocalizedString("Cannot draw image", comment: "")
        case .cannotWrite(let url, let type):
            return String(format: NSLocalizedString("Cannot write %@ to %@", comment: ""), type, url.path)
        }
    }

    public var description: String { errorDescription ?? "" }
}

public extension RasterImage {
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    /// Loads any format ImageIO reads (JPEG, PNG, HEIC, AVIF, WebP, TIFF…), applies the EXIF orientation and
    /// converts to sRGB.
    static func load(_ url: URL) throws -> RasterImage {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else {
            throw RasterError.unreadable(url)
        }
        let w = props[kCGImagePropertyPixelWidth] as? Int ?? 0
        let h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        // The thumbnail API is the one ImageIO call that applies the orientation for us.
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(w, h, 1),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
            throw RasterError.unreadable(url)
        }
        return try RasterImage(cgImage: cg)
    }

    init(cgImage cg: CGImage) throws {
        let w = cg.width, h = cg.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = bytes.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: Self.sRGB,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { throw RasterError.cannotDraw }
        var px = [Float](repeating: 0, count: w * h * 4)
        for i in 0..<(w * h) {
            let a = Float(bytes[i * 4 + 3]) / 255
            if a > 0 {
                px[i * 4] = min(1, Float(bytes[i * 4]) / 255 / a)
                px[i * 4 + 1] = min(1, Float(bytes[i * 4 + 1]) / 255 / a)
                px[i * 4 + 2] = min(1, Float(bytes[i * 4 + 2]) / 255 / a)
            }
            px[i * 4 + 3] = a
        }
        self.init(width: w, height: h, pixels: px)
    }

    /// An 8-bit premultiplied sRGB CGImage of this raster.
    func makeCGImage() -> CGImage? {
        var bytes = [UInt8](repeating: 0, count: count * 4)
        for i in 0..<count {
            let a = max(0, min(1, pixels[i * 4 + 3]))
            for c in 0..<3 {
                bytes[i * 4 + c] = UInt8((max(0, min(1, pixels[i * 4 + c])) * a * 255).rounded())
            }
            bytes[i * 4 + 3] = UInt8((a * 255).rounded())
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: Self.sRGB, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
