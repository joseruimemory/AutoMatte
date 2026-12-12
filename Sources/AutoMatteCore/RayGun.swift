import Foundation

/// The ray gun: one click takes away a piece of background the automatic cut left behind, and an Option-click
/// brings back a piece it took away by mistake (Rui, 12-Dec-2026: «a app podia ter essa opção tipo usar raygun»).
public enum RayGun {
    /// Takes away the connected visible pixels within `tolerance` (ΔE, CIE76) of the colour at (x, y). The pixels
    /// left on its border get a soft edge against that colour, as in the automatic cut, so no light rim stays.
    /// `nil` when (x, y) is outside the image or already transparent.
    public static func zap(_ img: RasterImage, x: Int, y: Int, tolerance: Float) -> RasterImage? {
        let w = img.width, h = img.height, n = w * h
        guard x >= 0, y >= 0, x < w, y < h, img.alpha(y * w + x) > 0 else { return nil }
        let region = flood(from: y * w + x, in: img, tolerance: tolerance) { img.alpha($0) > 0 }
        // A shot that would take everything (a click on an object of one flat colour) is not a shot.
        guard (0..<n).contains(where: { !region[$0] && img.alpha($0) > 0.02 }) else { return nil }
        var out = img
        for i in 0..<n where region[i] { out.pixels[i * 4 + 3] = 0 }

        // The band: what stays, up to 2 px from what went (JPEG edges are about that soft).
        var band = [Bool](repeating: false, count: n)
        for i in 0..<n where region[i] {
            let px = i % w, py = i / w
            let inside = px > 0 && px < w - 1 && py > 0 && py < h - 1
                && region[i - 1] && region[i + 1] && region[i - w] && region[i + w]
            if inside { continue }
            for dy in -2...2 {
                for dx in -2...2 {
                    let xx = px + dx, yy = py + dy
                    guard xx >= 0, yy >= 0, xx < w, yy < h else { continue }
                    let j = yy * w + xx
                    if !region[j] && img.alpha(j) > 0 { band[j] = true }
                }
            }
        }
        let shot = img.rgb(y * w + x)
        for i in 0..<n where band[i] {
            let px = i % w, py = i / w
            // F: the object, from the solid pixels past the band; B: what went, next to this pixel.
            guard let f = Edges.nearestMean(img, x: px, y: py, where: { !region[$0] && !band[$0] && img.alpha($0) >= 0.999 })
            else { continue }
            let b = Edges.nearestMean(img, x: px, y: py, where: { region[$0] }) ?? shot
            let d = f - b
            let dd = (d * d).sum()
            guard dd > 0.02 else { continue }   // object and background too alike to tell apart: the edge stays hard
            let p = img.rgb(i)
            let a = max(0, min(1, ((p - b) * d).sum() / dd))
            var c: SIMD3<Float> = f
            if a >= 0.5 { c = (p - (1 - a) * b) / a }
            c = c.clamped(lowerBound: SIMD3<Float>(repeating: 0), upperBound: SIMD3<Float>(repeating: 1))
            out.pixels[i * 4] = c.x
            out.pixels[i * 4 + 1] = c.y
            out.pixels[i * 4 + 2] = c.z
            out.pixels[i * 4 + 3] = min(img.alpha(i), a)
        }
        return out
    }

    /// Brings back, from `backdrop` (the photo in the cut-out's geometry), the connected pixels around (x, y) that
    /// are not fully there and whose photo colour is within `tolerance` of the colour at (x, y). `nil` when (x, y) is
    /// outside the image, the sizes differ, or the pixel is already fully there.
    public static func restore(_ img: RasterImage, backdrop: RasterImage, x: Int, y: Int, tolerance: Float) -> RasterImage? {
        let w = img.width, h = img.height
        guard backdrop.width == w, backdrop.height == h, x >= 0, y >= 0, x < w, y < h, img.alpha(y * w + x) < 1 else {
            return nil
        }
        let region = flood(from: y * w + x, in: backdrop, tolerance: tolerance) { img.alpha($0) < 1 }
        var out = img
        for i in 0..<(w * h) where region[i] {
            let c = backdrop.rgb(i)
            out.pixels[i * 4] = c.x
            out.pixels[i * 4 + 1] = c.y
            out.pixels[i * 4 + 2] = c.z
            out.pixels[i * 4 + 3] = 1
        }
        return out
    }

    /// Cuts to the object's edges again after a shot took part of it away, with nothing around it; the backdrop is
    /// cut the same way, so the two keep lining up.
    public static func retrim(_ img: RasterImage, backdrop: RasterImage?) -> (image: RasterImage, backdrop: RasterImage?) {
        let alpha = (0..<img.count).map { img.alpha($0) }
        guard let box = Normalizer.boundingBox(alpha, width: img.width, height: img.height),
              box.width < img.width || box.height < img.height else { return (img, backdrop) }
        let cut = Normalizer.trim(cut: img, box: box, maxSide: Int.max).image
        let back = backdrop.flatMap { b in
            b.width == img.width && b.height == img.height ? Normalizer.trim(cut: b, box: box, maxSide: Int.max).image : nil
        }
        return (cut, back)
    }

    /// The 4-connected pixels from `start` that `allowed` lets in and whose colour in `img` is within `tolerance`
    /// of the colour at `start`.
    static func flood(from start: Int, in img: RasterImage, tolerance: Float, allowed: (Int) -> Bool) -> [Bool] {
        let w = img.width, n = img.count
        let seed = ColorMath.lab(img.rgb(start))
        var region = [Bool](repeating: false, count: n)
        region[start] = true
        var stack = [start]
        while let i = stack.popLast() {
            let x = i % w
            for j in [x > 0 ? i - 1 : -1, x < w - 1 ? i + 1 : -1, i - w, i + w] where j >= 0 && j < n && !region[j] {
                if allowed(j) && ColorMath.lab(img.rgb(j)).distance(to: seed) < tolerance {
                    region[j] = true
                    stack.append(j)
                }
            }
        }
        return region
    }
}
