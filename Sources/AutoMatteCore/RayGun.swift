import CoreGraphics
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
    /// cut the same way, so the two keep lining up. `origin` is where the new image's top-left pixel was in `img`
    /// (zero when nothing was cut), so a point on `img` is at `point − origin` on the new image.
    public static func retrim(_ img: RasterImage, backdrop: RasterImage?)
        -> (image: RasterImage, backdrop: RasterImage?, origin: CGPoint) {
        let alpha = (0..<img.count).map { img.alpha($0) }
        guard let box = Normalizer.boundingBox(alpha, width: img.width, height: img.height),
              box.width < img.width || box.height < img.height else { return (img, backdrop, .zero) }
        let cut = Normalizer.trim(cut: img, box: box, maxSide: Int.max).image
        let back = backdrop.flatMap { b in
            b.width == img.width && b.height == img.height ? Normalizer.trim(cut: b, box: box, maxSide: Int.max).image : nil
        }
        return (cut, back, CGPoint(x: box.x0, y: box.y0))
    }

    /// Brush sizes, as in Raybox (S, M, L): the radius is a share of the cut-out's shorter side, never under 4 px.
    public enum BrushSize: Int, CaseIterable {
        case small, medium, large

        public var radiusFraction: Double {
            switch self {
            case .small: return 0.024
            case .medium: return 0.052
            case .large: return 0.105
            }
        }

        public func radius(width: Int, height: Int) -> Float {
            max(4, Float(radiusFraction) * Float(min(width, height)))
        }
    }

    /// The erase brush (Raybox, 19-Dec-2026): takes the cut-out away along the stroke, `points` in the image's pixels
    /// (pixel centres at +0.5), with a round brush of `radius` px and a 1.5 px soft edge. Each pixel takes the
    /// strongest touch of the whole stroke, so going over the same place twice does not eat further into the soft
    /// edge. `nil` when nothing changes, or when the stroke would take everything.
    public static func eraseBrush(_ img: RasterImage, points: [CGPoint], radius: Float) -> RasterImage? {
        let stroke = points.filter { $0.x.isFinite && $0.y.isFinite }
        guard !stroke.isEmpty, radius.isFinite, radius > 0 else { return nil }
        var strength = [Float](repeating: 0, count: img.count)
        applyStroke(stroke, width: img.width, height: img.height, radius: radius) { i, s in
            if s > strength[i] { strength[i] = s }
        }
        var out = img
        var changed = false
        for i in 0..<img.count where strength[i] > 0.004 {
            let old = img.alpha(i)
            guard old > 0.01 else { continue }
            let new = max(0, old * (1 - strength[i]))
            if old - new > 0.004 {
                out.pixels[i * 4 + 3] = new <= 0.02 ? 0 : new
                changed = true
            }
        }
        guard changed, (0..<out.count).contains(where: { out.alpha($0) > 0.02 }) else { return nil }
        return out
    }

    /// The restore brush (Raybox, 19-Dec-2026): paints the photo back from `backdrop` (the photo in the cut-out's
    /// geometry) along the stroke, up to the backdrop's own alpha. `nil` when the sizes differ or nothing changes.
    public static func restoreBrush(_ img: RasterImage, backdrop: RasterImage, points: [CGPoint], radius: Float) -> RasterImage? {
        let stroke = points.filter { $0.x.isFinite && $0.y.isFinite }
        guard !stroke.isEmpty, radius.isFinite, radius > 0,
              backdrop.width == img.width, backdrop.height == img.height else { return nil }
        var out = img
        var changed = false
        applyStroke(stroke, width: img.width, height: img.height, radius: radius) { i, s in
            let most = backdrop.alpha(i)
            guard most > 0.02 else { return }
            let old = out.alpha(i)
            let new = min(most, max(old, s))
            guard new > old + 0.004 else { return }
            let c = backdrop.rgb(i)
            out.pixels[i * 4] = c.x
            out.pixels[i * 4 + 1] = c.y
            out.pixels[i * 4 + 2] = c.z
            out.pixels[i * 4 + 3] = new
            changed = true
        }
        return changed ? out : nil
    }

    /// Calls `apply` with each pixel the round brush touches along the stroke (capsules between consecutive points,
    /// a disc for a single point) and how strongly: 1 within `radius − 1.5`, falling to 0 at `radius + 1.5`.
    static func applyStroke(_ points: [CGPoint], width w: Int, height h: Int, radius: Float,
                            feather: Float = 1.5, apply: (Int, Float) -> Void) {
        let outer = radius + feather, inner = max(0, radius - feather), outer2 = outer * outer
        func segment(_ ax: Float, _ ay: Float, _ bx: Float, _ by: Float) {
            let x0 = max(0, Int((min(ax, bx) - outer).rounded(.down))), x1 = min(w - 1, Int((max(ax, bx) + outer).rounded(.up)))
            let y0 = max(0, Int((min(ay, by) - outer).rounded(.down))), y1 = min(h - 1, Int((max(ay, by) + outer).rounded(.up)))
            guard x0 <= x1, y0 <= y1 else { return }
            let vx = bx - ax, vy = by - ay, len2 = vx * vx + vy * vy
            for y in y0...y1 {
                let py = Float(y) + 0.5
                for x in x0...x1 {
                    let px = Float(x) + 0.5
                    var dx = px - ax, dy = py - ay
                    if len2 >= 1e-4 {
                        let t = min(1, max(0, (dx * vx + dy * vy) / len2))
                        dx = px - (ax + t * vx)
                        dy = py - (ay + t * vy)
                    }
                    let d2 = dx * dx + dy * dy
                    guard d2 <= outer2 else { continue }
                    let d = d2.squareRoot()
                    let s = d <= inner ? 1 : min(1, max(0, (outer - d) / max(0.001, outer - inner)))
                    apply(y * w + x, s)
                }
            }
        }
        let p = points.map { (Float($0.x), Float($0.y)) }
        if p.count == 1 {
            segment(p[0].0, p[0].1, p[0].0, p[0].1)
        } else {
            for k in 0..<(p.count - 1) { segment(p[k].0, p[k].1, p[k + 1].0, p[k + 1].1) }
        }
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
