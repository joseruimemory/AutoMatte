import XCTest
@testable import AutoMatteCore

/// The four reference product photos, with the real subject mask (Vision). The photos belong to their
/// publishers and are not in the repository: put them in `Samples/` (or point `AUTOMATTE_SAMPLES` at a folder)
/// to run these tests; without them the tests are skipped.
final class SampleTests: XCTestCase {
    static let folder: URL = {
        if let env = ProcessInfo.processInfo.environment["AUTOMATTE_SAMPLES"] { return URL(fileURLWithPath: env) }
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Samples")
    }()

    func run(_ prefix: String) throws -> (RasterImage, MatteResult) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: Self.folder.path)) ?? []
        guard let name = names.first(where: { $0.hasPrefix(prefix) }) else {
            throw XCTSkip("sample \(prefix) not present in \(Self.folder.path)")
        }
        let img = try RasterImage.load(Self.folder.appendingPathComponent(name))
        var square = MatteOptions()
        square.layout = .square
        let r = try Matte(options: square).process(img)
        Check.cornersClear(r)
        Check.areaOnTarget(r)
        Check.noHalo(r)
        XCTAssertEqual(r.mode, .uniform)
        return (img, r)
    }

    /// The Essential Peanuts slipcase: a silver face, almost white at the edges.
    func testPeanutsSilverFaceStays() throws {
        let (img, r) = try run("61mdaPPPS5L")
        let w = img.width
        let face = (250..<650).flatMap { y in (300..<700).map { y * w + $0 } }
        XCTAssertGreaterThan(Check.opaqueShare(r, face), 0.999)
        XCTAssertFalse(r.needsReview, "\(r.flags)")
    }

    /// Dune Deluxe: tall, fills the frame; the whole spine stays.
    func testDuneSpineStays() throws {
        let (img, r) = try run("61uJjwm-ukL")
        let w = img.width
        let spine = (60..<1220).flatMap { y in (45..<160).map { y * w + $0 } }
        XCTAssertGreaterThan(Check.opaqueShare(r, spine), 0.999)
        XCTAssertFalse(r.needsReview, "\(r.flags)")
    }

    /// One Piece box set: the patterned purple band at the base (which the subject mask alone loses) stays.
    func testOnePiecePurpleBandStays() throws {
        let (img, r) = try run("81Hf37YX6ML")
        let w = img.width, h = img.height
        let lab = ColorMath.labPlane(img)
        var band: [Int] = []
        for y in 700..<h {
            for x in 3..<(w - 3) {
                let p = lab[y * w + x]
                // Saturated purple, and not on the outline of the cut (where alpha is legitimately soft).
                guard p.chroma > 25, p.a > 15, p.b < -5 else { continue }
                if (-3...3).allSatisfy({ d in r.sourceAlpha[y * w + x + d] > 0 }) { band.append(y * w + x) }
            }
        }
        XCTAssertGreaterThan(band.count, 5000, "expected a purple band at the base")
        XCTAssertGreaterThan(Check.opaqueShare(r, band), 0.995)
    }

    /// Thalamus: three pieces and a soft shadow on the floor. The shadow under the middle box goes, and the
    /// bottom edge of the left book is a clean straight line (the flood fill alone bit into it).
    func testThalamusShadowGoesAndLeftBookEdgeStays() throws {
        let (img, r) = try run("81pV7nfFADL")
        let w = img.width
        let lab = ColorMath.labPlane(img)
        let bg = ColorMath.lab(r.background)
        let underMiddleBox = (840..<870).flatMap { y in (615..<690).map { y * w + $0 } }
        XCTAssertGreaterThan(underMiddleBox.filter { lab[$0].distance(to: bg) > 8 }.count, 100,
                             "the photo should have a visible shadow there")
        XCTAssertEqual(underMiddleBox.filter { r.sourceAlpha[$0] > 0 }.count, 0, "the shadow must go")

        // Lowest fully opaque row of each column across the left book.
        let columns = Array(stride(from: 160, through: 520, by: 10))
        let bottoms = columns.map { x -> Double in
            var b = -1
            for y in 600..<1000 where r.sourceAlpha[y * w + x] >= 0.99 { b = y }
            return Double(b)
        }
        let first = bottoms.first!, last = bottoms.last!
        for (k, x) in columns.enumerated() {
            let expected = first + (last - first) * Double(x - columns.first!) / Double(columns.last! - columns.first!)
            XCTAssertEqual(bottoms[k], expected, accuracy: 3, "the left book's bottom edge is bitten at x=\(x)")
        }
    }
}
