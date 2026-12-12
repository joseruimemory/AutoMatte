import CoreGraphics
import XCTest
@testable import AutoMatteCore

/// A subject mask given by the test instead of Vision.
struct FakeMask: ForegroundMaskProvider {
    let make: (Int, Int) -> [Float]?
    func mask(for image: CGImage) throws -> [Float]? { make(image.width, image.height) }
}

enum Draw {
    /// Draws with Core Graphics (top-left origin) on a white canvas and returns the raster.
    static func image(_ w: Int, _ h: Int, background: CGColor = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
                      _ body: (CGContext) -> Void) -> RasterImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: RasterImage.sRGB,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setFillColor(background)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        body(ctx)
        return try! RasterImage(cgImage: ctx.makeImage()!)
    }

    static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }

    /// 1 inside the rectangles, 0 outside.
    static func mask(_ w: Int, _ h: Int, _ rects: [CGRect]) -> [Float] {
        var m = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w where rects.contains(where: { $0.contains(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)) }) {
                m[y * w + x] = 1
            }
        }
        return m
    }
}

enum Check {
    /// The four corners of the canvas are fully transparent.
    static func cornersClear(_ r: MatteResult, file: StaticString = #filePath, line: UInt = #line) {
        let img = r.image, w = img.width, h = img.height
        for i in [0, w - 1, (h - 1) * w, h * w - 1] {
            XCTAssertEqual(img.alpha(i), 0, "corner not transparent", file: file, line: line)
        }
    }

    /// Area on target (±0.5 %) unless the scale had to be capped.
    static func areaOnTarget(_ r: MatteResult, target: Double = 0.42, file: StaticString = #filePath, line: UInt = #line) {
        if r.flags.contains(.scaleLimited) {
            XCTAssertLessThan(r.area, target, "a capped scale must leave the area below target", file: file, line: line)
        } else {
            XCTAssertEqual(r.area, target, accuracy: target * 0.005, "area off target", file: file, line: line)
        }
    }

    /// No light (or dark) fringe: the mean luminance of the edge ring (0.1 < α < 0.9) is within 10 % of the solid
    /// pixels right next to it.
    static func noHalo(_ r: MatteResult, file: StaticString = #filePath, line: UInt = #line) {
        let img = r.image, w = img.width, h = img.height
        var ringSum: Float = 0, ringN = 0, inSum: Float = 0, inN = 0
        for y in 2..<(h - 2) {
            for x in 2..<(w - 2) {
                let i = y * w + x, a = img.alpha(i)
                if a > 0.1 && a < 0.9 {
                    ringSum += ColorMath.luma(img.rgb(i)); ringN += 1
                } else if a >= 0.99 {
                    var nearEdge = false
                    for dy in -2...2 { for dx in -2...2 where img.alpha(i + dy * w + dx) < 0.9 { nearEdge = true } }
                    if nearEdge { inSum += ColorMath.luma(img.rgb(i)); inN += 1 }
                }
            }
        }
        XCTAssertGreaterThan(ringN, 0, file: file, line: line)
        XCTAssertGreaterThan(inN, 0, file: file, line: line)
        let ring = ringSum / Float(ringN), inner = inSum / Float(inN)
        XCTAssertLessThanOrEqual(abs(ring - inner) / max(inner, 0.01), 0.10,
                                 "edge luminance \(ring) vs interior \(inner)", file: file, line: line)
    }

    /// Share of the given pixels (indices in the source image) that end fully opaque.
    static func opaqueShare(_ r: MatteResult, _ pixels: [Int]) -> Double {
        guard !pixels.isEmpty else { return 0 }
        return Double(pixels.filter { r.sourceAlpha[$0] >= 0.99 }.count) / Double(pixels.count)
    }
}
