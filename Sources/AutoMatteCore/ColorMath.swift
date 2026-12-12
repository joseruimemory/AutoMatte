import Foundation

/// CIELAB (D65) and the CIE76 colour difference. Good enough to tell a background from an object;
/// the thresholds are set in these units.
public struct Lab: Equatable {
    public var l: Float
    public var a: Float
    public var b: Float

    public init(l: Float, a: Float, b: Float) {
        self.l = l
        self.a = a
        self.b = b
    }

    public var chroma: Float { (a * a + b * b).squareRoot() }

    @inline(__always) public func distance(to o: Lab) -> Float {
        let dl = l - o.l, da = a - o.a, db = b - o.b
        return (dl * dl + da * da + db * db).squareRoot()
    }
}

public enum ColorMath {
    @inline(__always) static func linear(_ c: Float) -> Float {
        c <= 0.04045 ? c / 12.92 : powf((c + 0.055) / 1.055, 2.4)
    }

    @inline(__always) static func f(_ t: Float) -> Float {
        t > 0.008856 ? cbrtf(t) : (7.787 * t + 16.0 / 116.0)
    }

    /// sRGB (0...1, gamma-encoded) to Lab D65.
    public static func lab(_ rgb: SIMD3<Float>) -> Lab {
        let r = linear(rgb.x), g = linear(rgb.y), b = linear(rgb.z)
        let x = (0.4124564 * r + 0.3575761 * g + 0.1804375 * b) / 0.95047
        let y = (0.2126729 * r + 0.7151522 * g + 0.0721750 * b)
        let z = (0.0193339 * r + 0.1191920 * g + 0.9503041 * b) / 1.08883
        let fx = f(x), fy = f(y), fz = f(z)
        return Lab(l: 116 * fy - 16, a: 500 * (fx - fy), b: 200 * (fy - fz))
    }

    /// Lab for every pixel of an image.
    public static func labPlane(_ img: RasterImage) -> [Lab] {
        [Lab](unsafeUninitializedCapacity: img.count) { buf, n in
            let base = buf.baseAddress!
            let w = img.width
            DispatchQueue.concurrentPerform(iterations: img.height) { y in
                for x in 0..<w {
                    let i = y * w + x
                    (base + i).initialize(to: lab(img.rgb(i)))
                }
            }
            n = img.count
        }
    }

    /// Relative luminance used for the halo checks (Rec. 709 on gamma-encoded values, as a viewer perceives it).
    @inline(__always) public static func luma(_ rgb: SIMD3<Float>) -> Float {
        0.2126 * rgb.x + 0.7152 * rgb.y + 0.0722 * rgb.z
    }
}
