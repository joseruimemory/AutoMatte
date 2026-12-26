import CoreGraphics
import Foundation

/// The result of cutting one image out and normalising it.
public struct MatteResult {
    public enum Mode: String, Codable {
        /// Plain (usually white) background: flood fill from the border, minus the cast shadow.
        case uniform
        /// Busy background: the subject mask alone.
        case subject
    }

    public enum Flag: String, Codable, CaseIterable, Comparable {
        /// Square canvas only: the object would not fit with the minimum margin, so it was scaled less than the target area asks.
        case scaleLimited
        /// The colour mask and the subject mask disagree by more than 25 % of the area.
        case masksDisagree
        /// The object touches more than 30 % of the original image's edge: part of it may be cut off.
        case touchesEdge
        /// No subject was found, so the shadow could not be told apart from a neutral object.
        case noSubject

        public static func < (a: Flag, b: Flag) -> Bool { a.rawValue < b.rawValue }
    }

    /// The cut-out, trimmed to the object or on the square canvas, straight alpha.
    public let image: RasterImage
    public let mode: Mode
    /// The detected background colour (sRGB, 0...1).
    public let background: SIMD3<Float>
    /// Σα over the image's pixels.
    public let area: Double
    /// Scale applied to the original pixels.
    public let scale: Double
    public let flags: Set<Flag>
    /// The final alpha at the original image's size, before cropping and scaling (for tests and diagnostics).
    public let sourceAlpha: [Float]
    public let sourceWidth: Int
    public let sourceHeight: Int
    /// The photo itself, opaque, in the cut-out's geometry: what the ray gun brings back from (trimmed layout only).
    public let backdrop: RasterImage?

    public var needsReview: Bool { !flags.isEmpty }
}

/// What the cut can fail with, in words for the user (the app's `.strings` tables give the PT-PT; the command-line
/// tool, which has no tables, prints the English). The wording is Raybox's.
public enum MatteError: LocalizedError, CustomStringConvertible {
    /// Nothing left to cut out: a plain wall, or no subject where only the subject mask can say.
    case nothingFound
    /// Vision itself failed where nothing else can stand in for it (Vision only, or a busy background).
    case visionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .nothingFound:
            return NSLocalizedString("No object found to cut out", comment: "")
        case .visionFailed(let reason):
            return String(format: NSLocalizedString("Visual analysis error: %@", comment: ""), reason)
        }
    }

    public var description: String { errorDescription ?? "" }
}

/// The hybrid matte: colour flood fill where the background is plain, the subject mask to take the
/// cast shadow out, and the subject mask alone where the background is busy.
public struct Matte {
    public var options: MatteOptions
    public var maskProvider: ForegroundMaskProvider

    public init(options: MatteOptions = MatteOptions(), maskProvider: ForegroundMaskProvider = VisionMaskProvider()) {
        self.options = options
        self.maskProvider = maskProvider
    }

    public func process(_ url: URL) throws -> MatteResult {
        try process(RasterImage.load(url))
    }

    public func process(_ source: RasterImage) throws -> MatteResult {
        let o = try options.validated()
        let w = source.width, h = source.height, n = source.count
        let lab = ColorMath.labPlane(source)

        // 1. What is the background? Plain when almost all the ring is one colour, or three of its sides are: an
        // object cut by one edge of the photo leaves the other three (Rui, 13-Dec-2026, 197326).
        let ring = Background.classify(source, lab: lab, ringWidth: 2, tolerance: o.ringTolerance, freeShare: o.uniformShare)
        let whole = ring.share >= o.uniformShare
        let free = whole ? [true, true, true, true] : ring.free(o.uniformShare)
        let freeSides = free.filter { $0 }.count
        // Vision only (Raybox's «AI subject»): the subject mask alone, whatever the background.
        let uniform = !o.visionOnly && (whole || freeSides >= 3)
        // At the default tolerance (8), adapt tightly to the background noise: pure white (noise ≈ 0) uses 1.5 ΔE so
        // the flood does not invade pale tinted lids, while noisy backgrounds rise automatically up to 8. Any explicit
        // user override (2...30, != 8) is honoured directly and monotonically with no dead zone or sudden cliff.
        let defaultBgTolerance = MatteOptions().backgroundTolerance
        let tolerance: Float = o.backgroundTolerance == defaultBgTolerance
            ? min(o.backgroundTolerance, max(1.5, 3 * ring.noise + 1.5))
            : o.backgroundTolerance

        // 2. The subject mask. If Vision itself fails, a plain background goes on with the colour cut alone (flagged
        // for a look, as without a subject); Vision only and a busy background have nothing else, and say so (Raybox).
        let photo = source.makeCGImage()
        var subject: [Float]?
        do {
            subject = try photo.flatMap { try maskProvider.mask(for: $0) }
        } catch {
            if !uniform { throw MatteError.visionFailed(error.localizedDescription) }
        }

        var flags = Set<MatteResult.Flag>()
        var cut = source
        if uniform {
            let bgLab = ColorMath.lab(ring.color)
            // The subject mask as a barrier for the flood (Raybox, 19-Dec-2026): where it is sure (0.65 or more), the
            // flood does not walk in, so a white cover face inside the subject stays. Only a mask that looks like a
            // subject (off the border, neither a speck nor the whole frame), and only up to ΔE 9: above that, an
            // explicit, aggressive tolerance means the colour flood should have the last word.
            let barrier: [Float]? = tolerance <= 9 ? subject.flatMap { Self.floodBarrier($0, width: w, height: h) } : nil
            var fg = FloodFill.foreground(lab: lab, width: w, height: h, background: bgLab, tolerance: tolerance, from: free,
                                          barrier: barrier)
            // What Vision itself said, before the faces: a big disagreement with the colour cut still asks for a look.
            let visionArea = subject?.reduce(0, +)
            // The flat faces of the box (Rui, 12-Dec-2026, 199200: the subject lifting took Superman in the cover art
            // for the subject): what the flood took from inside one (white clouds that run into the white background
            // at the box's edge) comes back, and nothing inside one is taken for a shadow. Only a face the colour cut
            // already mostly kept (65 %, and 70 % with the subject mask, as in Raybox since 19-Dec-2026; 80 % without
            // a mask): one that is mostly background is not the product's. Not a rectangle that runs into two edges
            // of the photo (its frame or corner), nor one that is nearly the whole photo; every face is judged on the
            // cut before any face was filled in. Up to ΔE 9 only, as the barrier. An improvement only: if the
            // detection fails, the cut goes on without it.
            if tolerance <= 9, let photo, let quads = try? maskProvider.faces(for: photo), !quads.isEmpty {
                let baseFg = fg, baseSubject = subject
                var restore: [[CGPoint]] = []
                for quad in quads where Faces.borderTouchCount(quad, width: w, height: h) <= 1 {
                    var total = 0, kept = 0, keptOrSubject = 0
                    Faces.forEach(inside: quad, width: w, height: h, inset: 2) { i in
                        total += 1
                        if baseFg[i] { kept += 1 }
                        if let s = baseSubject, baseFg[i] || s[i] >= 0.5 { keptOrSubject += 1 }
                    }
                    guard total > 0, Float(total) < 0.9 * Float(n) else { continue }
                    if baseSubject != nil {
                        guard Float(kept) >= 0.65 * Float(total), Float(keptOrSubject) >= 0.7 * Float(total) else { continue }
                    } else {
                        guard Float(kept) >= 0.8 * Float(total) else { continue }
                    }
                    restore.append(quad)
                }
                for quad in restore {
                    Faces.forEach(inside: quad, width: w, height: h, inset: 2) { i in
                        fg[i] = true
                        subject?[i] = 1
                    }
                }
            }
            var removed = [Bool](repeating: false, count: n)
            if let subject {
                // A noisy photo's shadow is grainy too: the grain limit rises with the background's own noise. A
                // shadow tolerance of 0 takes no shadow away.
                if o.shadowTolerance > 0.01 {
                    let shadow = Shadow.connectedCandidates(lab: lab, foreground: fg, width: w, height: h, background: bgLab,
                                                            maxChroma: o.shadowMaxChroma, tolerance: o.shadowTolerance,
                                                            maxRoughness: max(o.shadowMaxRoughness, 2.5 * ring.noise))
                    for i in 0..<n where shadow[i] && subject[i] < 0.5 {
                        fg[i] = false
                        removed[i] = true
                    }
                }
                // The flood takes away anything close to the background colour, so an almost white face (the
                // light top of a box) goes with it. Where the subject mask is sure, well inside its own soft
                // border, and the area touches what the colour kept, it comes back (0.7 and 1 px in from its edge
                // when the mask was a barrier, 0.9 and 2 px otherwise, as in Raybox).
                let core = Morphology.erode(subject.map { $0 >= (barrier != nil ? 0.7 : 0.9) }, width: w, height: h,
                                            radius: barrier != nil ? 1 : 2)
                fg = Morphology.addConnected(core, to: fg, width: w, height: h)
            } else {
                flags.insert(.noSubject)
            }
            fg = Morphology.keepSignificantComponents(fg, width: w, height: h)
            cut = Edges.matte(source, mask: fg, excluded: removed, background: ring.color)

            if let subjectArea = visionArea {
                let colourArea = fg.reduce(0) { $0 + ($1 ? 1 : 0) }
                if colourArea > 0, abs(Float(colourArea) - subjectArea) / Float(colourArea) > 0.25 {
                    flags.insert(.masksDisagree)
                }
            }
        } else {
            // A busy background, or Vision only: without a subject there is nothing to cut out.
            guard let subject else { throw MatteError.nothingFound }
            for i in 0..<n { cut.pixels[i * 4 + 3] = subject[i] }
            // Part of the border is plain: a subject mask that keeps much less than the colour does asks for a look
            // (197326 kept a fifth of the box, and nothing said so).
            if freeSides >= 2 {
                let fg = FloodFill.foreground(lab: lab, width: w, height: h, background: ColorMath.lab(ring.color),
                                              tolerance: tolerance, from: free)
                let colourArea = Float(fg.reduce(0) { $0 + ($1 ? 1 : 0) })
                if colourArea > 0, subject.reduce(0, +) < 0.75 * colourArea { flags.insert(.masksDisagree) }
            }
        }
        for i in 0..<n where cut.pixels[i * 4 + 3] <= 0.02 { cut.pixels[i * 4 + 3] = 0 }
        let alpha = (0..<n).map { cut.pixels[$0 * 4 + 3] }

        // 3. Does it run off the edge of the photo?
        var edge = 0, edgeOn = 0
        for x in 0..<w {
            edge += 2
            if alpha[x] > 0.5 { edgeOn += 1 }
            if alpha[(h - 1) * w + x] > 0.5 { edgeOn += 1 }
        }
        for y in 1..<(h - 1) {
            edge += 2
            if alpha[y * w] > 0.5 { edgeOn += 1 }
            if alpha[y * w + w - 1] > 0.5 { edgeOn += 1 }
        }
        if Double(edgeOn) / Double(edge) > 0.30 { flags.insert(.touchesEdge) }

        // 4. Crop to the object's edges, or scale it to the target area and centre it on the square canvas.
        guard let box = Normalizer.boundingBox(alpha, width: w, height: h) else { throw MatteError.nothingFound }
        let image: RasterImage, scale: Double, backdrop: RasterImage?
        switch o.layout {
        case .trimmed:
            (image, scale) = Normalizer.trim(cut: cut, box: box, maxSide: o.canvasSize)
            backdrop = Normalizer.trim(cut: source, box: box, maxSide: o.canvasSize, opaque: true).image
        case .square:
            let placed = Normalizer.place(cut: cut, box: box, options: o)
            if placed.limited { flags.insert(.scaleLimited) }
            (image, scale, backdrop) = (placed.image, placed.scale, nil)
        }

        var covered: Double = 0
        for i in 0..<image.count { covered += Double(image.alpha(i)) }

        return MatteResult(image: image, mode: uniform ? .uniform : .subject, background: ring.color,
                           area: covered / Double(image.count), scale: scale, flags: flags,
                           sourceAlpha: alpha, sourceWidth: w, sourceHeight: h, backdrop: backdrop)
    }

    /// The subject mask, when it can be a barrier for the flood: mostly off the photo's border (mean under 0.2) and
    /// covering between 0.5 % and 94 % of it. A mask over the whole frame, or a speck, is not.
    static func floodBarrier(_ subject: [Float], width w: Int, height h: Int) -> [Float]? {
        let n = w * h
        guard n > 0, subject.count == n else { return nil }
        var border: Float = 0, count = 0
        for x in 0..<w {
            border += subject[x] + subject[(h - 1) * w + x]
            count += 2
        }
        if h > 2 {
            for y in 1..<(h - 1) {
                border += subject[y * w] + subject[y * w + w - 1]
                count += 2
            }
        }
        let area = Float(subject.reduce(0) { $0 + ($1 >= 0.5 ? 1 : 0) }) / Float(n)
        return border / Float(max(count, 1)) < 0.2 && area > 0.005 && area < 0.94 ? subject : nil
    }
}
