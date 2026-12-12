import CoreGraphics
import Foundation

// The stages of the matte, each small enough to test on its own.

enum Background {
    struct Ring {
        /// Mean sRGB colour of the ring pixels that agree with the dominant colour.
        let color: SIMD3<Float>
        /// Share of the ring within tolerance of that colour.
        let share: Float
    }

    /// Looks at the outer ring of the image: if almost all of it is one colour, that colour is the background.
    static func classify(_ img: RasterImage, lab: [Lab], ringWidth: Int, tolerance: Float) -> Ring {
        let w = img.width, h = img.height
        var idx: [Int] = []
        idx.reserveCapacity(2 * ringWidth * (w + h))
        for y in 0..<h {
            for x in 0..<w where x < ringWidth || y < ringWidth || x >= w - ringWidth || y >= h - ringWidth {
                idx.append(y * w + x)
            }
        }
        func median(_ v: [Float]) -> Float { let s = v.sorted(); return s[s.count / 2] }
        let ref = Lab(l: median(idx.map { lab[$0].l }), a: median(idx.map { lab[$0].a }), b: median(idx.map { lab[$0].b }))
        var sum = SIMD3<Float>(0, 0, 0), inliers = 0
        for i in idx where lab[i].distance(to: ref) < tolerance {
            sum += img.rgb(i)
            inliers += 1
        }
        let color = inliers > 0 ? sum / Float(inliers) : SIMD3<Float>(1, 1, 1)
        return Ring(color: color, share: Float(inliers) / Float(max(idx.count, 1)))
    }
}

enum FloodFill {
    /// Everything the background cannot reach from the border, walking only through pixels within `tolerance`
    /// of the background colour. White inside the object stays, because the walk never gets there.
    static func foreground(lab: [Lab], width w: Int, height h: Int, background: Lab, tolerance: Float) -> [Bool] {
        let n = w * h
        var reached = [Bool](repeating: false, count: n)
        var queue: [Int] = []
        queue.reserveCapacity(n / 2)
        func seed(_ i: Int) {
            if !reached[i] && lab[i].distance(to: background) < tolerance {
                reached[i] = true
                queue.append(i)
            }
        }
        for x in 0..<w { seed(x); seed((h - 1) * w + x) }
        for y in 0..<h { seed(y * w); seed(y * w + w - 1) }
        var head = 0
        while head < queue.count {
            let i = queue[head]
            head += 1
            let x = i % w, y = i / w
            if x > 0 { seed(i - 1) }
            if x < w - 1 { seed(i + 1) }
            if y > 0 { seed(i - w) }
            if y < h - 1 { seed(i + w) }
        }
        return reached.map { !$0 }
    }
}

enum Shadow {
    /// Neutral pixels darker than the background (but not by more than `tolerance` in L*) that touch the
    /// background, directly or through other such pixels. These are what a cast shadow looks like; whether they
    /// go is decided against the subject mask, because a silver or grey object looks the same.
    static func connectedCandidates(lab: [Lab], foreground fg: [Bool], width w: Int, height h: Int,
                                    background bg: Lab, maxChroma: Float, tolerance: Float) -> [Bool] {
        let n = w * h
        var candidate = [Bool](repeating: false, count: n)
        for i in 0..<n where fg[i] {
            let p = lab[i]
            candidate[i] = p.chroma < maxChroma && p.l < bg.l && p.l > bg.l - tolerance
        }
        var connected = [Bool](repeating: false, count: n)
        var queue: [Int] = []
        for i in 0..<n where candidate[i] {
            let x = i % w, y = i / w
            let touches = (x > 0 && !fg[i - 1]) || (x < w - 1 && !fg[i + 1]) || (y > 0 && !fg[i - w]) || (y < h - 1 && !fg[i + w])
            if touches { connected[i] = true; queue.append(i) }
        }
        var head = 0
        while head < queue.count {
            let i = queue[head]
            head += 1
            let x = i % w, y = i / w
            for j in [x > 0 ? i - 1 : -1, x < w - 1 ? i + 1 : -1, y > 0 ? i - w : -1, y < h - 1 ? i + w : -1]
            where j >= 0 && candidate[j] && !connected[j] {
                connected[j] = true
                queue.append(j)
            }
        }
        return connected
    }
}

enum Morphology {
    /// Drops specks: connected pieces smaller than 1 % of the largest piece (and never below 64 px).
    static func keepSignificantComponents(_ m: [Bool], width w: Int, height h: Int) -> [Bool] {
        let n = w * h
        var label = [Int32](repeating: -1, count: n)
        var sizes: [Int] = []
        var queue: [Int] = []
        for s in 0..<n where m[s] && label[s] < 0 {
            let id = Int32(sizes.count)
            label[s] = id
            queue.removeAll(keepingCapacity: true)
            queue.append(s)
            var head = 0
            while head < queue.count {
                let i = queue[head]
                head += 1
                let x = i % w, y = i / w
                for j in [x > 0 ? i - 1 : -1, x < w - 1 ? i + 1 : -1, y > 0 ? i - w : -1, y < h - 1 ? i + w : -1]
                where j >= 0 && m[j] && label[j] < 0 {
                    label[j] = id
                    queue.append(j)
                }
            }
            sizes.append(queue.count)
        }
        guard let largest = sizes.max() else { return m }
        let minimum = max(64, largest / 100)
        return (0..<n).map { m[$0] && sizes[Int(label[$0])] >= minimum }
    }

    /// Square erosion: a pixel stays only if every pixel within `radius` is set. The image border does not erode.
    static func erode(_ m: [Bool], width w: Int, height h: Int, radius r: Int) -> [Bool] {
        var rows = m
        for y in 0..<h {
            for x in 0..<w where m[y * w + x] {
                for d in -r...r where x + d >= 0 && x + d < w && !m[y * w + x + d] { rows[y * w + x] = false; break }
            }
        }
        var out = rows
        for y in 0..<h {
            for x in 0..<w where rows[y * w + x] {
                for d in -r...r where y + d >= 0 && y + d < h && !rows[(y + d) * w + x] { out[y * w + x] = false; break }
            }
        }
        return out
    }

    /// `base` plus the parts of `extra` that touch it, directly or through other `extra` pixels.
    static func addConnected(_ extra: [Bool], to base: [Bool], width w: Int, height h: Int) -> [Bool] {
        var out = base
        var queue: [Int] = []
        for i in 0..<(w * h) where extra[i] && !base[i] {
            let x = i % w, y = i / w
            if (x > 0 && base[i - 1]) || (x < w - 1 && base[i + 1]) || (y > 0 && base[i - w]) || (y < h - 1 && base[i + w]) {
                out[i] = true
                queue.append(i)
            }
        }
        var head = 0
        while head < queue.count {
            let i = queue[head]
            head += 1
            let x = i % w, y = i / w
            for j in [x > 0 ? i - 1 : -1, x < w - 1 ? i + 1 : -1, y > 0 ? i - w : -1, y < h - 1 ? i + w : -1]
            where j >= 0 && extra[j] && !out[j] {
                out[j] = true
                queue.append(j)
            }
        }
        return out
    }
}

enum Edges {
    /// Soft, clean edges for a hard mask on a known background colour B (refined locally from the pixels just
    /// outside the mask).
    ///
    /// Each edge pixel I is a mix of the object colour F (taken from the solid pixels next to it) and B, so its
    /// coverage is the projection α = (I − B)·(F − B) / |F − B|², and its true colour is C = (I − (1 − α)·B) / α
    /// (the background taken out, so no white fringe on a dark page). Where α is small, C is unreliable and F is used.
    /// Where F is too close to B to tell them apart (a white object on white), the hard mask is kept as it is.
    /// `excluded` pixels (the cast shadow taken out) never come back.
    static func matte(_ img: RasterImage, mask m: [Bool], excluded: [Bool], background b: SIMD3<Float>) -> RasterImage {
        let w = img.width, h = img.height, n = w * h
        var solid = [Bool](repeating: false, count: n)
        for y in 0..<h {
            for x in 0..<w where m[y * w + x] {
                var all = true
                for dy in -2...2 {
                    for dx in -2...2 {
                        let xx = x + dx, yy = y + dy
                        if xx >= 0, yy >= 0, xx < w, yy < h, !m[yy * w + xx] { all = false }
                    }
                }
                solid[y * w + x] = all
            }
        }
        var out = img
        for i in 0..<n { out.pixels[i * 4 + 3] = m[i] ? 1 : 0 }
        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x
                let touchesMask = (x > 0 && m[i - 1]) || (x < w - 1 && m[i + 1]) || (y > 0 && m[i - w]) || (y < h - 1 && m[i + w])
                let inBand = m[i] ? !solid[i] : (!excluded[i] && touchesMask)
                guard inBand, let f = nearestMean(img, x: x, y: y, where: { solid[$0] }) else { continue }
                // What is really behind this pixel: usually the background, but next to a removed shadow it is
                // the shadow's grey, and taking white out of it would leave a light rim.
                let b = nearestMean(img, x: x, y: y, where: { !m[$0] }) ?? b
                let d = f - b
                let dd = (d * d).sum()
                guard dd > 0.02 else { continue }
                let p = img.rgb(i)
                var a = max(0, min(1, ((p - b) * d).sum() / dd))
                if !m[i] { a = min(a, 0.5) }
                var c = a >= 0.5 ? (p - (1 - a) * b) / a : f
                c = c.clamped(lowerBound: SIMD3(repeating: 0), upperBound: SIMD3(repeating: 1))
                out.pixels[i * 4] = c.x
                out.pixels[i * 4 + 1] = c.y
                out.pixels[i * 4 + 2] = c.z
                out.pixels[i * 4 + 3] = a
            }
        }
        return out
    }

    /// Mean colour of the matching pixels in the nearest ring around (x, y), radius 1 to 4, that has any.
    static func nearestMean(_ img: RasterImage, x: Int, y: Int, where match: (Int) -> Bool) -> SIMD3<Float>? {
        let w = img.width, h = img.height
        for r in 1...4 {
            var sum = SIMD3<Float>(0, 0, 0), count = 0
            for dy in -r...r {
                for dx in -r...r where abs(dx) == r || abs(dy) == r {
                    let xx = x + dx, yy = y + dy
                    guard xx >= 0, yy >= 0, xx < w, yy < h else { continue }
                    let j = yy * w + xx
                    if match(j) { sum += img.rgb(j); count += 1 }
                }
            }
            if count > 0 { return sum / Float(count) }
        }
        return nil
    }
}

enum Normalizer {
    struct Box { let x0, y0, x1, y1: Int; var width: Int { x1 - x0 + 1 }; var height: Int { y1 - y0 + 1 } }

    static func boundingBox(_ alpha: [Float], width w: Int, height h: Int) -> Box? {
        var x0 = w, y0 = h, x1 = -1, y1 = -1
        for y in 0..<h {
            for x in 0..<w where alpha[y * w + x] > 0.02 {
                x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
            }
        }
        return x1 < 0 ? nil : Box(x0: x0, y0: y0, x1: x1, y1: y1)
    }

    /// Crops to the box and keeps the photo's own pixels: never enlarged (that adds no detail), only made smaller
    /// when the longest side passes `maxSide`. `opaque` sets every alpha to 1 (the photo itself, for the ray gun).
    static func trim(cut: RasterImage, box: Box, maxSide: Int, opaque: Bool = false) -> (image: RasterImage, scale: Double) {
        let row = box.width * 4
        var crop = [Float](repeating: 0, count: box.height * row)
        for y in box.y0...box.y1 {
            let from = (y * cut.width + box.x0) * 4, to = (y - box.y0) * row
            crop[to..<(to + row)] = cut.pixels[from..<(from + row)]
        }
        if opaque { for i in stride(from: 3, to: crop.count, by: 4) { crop[i] = 1 } }
        let cropped = RasterImage(width: box.width, height: box.height, pixels: crop)
        let longest = max(box.width, box.height)
        guard longest > maxSide else { return (cropped, 1) }
        let k = Double(maxSide) / Double(longest)
        let dw = max(1, Int((Double(box.width) * k).rounded())), dh = max(1, Int((Double(box.height) * k).rounded()))
        guard let cg = cropped.makeCGImage(),
              let ctx = CGContext(data: nil, width: dw, height: dh, bitsPerComponent: 8, bytesPerRow: dw * 4,
                                  space: RasterImage.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return (cropped, 1)
        }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: dw, height: dh))
        guard let out = ctx.makeImage(), let raster = try? RasterImage(cgImage: out) else { return (cropped, 1) }
        return (raster, k)
    }

    /// Crops to the box, scales so that Σα covers `targetArea` of the canvas (k = √(A·N²/Σα)), and centres.
    /// If that scale would break the minimum margin, the scale is capped and `limited` is set.
    static func place(cut: RasterImage, box: Box, options o: MatteOptions) -> (image: RasterImage, scale: Double, limited: Bool) {
        let side = Double(o.canvasSize)
        var sum = 0.0, cx = 0.0, cy = 0.0
        var crop = [Float](repeating: 0, count: box.width * box.height * 4)
        for y in box.y0...box.y1 {
            for x in box.x0...box.x1 {
                let i = y * cut.width + x, j = (y - box.y0) * box.width + (x - box.x0)
                for c in 0..<4 { crop[j * 4 + c] = cut.pixels[i * 4 + c] }
                let a = Double(cut.pixels[i * 4 + 3])
                sum += a
                cx += a * (Double(x - box.x0) + 0.5)
                cy += a * (Double(y - box.y0) + 0.5)
            }
        }
        let cropped = RasterImage(width: box.width, height: box.height, pixels: crop)
        var k = (o.targetArea * side * side / max(sum, 1)).squareRoot()
        let room = side * (1 - 2 * o.minMargin)
        var limited = false
        if Double(box.width) * k > room || Double(box.height) * k > room {
            k = min(room / Double(box.width), room / Double(box.height))
            limited = true
        }
        let dw = Double(box.width) * k, dh = Double(box.height) * k
        var left = (side - dw) / 2, top = (side - dh) / 2
        if o.centering == .centroid, sum > 0 {
            left = side / 2 - cx / sum * k
            top = side / 2 - cy / sum * k
            left = min(max(left, side * o.minMargin), side - side * o.minMargin - dw)
            top = min(max(top, side * o.minMargin), side - side * o.minMargin - dh)
        }
        let n = o.canvasSize
        guard let cg = cropped.makeCGImage(),
              let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: RasterImage.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return (cropped, k, limited)
        }
        ctx.interpolationQuality = .high
        // Core Graphics counts y from the bottom.
        ctx.draw(cg, in: CGRect(x: left, y: side - top - dh, width: dw, height: dh))
        guard let out = ctx.makeImage(), let raster = try? RasterImage(cgImage: out) else { return (cropped, k, limited) }
        return (raster, k, limited)
    }
}

enum Faces {
    /// Calls `body` with each pixel whose centre lies inside the convex quadrilateral `q` (either winding) and at
    /// least `inset` pixels from each of its edges, so that a face's outline never takes a sliver of the background
    /// with it. No array of pixels: a face can be tens of millions of them.
    static func forEach(inside q: [CGPoint], width w: Int, height h: Int, inset: Double, _ body: (Int) -> Void) {
        guard q.count == 4 else { return }
        // The winding: positive area means the inside is to the left of each edge.
        var area2 = 0.0
        for k in 0..<4 { area2 += q[k].x * q[(k + 1) % 4].y - q[(k + 1) % 4].x * q[k].y }
        guard abs(area2) > 1 else { return }
        let sign: Double = area2 > 0 ? 1 : -1
        let edges = (0..<4).map { k -> (a: CGPoint, dx: Double, dy: Double, len: Double) in
            let a = q[k], b = q[(k + 1) % 4]
            let dx = b.x - a.x, dy = b.y - a.y
            return (a, dx, dy, max(1e-9, (dx * dx + dy * dy).squareRoot()))
        }
        let x0 = max(0, Int(q.map(\.x).min()!)), x1 = min(w - 1, Int(q.map(\.x).max()!.rounded(.up)))
        let y0 = max(0, Int(q.map(\.y).min()!)), y1 = min(h - 1, Int(q.map(\.y).max()!.rounded(.up)))
        guard x0 <= x1, y0 <= y1 else { return }
        for y in y0...y1 {
            let cy = Double(y) + 0.5
            for x in x0...x1 {
                let cx = Double(x) + 0.5
                var inside = true
                for e in edges where sign * (e.dx * (cy - e.a.y) - e.dy * (cx - e.a.x)) / e.len < inset {
                    inside = false
                    break
                }
                if inside { body(y * w + x) }
            }
        }
    }
}
