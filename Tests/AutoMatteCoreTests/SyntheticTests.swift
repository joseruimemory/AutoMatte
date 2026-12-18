import CoreGraphics
import XCTest
@testable import AutoMatteCore

/// The four hard cases of the reference photos, drawn from scratch so the public repository needs no
/// third-party images. The subject mask is injected, standing in for what Vision does on the real photos.
final class SyntheticTests: XCTestCase {
    let w = 600, h = 450
    var options: MatteOptions {
        var o = MatteOptions()
        o.canvasSize = 512
        o.layout = .square
        return o
    }

    /// A box whose cover art runs white into the white background at its edge (199200: clouds), with the subject
    /// mask on a figure in the art: the box's face, found as a rectangle, keeps the white that the flood took.
    func testAFaceKeepsTheWhiteThatRunsIntoTheBackground() throws {
        struct Provider: ForegroundMaskProvider {
            let figure: CGRect, box: CGRect
            func mask(for image: CGImage) throws -> [Float]? { Draw.mask(image.width, image.height, [figure]) }
            func faces(for image: CGImage) throws -> [[CGPoint]] {
                [[CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
                  CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)]]
            }
        }
        let box = CGRect(x: 150, y: 80, width: 300, height: 260)
        let cloud = CGRect(x: 150, y: 150, width: 60, height: 100)
        let img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.2, 0.4, 0.7))
            ctx.fill(box)
            ctx.setFillColor(Draw.rgb(0.985, 0.985, 0.98))   // almost the background's white, on the box's edge
            ctx.fill(cloud)
        }
        let figure = CGRect(x: 300, y: 150, width: 60, height: 80)
        let r = try Matte(options: options, maskProvider: Provider(figure: figure, box: box)).process(img)
        let white = (160..<240).flatMap { y in (156..<205).map { y * self.w + $0 } }
        XCTAssertGreaterThan(Check.opaqueShare(r, white), 0.99, "the white at the box's edge stays")
    }

    /// A box cut by the right edge of the photo, its face a cream close to the white (197326), with the subject
    /// mask on the figure only: three plain sides are a plain background, and the cream face stays.
    func testABoxCutByOneEdgeKeepsItsLightFace() throws {
        let box = CGRect(x: 200, y: 40, width: 400, height: 370)          // runs off the right edge
        let figure = CGRect(x: 300, y: 250, width: 120, height: 120)
        let img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.97, 0.94, 0.90))
            ctx.fill(box)
            ctx.setFillColor(Draw.rgb(0.8, 0.2, 0.15))
            ctx.fill(figure)
        }
        let r = try Matte(options: options, maskProvider: FakeMask { Draw.mask($0, $1, [figure]) }).process(img)
        XCTAssertEqual(r.mode, .uniform, "three plain sides are a plain background")
        let cream = (60..<230).flatMap { y in (220..<580).map { y * self.w + $0 } }
        XCTAssertGreaterThan(Check.opaqueShare(r, cream), 0.99, "the cream face stays")
    }

    /// Grainy grey art along a box's bottom edge, a smooth cast shadow under it, and the subject mask unsure of the
    /// bottom of the box (195012): the shadow goes, the art stays.
    func testGreyArtBesideTheShadowStays() throws {
        let box = CGRect(x: 150, y: 80, width: 300, height: 220)
        let art = CGRect(x: 220, y: 270, width: 160, height: 30)          // grey, down to the box's bottom edge
        var img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.75, 0.15, 0.1))
            ctx.fill(box)
            ctx.setFillColor(Draw.rgb(0.45, 0.45, 0.47))
            ctx.fill(art)
            for y in 300..<345 {                                           // the shadow, fading into the white
                let g = 0.62 + 0.38 * CGFloat(y - 300) / 45
                ctx.setFillColor(Draw.rgb(g, g, g))
                ctx.fill(CGRect(x: 150, y: y, width: 300, height: 1))
            }
        }
        // Print grain on the art.
        var seed: UInt32 = 7
        for y in 270..<300 {
            for x in 220..<380 {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let d = (Float(seed >> 8) / Float(1 << 24) - 0.5) * 0.12
                for c in 0..<3 { img.pixels[(y * w + x) * 4 + c] += d }
            }
        }
        let unsure = CGRect(x: 150, y: 80, width: 300, height: 195)       // misses the bottom 25 px of the box
        let r = try Matte(options: options, maskProvider: FakeMask { Draw.mask($0, $1, [unsure]) }).process(img)
        let artPixels = (278..<296).flatMap { y in (228..<372).map { y * self.w + $0 } }
        let shadowPixels = (306..<340).flatMap { y in (160..<440).map { y * self.w + $0 } }
        XCTAssertGreaterThan(Check.opaqueShare(r, artPixels), 0.98, "the grey art at the bottom edge stays")
        XCTAssertLessThan(Check.opaqueShare(r, shadowPixels), 0.02, "the shadow goes")
    }

    /// A box on white, cut to its edges: no margin, the photo's own pixels (never enlarged).
    func testTrimmedKeepsThePhotoSizeWithoutMargin() throws {
        let box = CGRect(x: 150, y: 80, width: 300, height: 260)
        let img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.2, 0.4, 0.7))
            ctx.fill(box)
        }
        let r = try Matte(options: MatteOptions(), maskProvider: FakeMask { w, h in Draw.mask(w, h, [box]) }).process(img)
        XCTAssertEqual(r.scale, 1)
        XCTAssertEqual(r.image.width, 300, accuracy: 2)
        XCTAssertEqual(r.image.height, 260, accuracy: 2)
        XCTAssertGreaterThan(r.area, 0.97, "a rectangle cut to its edges fills its image")
        XCTAssertFalse(r.flags.contains(.scaleLimited))
    }

    /// Longer than the limit: made smaller to it, keeping the proportions.
    func testTrimmedIsOnlyMadeSmaller() throws {
        let box = CGRect(x: 150, y: 80, width: 300, height: 260)
        let img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.2, 0.4, 0.7))
            ctx.fill(box)
        }
        var o = MatteOptions()
        o.canvasSize = 150
        let r = try Matte(options: o, maskProvider: FakeMask { w, h in Draw.mask(w, h, [box]) }).process(img)
        XCTAssertEqual(r.image.width, 150)
        XCTAssertEqual(r.image.height, 130, accuracy: 2)
        XCTAssertEqual(r.scale, 0.5, accuracy: 0.01)
    }

    /// A near-white, neutral box (like a silver slipcase) with a neutral cast shadow under it.
    /// The box is kept because the subject mask says so; the shadow goes because it does not.
    func testSilverBoxKeepsItsFaceAndLosesItsShadow() throws {
        let box = CGRect(x: 150, y: 80, width: 300, height: 260)
        let img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.80, 0.80, 0.80))                 // the shadow on the floor
            ctx.fillEllipse(in: CGRect(x: 120, y: 320, width: 380, height: 50))
            ctx.setFillColor(Draw.rgb(0.90, 0.90, 0.905))               // the silver face
            ctx.fill(box)
            ctx.setFillColor(Draw.rgb(0.2, 0.2, 0.2))                   // some print on it
            ctx.fill(CGRect(x: 200, y: 120, width: 40, height: 180))
        }
        let matte = Matte(options: options, maskProvider: FakeMask { w, h in Draw.mask(w, h, [box]) })
        let r = try matte.process(img)
        XCTAssertEqual(r.mode, .uniform)
        let face = (100..<320).flatMap { y in (170..<430).map { y * self.w + $0 } }
        XCTAssertGreaterThan(Check.opaqueShare(r, face), 0.999, "the silver face must stay")
        let shadow = (346..<366).flatMap { y in (140..<480).map { y * self.w + $0 } }
        XCTAssertEqual(shadow.filter { r.sourceAlpha[$0] > 0 }.count, 0, "the shadow must go")
        Check.cornersClear(r)
        Check.areaOnTarget(r)
        Check.noHalo(r)
        XCTAssertFalse(r.needsReview, "\(r.flags)")
    }

    /// The almost white top of a box is too close to the background for the colour flood, which takes it away;
    /// the subject mask is sure of it, so it comes back. The cast shadow still goes.
    func testAlmostWhiteTopFaceComesBack() throws {
        let front = CGRect(x: 180, y: 140, width: 240, height: 230)
        let top = CGRect(x: 180, y: 100, width: 240, height: 40)
        let img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.78, 0.78, 0.78))
            ctx.fillEllipse(in: CGRect(x: 150, y: 355, width: 300, height: 40))
            ctx.setFillColor(Draw.rgb(0.965, 0.967, 0.972))             // the top: ΔE ≈ 2 from white
            ctx.fill(top)
            ctx.setFillColor(Draw.rgb(0.3, 0.45, 0.7))
            ctx.fill(front)
        }
        let r = try Matte(options: options, maskProvider: FakeMask { w, h in Draw.mask(w, h, [front, top]) }).process(img)
        let topPixels = (106..<134).flatMap { y in (190..<410).map { y * self.w + $0 } }
        XCTAssertGreaterThan(Check.opaqueShare(r, topPixels), 0.999, "the light top must come back")
        let shadow = (380..<392).flatMap { y in (170..<430).map { y * self.w + $0 } }
        XCTAssertEqual(shadow.filter { r.sourceAlpha[$0] > 0 }.count, 0, "the shadow must go")
        Check.cornersClear(r)
        Check.areaOnTarget(r)
    }

    /// A box whose saturated band at the base is missing from the subject mask (what Vision does to the One
    /// Piece box set). The band is not neutral, so it is never a shadow candidate, and it stays.
    func testSaturatedBandStaysWhenTheSubjectMaskEatsIt() throws {
        let box = CGRect(x: 100, y: 60, width: 400, height: 300)
        let band = CGRect(x: 100, y: 320, width: 400, height: 40)
        let img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.55, 0.40, 0.30))
            ctx.fill(box)
            ctx.setFillColor(Draw.rgb(0.45, 0.10, 0.45))                 // the purple band
            ctx.fill(band)
        }
        let eaten = CGRect(x: 100, y: 60, width: 400, height: 260)
        let r = try Matte(options: options, maskProvider: FakeMask { w, h in Draw.mask(w, h, [eaten]) }).process(img)
        let bandPixels = (325..<355).flatMap { y in (105..<495).map { y * self.w + $0 } }
        XCTAssertGreaterThan(Check.opaqueShare(r, bandPixels), 0.999, "the band must stay")
        Check.cornersClear(r)
        Check.areaOnTarget(r)
        Check.noHalo(r)
    }

    /// Without a subject the shadow cannot be told from a grey object: nothing is subtracted, and the image is
    /// flagged for review instead of silently losing a neutral object.
    func testNoSubjectKeepsNeutralsAndAsksForReview() throws {
        let box = CGRect(x: 150, y: 80, width: 300, height: 260)
        let img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.85, 0.85, 0.85))
            ctx.fill(box)
        }
        let r = try Matte(options: options, maskProvider: FakeMask { _, _ in nil }).process(img)
        XCTAssertTrue(r.flags.contains(.noSubject))
        let face = (100..<320).flatMap { y in (170..<430).map { y * self.w + $0 } }
        XCTAssertGreaterThan(Check.opaqueShare(r, face), 0.999)
    }

    /// Several separate pieces are one object for the normalisation, and a very wide object that cannot reach the
    /// target area inside the margin is capped and flagged, not failed.
    func testWideObjectIsCappedAndFlagged() throws {
        let pieces = [CGRect(x: 20, y: 180, width: 170, height: 90), CGRect(x: 215, y: 170, width: 170, height: 100),
                      CGRect(x: 410, y: 180, width: 170, height: 90)]
        let img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.2, 0.3, 0.6))
            pieces.forEach { ctx.fill($0) }
        }
        let r = try Matte(options: options, maskProvider: FakeMask { w, h in Draw.mask(w, h, pieces) }).process(img)
        XCTAssertTrue(r.flags.contains(.scaleLimited))
        Check.cornersClear(r)
        Check.areaOnTarget(r)
        // The object spans the canvas minus the two margins.
        let o = options
        var x0 = o.canvasSize, x1 = -1
        for y in 0..<o.canvasSize {
            for x in 0..<o.canvasSize where r.image.alpha(y * o.canvasSize + x) > 0.5 { x0 = min(x0, x); x1 = max(x1, x) }
        }
        let room = Double(o.canvasSize) * (1 - 2 * o.minMargin)
        XCTAssertEqual(Double(x1 - x0 + 1), room, accuracy: 3)
    }

    /// A busy background goes to the subject mask alone.
    func testBusyBackgroundUsesTheSubjectMask() throws {
        let box = CGRect(x: 200, y: 120, width: 200, height: 200)
        let img = Draw.image(w, h) { ctx in
            for i in 0..<30 {
                ctx.setFillColor(Draw.rgb(CGFloat(i % 5) / 5, CGFloat(i % 3) / 3, CGFloat(i % 7) / 7))
                ctx.fill(CGRect(x: i * 20, y: 0, width: 20, height: self.h))
            }
            ctx.setFillColor(Draw.rgb(0.9, 0.1, 0.1))
            ctx.fill(box)
        }
        let r = try Matte(options: options, maskProvider: FakeMask { w, h in Draw.mask(w, h, [box]) }).process(img)
        XCTAssertEqual(r.mode, .subject)
        Check.cornersClear(r)
        Check.areaOnTarget(r)
    }

    func testBusyBackgroundWithoutSubjectFails() {
        let img = Draw.image(w, h) { ctx in
            for i in 0..<30 {
                ctx.setFillColor(Draw.rgb(CGFloat(i % 5) / 5, CGFloat(i % 3) / 3, 0.5))
                ctx.fill(CGRect(x: i * 20, y: 0, width: 20, height: self.h))
            }
        }
        XCTAssertThrowsError(try Matte(options: options, maskProvider: FakeMask { _, _ in nil }).process(img))
    }

    /// A pale cyan-tinted top lid on a pure white studio background (Skip & Loafer box set) where Vision misses
    /// the lid, while a neutral grey cast shadow sits underneath: the tinted lid stays and the grey shadow goes.
    func testPaleTintedTopLidStaysWhileGreyShadowGoes() throws {
        let front = CGRect(x: 160, y: 120, width: 280, height: 220)
        let lid = CGRect(x: 160, y: 80, width: 280, height: 40)
        let img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.80, 0.80, 0.80))
            ctx.fillEllipse(in: CGRect(x: 140, y: 330, width: 320, height: 42))
            // Pale cyan top lid (RGB 244,254,254 — ΔE ≈ 3.6, C*ab ≈ 3.5) with thin printed outline
            ctx.setFillColor(Draw.rgb(244.0 / 255.0, 254.0 / 255.0, 254.0 / 255.0))
            ctx.fill(lid)
            ctx.setFillColor(Draw.rgb(214.0 / 255.0, 210.0 / 255.0, 209.0 / 255.0))
            ctx.fill(CGRect(x: 240, y: 96, width: 120, height: 6))
            ctx.setFillColor(Draw.rgb(0.30, 0.55, 0.72))
            ctx.fill(front)
        }
        // Vision mask sees only the front face and misses the pale cyan top lid completely
        let r = try Matte(options: options, maskProvider: FakeMask { w, h in Draw.mask(w, h, [front]) }).process(img)
        let lidPixels = (86..<114).flatMap { y in (170..<430).map { y * self.w + $0 } }
        let shadowPixels = (350..<368).flatMap { y in (160..<440).map { y * self.w + $0 } }
        XCTAssertGreaterThan(Check.opaqueShare(r, lidPixels), 0.99, "pale cyan top lid must not be eaten as shadow")
        XCTAssertLessThan(Check.opaqueShare(r, shadowPixels), 0.02, "neutral grey cast shadow must go")
    }

    /// Explicit background tolerance overrides (below or above the default 8) must act monotonically on a clean
    /// white background without being stuck at a 1.5 floor or jumping abruptly at 8 → 9.
    func testExplicitBackgroundToleranceOverridesAutoMonotonically() throws {
        // Off-white rim with ΔE ≈ 5 from pure white around a dark core
        let rim = CGRect(x: 150, y: 100, width: 300, height: 240)
        let core = CGRect(x: 220, y: 150, width: 160, height: 140)
        let img = Draw.image(w, h) { ctx in
            ctx.setFillColor(Draw.rgb(0.96, 0.94, 0.96)) // ΔE ≈ 5.5 from pure white
            ctx.fill(rim)
            ctx.setFillColor(Draw.rgb(0.20, 0.25, 0.45))
            ctx.fill(core)
        }
        var strict = options
        strict.backgroundTolerance = 3
        strict.shadowTolerance = 0
        let rStrict = try Matte(options: strict, maskProvider: FakeMask { w, h in Draw.mask(w, h, [core]) }).process(img)

        var loose = options
        loose.backgroundTolerance = 7
        loose.shadowTolerance = 0
        let rLoose = try Matte(options: loose, maskProvider: FakeMask { w, h in Draw.mask(w, h, [core]) }).process(img)

        let rimPixels = (110..<140).flatMap { y in (160..<440).map { y * self.w + $0 } }
        XCTAssertGreaterThan(Check.opaqueShare(rStrict, rimPixels), 0.99, "tolerance 3 must keep ΔE 5.5 rim")
        XCTAssertLessThan(Check.opaqueShare(rLoose, rimPixels), 0.02, "explicit tolerance 7 must flood ΔE 5.5 rim")
    }
}

final class NamingTests: XCTestCase {
    func testSkuAtTheStartOfTheName() {
        XCTAssertEqual(OutputNaming.sku(in: "205065.jpg.avif"), "205065")
        XCTAssertEqual(OutputNaming.sku(in: "205065_capa.png"), "205065")
        XCTAssertNil(OutputNaming.sku(in: "2050651.jpg"))
        XCTAssertNil(OutputNaming.sku(in: "81Hf37YX6ML._SL1500_.jpg.avif"))
    }

    func testOutputName() {
        let amazon = URL(fileURLWithPath: "/x/81Hf37YX6ML._SL1500_.jpg.avif")
        XCTAssertEqual(OutputNaming.outputName(for: amazon, format: .png), "81Hf37YX6ML._SL1500_.png")
        XCTAssertEqual(OutputNaming.outputName(for: amazon, sku: " 204512 ", format: .jpeg), "204512.jpg")
        XCTAssertEqual(OutputNaming.outputName(for: amazon, sku: "../20/45:12", format: .png), "204512.png")
        XCTAssertEqual(OutputNaming.outputName(for: amazon, sku: "/", format: .png), "81Hf37YX6ML._SL1500_.png")
        XCTAssertEqual(OutputNaming.outputName(for: URL(fileURLWithPath: "/x/205065.jpg.avif"), format: .jpeg), "205065.jpg")
        XCTAssertEqual(OutputNaming.outputName(for: URL(fileURLWithPath: "/x/foto.v2.final.png"), format: .png), "foto.v2.final.png")
        XCTAssertEqual(OutputNaming.baseName(of: "foto.v2.final.png"), "foto.v2.final")
    }

    func testOptionsAreValidated() {
        var o = MatteOptions()
        o.targetArea = 1.2
        XCTAssertThrowsError(try o.validated())
    }
}
