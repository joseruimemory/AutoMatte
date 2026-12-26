import CoreGraphics
import Vision
import XCTest
@testable import AutoMatteCore

/// Raybox's AutoMatte tuning of 19-Dec-2026 (`AutoMattePipeline.swift`, commit c490413), ported to the Mac engine:
/// shadow tolerance 45 and chroma 10, the pastel guard, the shadow's soft-contact seed and step barrier, the
/// rectangle request, the face rules, the subject mask as a barrier for the colour flood, and the Vision-only mode.
/// Each piece is checked on real pixels (alpha inside and outside the object), with the subject mask injected.
final class TuningTests: XCTestCase {
    let w = 600, h = 450

    /// Trimmed by default; the alpha checks read `sourceAlpha`, at the photo's own size.
    var options: MatteOptions { MatteOptions() }

    private func lab(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> Lab {
        ColorMath.lab(SIMD3(Float(r), Float(g), Float(b)))
    }

    private func pixels(x: Range<Int>, y: Range<Int>) -> [Int] {
        y.flatMap { yy in x.map { yy * self.w + $0 } }
    }

    private func transparentShare(_ r: MatteResult, _ px: [Int]) -> Double {
        Double(px.filter { r.sourceAlpha[$0] == 0 }.count) / Double(px.count)
    }

    // MARK: Shadow tolerance 45 and chroma 10

    func testShadowDefaultsAreRayboxs45And10() {
        let o = MatteOptions()
        XCTAssertEqual(o.shadowTolerance, 45, "shadow tolerance, as Raybox since 19-Dec")
        XCTAssertEqual(o.shadowMaxChroma, 10, "neutral means a chroma below 10, as Raybox since 19-Dec")
    }

    /// A light, slightly tinted band at a box's base (chroma 11.6, 23 L* darker than the white), which the subject
    /// mask misses: under chroma 14 it was a shadow candidate and went; at chroma 10 it is the box's and stays.
    func testATintedBandTheMaskMissesStaysAtChroma10() throws {
        let box = CGRect(x: 150, y: 80, width: 300, height: 230)
        let band = CGRect(x: 150, y: 270, width: 300, height: 40)
        let tint = (r: 162.0 / 255, g: 195.0 / 255, b: 197.0 / 255)
        let p = lab(tint.r, tint.g, tint.b)
        XCTAssertEqual(100 - p.l, 23.5, accuracy: 0.3, "precondition: 23.5 L* darker, under the 24 of the soft contact")
        XCTAssertEqual(p.chroma, 11.6, accuracy: 0.2, "precondition: chroma between 10 and 14")
        XCTAssertLessThan(p.chroma, 0.55 * (100 - p.l), "precondition: neutral enough for the pastel guard")
        let img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.75, 0.15, 0.1))
            ctx.fill(box)
            ctx.setFillColor(Draw.rgb(tint.r, tint.g, tint.b))
            ctx.fill(band)
        }
        let unsure = CGRect(x: 150, y: 80, width: 300, height: 190)       // misses the band
        let r = try Matte(options: options, maskProvider: FakeMask { Draw.mask($0, $1, [unsure]) }).process(img)
        XCTAssertGreaterThan(Check.opaqueShare(r, pixels(x: 160..<440, y: 278..<304)), 0.99, "the tinted band stays")
        XCTAssertEqual(transparentShare(r, pixels(x: 0..<120, y: 0..<450)), 1, "the background goes")
    }

    // MARK: Pastel guard

    /// A pale tinted face (13 L* darker, colour shift 7.9: above 0.55 × 13, below 0.65 × 13) that the subject mask
    /// misses: the old guard took it for a shadow; Raybox's tighter guard keeps it.
    func testAPaleTintedFaceStaysUnderThePastelGuard() throws {
        let front = CGRect(x: 150, y: 80, width: 300, height: 200)
        let face = CGRect(x: 150, y: 280, width: 300, height: 50)
        let pale = (r: 202.0 / 255, g: 223.0 / 255, b: 218.0 / 255)
        let p = lab(pale.r, pale.g, pale.b)
        let d = 100 - p.l
        XCTAssertGreaterThan(p.chroma, 0.55 * d, "precondition: past Raybox's guard")
        XCTAssertLessThan(p.chroma, 0.65 * d, "precondition: inside the old guard")
        XCTAssertLessThan(p.chroma, 10, "precondition: under chroma 10, so only the guard decides")
        let img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.3, 0.45, 0.7))
            ctx.fill(front)
            ctx.setFillColor(Draw.rgb(pale.r, pale.g, pale.b))
            ctx.fill(face)
        }
        let r = try Matte(options: options, maskProvider: FakeMask { Draw.mask($0, $1, [front]) }).process(img)
        XCTAssertGreaterThan(Check.opaqueShare(r, pixels(x: 160..<440, y: 286..<324)), 0.99, "the pale face stays")
        XCTAssertEqual(transparentShare(r, pixels(x: 0..<120, y: 0..<450)), 1, "the background goes")
    }

    /// Near-white compression noise under a box's edge (colour shift 2.6, 0.6 L* darker), which the flood does not
    /// take (ΔE 2.7) and the mask misses: with the pastel guard's floor at 2.8 (the auditor's value, 24-Dec-2026, which
    /// Raybox takes too) it goes with the shadow; at Raybox's earlier 2.4 a light sliver stayed (the Thalamus photo).
    func testNearWhiteNoiseUnderTheEdgeGoesWithTheShadow() throws {
        let box = CGRect(x: 150, y: 80, width: 300, height: 220)
        let noise = (r: 252.0 / 255, g: 254.0 / 255, b: 249.0 / 255)
        let p = lab(noise.r, noise.g, noise.b)
        XCTAssertEqual(p.chroma, 2.64, accuracy: 0.05, "precondition: a colour shift between 2.4 and 2.8")
        XCTAssertGreaterThan(p.distance(to: lab(1, 1, 1)), 1.5, "precondition: beyond the flood on a clean white")
        let img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.75, 0.15, 0.1))
            ctx.fill(box)
            ctx.setFillColor(Draw.rgb(noise.r, noise.g, noise.b))
            ctx.fill(CGRect(x: 150, y: 300, width: 300, height: 6))
        }
        let r = try Matte(options: options, maskProvider: FakeMask { Draw.mask($0, $1, [box]) }).process(img)
        XCTAssertGreaterThan(transparentShare(r, pixels(x: 160..<440, y: 301..<306)), 0.98, "the light sliver goes")
        XCTAssertGreaterThan(Check.opaqueShare(r, pixels(x: 160..<440, y: 90..<296)), 0.99, "the box stays")
    }

    // MARK: Soft contact and step barrier

    /// A grey part with a hard edge on the white (42 L* darker), missed by the mask, at an explicit tolerance of 45:
    /// a cast shadow fades into the backdrop (at most 24 L* where it meets it), so this is the object's.
    func testAGreyPartWithAHardEdgeOnTheWhiteIsNotAShadow() throws {
        let box = CGRect(x: 150, y: 80, width: 300, height: 220)
        let sleeve = CGRect(x: 180, y: 300, width: 120, height: 40)
        let img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.75, 0.15, 0.1))
            ctx.fill(box)
            ctx.setFillColor(Draw.rgb(0.55, 0.55, 0.55))
            ctx.fill(sleeve)
        }
        var o = options
        o.shadowTolerance = 45
        let r = try Matte(options: o, maskProvider: FakeMask { Draw.mask($0, $1, [box]) }).process(img)
        XCTAssertGreaterThan(Check.opaqueShare(r, pixels(x: 186..<294, y: 304..<336)), 0.99, "the grey sleeve stays")
        XCTAssertEqual(transparentShare(r, pixels(x: 0..<120, y: 0..<450)), 1, "the background goes")
    }

    /// A smooth cast shadow under a box, and a flat grey patch at the box's bottom edge, missed by the mask, with a
    /// sharp step (ΔE 19) between them: the shadow goes, and the walk through the shadow stops at the step.
    func testTheShadowStopsAtASharpStep() throws {
        let box = CGRect(x: 150, y: 80, width: 300, height: 220)
        let patch = CGRect(x: 220, y: 270, width: 160, height: 30)
        let img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.75, 0.15, 0.1))
            ctx.fill(box)
            ctx.setFillColor(Draw.rgb(0.60, 0.60, 0.60))
            ctx.fill(patch)
            for y in 300..<345 {                                           // the shadow, 0.80 fading into the white
                let g = 0.80 + 0.20 * CGFloat(y - 300) / 45
                ctx.setFillColor(Draw.rgb(g, g, g))
                ctx.fill(CGRect(x: 150, y: y, width: 300, height: 1))
            }
        }
        var o = options
        o.shadowTolerance = 45
        let unsure = CGRect(x: 150, y: 80, width: 300, height: 190)       // misses the patch
        let r = try Matte(options: o, maskProvider: FakeMask { Draw.mask($0, $1, [unsure]) }).process(img)
        XCTAssertGreaterThan(Check.opaqueShare(r, pixels(x: 228..<372, y: 276..<296)), 0.99, "the grey patch stays")
        XCTAssertGreaterThan(transparentShare(r, pixels(x: 160..<440, y: 306..<345)), 0.98, "the shadow goes")
    }

    /// Raybox's own test (`testAutoMatteVisionGuardProtectsWhiteBoxFaceAndShadowStepBarrierProtectsGreyJacket`), at
    /// the default settings: a pure white cover face inside a 0.8 subject mask stays, and so does a grey sleeve with a
    /// hard edge on the white.
    func testRayboxsWhiteCoverAndGreySleeve() throws {
        let w = 240, h = 240
        let img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.94, 0.90, 0.45))
            ctx.fill(CGRect(x: 40, y: 40, width: 60, height: 140))
            ctx.setFillColor(Draw.rgb(1, 1, 1))
            ctx.fill(CGRect(x: 100, y: 40, width: 80, height: 140))
            ctx.setFillColor(Draw.rgb(0.18, 0.18, 0.25))
            ctx.fill(CGRect(x: 120, y: 70, width: 40, height: 90))
            ctx.setFillColor(Draw.rgb(0.55, 0.55, 0.55))
            ctx.fill(CGRect(x: 40, y: 180, width: 50, height: 20))
        }
        let mask = FakeMask { mw, mh in
            var m = [Float](repeating: 0, count: mw * mh)
            for y in 40..<180 { for x in 40..<180 { m[y * mw + x] = 0.8 } }
            return m
        }
        let r = try Matte(options: options, maskProvider: mask).process(img)
        XCTAssertEqual(r.sourceAlpha[10 * w + 10], 0, "the white backdrop goes")
        XCTAssertGreaterThan(r.sourceAlpha[55 * w + 110], 0.86, "the white cover face inside the mask stays")
        XCTAssertGreaterThan(r.sourceAlpha[190 * w + 65], 0.86, "the grey sleeve stays")
    }

    // MARK: The subject mask as a barrier

    /// A pure white face that the subject mask holds at 0.75 (below the 0.9 core): the colour flood used to walk
    /// into it and take it; the mask is now a barrier from 0.65.
    func testAWhiteFaceInsideTheMaskIsABarrierToTheFlood() throws {
        let spine = CGRect(x: 150, y: 80, width: 80, height: 260)
        let face = CGRect(x: 230, y: 80, width: 220, height: 260)
        let img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.2, 0.4, 0.7))
            ctx.fill(spine)
            ctx.setFillColor(Draw.rgb(0.15, 0.15, 0.2))
            ctx.fill(CGRect(x: 280, y: 140, width: 100, height: 120))   // art on the white face
        }
        let mask = FakeMask { mw, mh in
            Draw.mask(mw, mh, [spine.union(face)]).map { $0 * 0.75 }
        }
        let r = try Matte(options: options, maskProvider: mask).process(img)
        XCTAssertGreaterThan(Check.opaqueShare(r, pixels(x: 236..<444, y: 86..<134)), 0.99, "the white face stays")
        XCTAssertEqual(transparentShare(r, pixels(x: 0..<120, y: 0..<450)), 1, "the background goes")
        XCTAssertEqual(transparentShare(r, pixels(x: 470..<600, y: 0..<450)), 1, "the background beside the face goes")
    }

    // MARK: Faces

    private struct FacesProvider: ForegroundMaskProvider {
        let mask: [CGRect]
        let quads: [CGRect]
        func mask(for image: CGImage) throws -> [Float]? { Draw.mask(image.width, image.height, mask) }
        func faces(for image: CGImage) throws -> [[CGPoint]] {
            quads.map { [CGPoint(x: $0.minX, y: $0.minY), CGPoint(x: $0.maxX, y: $0.minY),
                         CGPoint(x: $0.maxX, y: $0.maxY), CGPoint(x: $0.minX, y: $0.maxY)] }
        }
    }

    /// A face whose white art runs into the background along a quarter of it (the flood keeps 74 %): Raybox
    /// restores a face from 65 % kept, the old rule asked for 80 %.
    func testAFaceKeptAt74PercentGetsItsWhiteBack() throws {
        let box = CGRect(x: 150, y: 80, width: 300, height: 260)
        let white = CGRect(x: 150, y: 80, width: 80, height: 260)
        let img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.2, 0.4, 0.7))
            ctx.fill(box)
            ctx.setFillColor(Draw.rgb(0.985, 0.985, 0.98))
            ctx.fill(white)
        }
        let figure = CGRect(x: 300, y: 150, width: 60, height: 80)
        let r = try Matte(options: options, maskProvider: FacesProvider(mask: [figure], quads: [box])).process(img)
        XCTAssertGreaterThan(Check.opaqueShare(r, pixels(x: 160..<225, y: 100..<320)), 0.99, "the white art stays")
        XCTAssertEqual(transparentShare(r, pixels(x: 0..<120, y: 0..<450)), 1, "the background goes")
    }

    /// A rectangle that runs into two edges of the photo (the photo's corner, not a face of the box) is not
    /// filled in: the white inside it stays background.
    func testAQuadOnThePhotosCornerIsNotAFace() throws {
        let box = CGRect(x: 15, y: 12, width: 315, height: 258)
        let corner = CGRect(x: 0, y: 0, width: 340, height: 280)
        let img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.7, 0.2, 0.2))
            ctx.fill(box)
        }
        let r = try Matte(options: options, maskProvider: FacesProvider(mask: [box], quads: [corner])).process(img)
        XCTAssertEqual(transparentShare(r, pixels(x: 3..<12, y: 3..<276)), 1, "the white strip left of the box goes")
        XCTAssertEqual(transparentShare(r, pixels(x: 332..<337, y: 3..<276)), 1, "the white strip right of the box goes")
        XCTAssertGreaterThan(Check.opaqueShare(r, pixels(x: 20..<325, y: 18..<265)), 0.99, "the box stays")
    }

    /// Above ΔE 9 (an explicit, aggressive background tolerance) the colour flood has the last word: no faces, no
    /// barrier, as in Raybox.
    func testAboveNineTheColourFloodHasTheLastWord() throws {
        let box = CGRect(x: 150, y: 80, width: 300, height: 260)
        let cloud = CGRect(x: 150, y: 150, width: 60, height: 100)
        let img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.2, 0.4, 0.7))
            ctx.fill(box)
            ctx.setFillColor(Draw.rgb(0.985, 0.985, 0.98))
            ctx.fill(cloud)
        }
        var o = options
        o.backgroundTolerance = 12
        let figure = CGRect(x: 300, y: 150, width: 60, height: 80)
        let r = try Matte(options: o, maskProvider: FacesProvider(mask: [figure], quads: [box])).process(img)
        XCTAssertGreaterThan(transparentShare(r, pixels(x: 156..<205, y: 160..<240)), 0.99, "the cloud goes with the flood")
        XCTAssertGreaterThan(Check.opaqueShare(r, pixels(x: 230..<440, y: 90..<330)), 0.99, "the blue box stays")
    }

    // MARK: Rectangles

    func testTheRectangleRequestUsesRayboxsTuning() {
        let request = VisionMaskProvider.rectanglesRequest()
        XCTAssertEqual(request.maximumObservations, 8)
        XCTAssertEqual(request.minimumSize, 0.1, accuracy: 1e-6)
        XCTAssertEqual(request.minimumAspectRatio, 0.18, accuracy: 1e-6)
        XCTAssertEqual(request.quadratureTolerance, 40, accuracy: 1e-6)
        XCTAssertEqual(request.minimumConfidence, 0.75, accuracy: 1e-6)
    }

    /// Real Vision, with the tuned request, finds a drawn spine 40 × 210 (aspect 0.19) as a face. A guard only: the
    /// old request found it too, so the tuning itself is pinned by `testTheRectangleRequestUsesRayboxsTuning`.
    func testVisionFindsAThinSpine() throws {
        let spine = CGRect(x: 280, y: 120, width: 40, height: 210)
        let img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.15, 0.25, 0.55))
            ctx.fill(spine)
        }
        let cg = try XCTUnwrap(img.makeCGImage())
        let quads = try VisionMaskProvider().faces(for: cg)
        let found = quads.contains { q in
            let xs = q.map(\.x), ys = q.map(\.y)
            return abs(xs.min()! - spine.minX) < 6 && abs(xs.max()! - spine.maxX) < 6
                && abs(ys.min()! - spine.minY) < 6 && abs(ys.max()! - spine.maxY) < 6
        }
        XCTAssertTrue(found, "the spine is a face: \(quads)")
    }

    // MARK: Vision only

    /// Raybox's «AI subject»: the subject mask alone, even on a plain background. A red disc beside the box, which
    /// the mask leaves out, goes; the studio cut keeps it.
    func testVisionOnlyUsesTheSubjectMaskAlone() throws {
        let box = CGRect(x: 150, y: 80, width: 260, height: 260)
        let disc = CGRect(x: 460, y: 300, width: 80, height: 80)
        let img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.2, 0.4, 0.7))
            ctx.fill(box)
            ctx.setFillColor(Draw.rgb(0.85, 0.1, 0.1))
            ctx.fillEllipse(in: disc)
        }
        let provider = FakeMask { Draw.mask($0, $1, [box]) }
        let studio = try Matte(options: options, maskProvider: provider).process(img)
        XCTAssertGreaterThan(Check.opaqueShare(studio, pixels(x: 490..<510, y: 330..<350)), 0.99, "studio keeps the disc")

        var o = options
        o.visionOnly = true
        let r = try Matte(options: o, maskProvider: provider).process(img)
        XCTAssertEqual(r.mode, .subject)
        XCTAssertEqual(transparentShare(r, pixels(x: 470..<530, y: 310..<370)), 1, "Vision only leaves the disc out")
        XCTAssertGreaterThan(Check.opaqueShare(r, pixels(x: 160..<400, y: 90..<330)), 0.99, "the box stays")
    }

    private struct BrokenVision: ForegroundMaskProvider {
        struct Failure: LocalizedError { var errorDescription: String? { "the request failed" } }
        func mask(for image: CGImage) throws -> [Float]? { throw Failure() }
    }

    /// As in Raybox: when Vision itself fails on a plain background, the colour cut goes on without the mask (and asks
    /// for a look); only the busy background and Vision only, which have nothing else, report the failure, by name.
    func testAVisionErrorOnAPlainBackgroundCutsWithoutTheMask() throws {
        let box = CGRect(x: 150, y: 80, width: 300, height: 260)
        let img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.2, 0.4, 0.7))
            ctx.fill(box)
        }
        let r = try Matte(options: options, maskProvider: BrokenVision()).process(img)
        XCTAssertTrue(r.flags.contains(.noSubject))
        XCTAssertGreaterThan(Check.opaqueShare(r, pixels(x: 160..<440, y: 90..<330)), 0.99)
    }

    func testAVisionErrorInVisionOnlyIsNamed() {
        let img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.2, 0.4, 0.7))
            ctx.fill(CGRect(x: 150, y: 80, width: 300, height: 260))
        }
        var o = options
        o.visionOnly = true
        XCTAssertThrowsError(try Matte(options: o, maskProvider: BrokenVision()).process(img)) { error in
            XCTAssertEqual(error.localizedDescription, "Visual analysis error: the request failed")
        }
    }

    func testVisionOnlyWithoutASubjectThrows() {
        let box = CGRect(x: 150, y: 80, width: 300, height: 260)
        let img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.2, 0.4, 0.7))
            ctx.fill(box)
        }
        var o = options
        o.visionOnly = true
        XCTAssertThrowsError(try Matte(options: o, maskProvider: FakeMask { _, _ in nil }).process(img)) { error in
            guard case MatteError.nothingFound = error else { return XCTFail("\(error)") }
        }
    }
}
