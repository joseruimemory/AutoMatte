import CoreGraphics
import XCTest
@testable import AutoMatteCore

/// Raybox's touch-up brushes (`AutoMatteTouchUp.eraseBrush`, `restoreBrush`): a round brush with a 1.5 px soft edge,
/// dragged along a stroke. Erase takes the cut-out's alpha down, never compounding where the segments overlap;
/// restore paints the photo back from the backdrop, up to the backdrop's own alpha.
final class BrushTests: XCTestCase {
    let w = 120, h = 90

    /// A fully opaque blue picture.
    func solid() -> RasterImage {
        var px = [Float](repeating: 1, count: w * h * 4)
        for i in 0..<(w * h) { px[i * 4] = 0.1; px[i * 4 + 1] = 0.3; px[i * 4 + 2] = 0.8 }
        return RasterImage(width: w, height: h, pixels: px)
    }

    func testBrushSizesAreRayboxs() {
        XCTAssertEqual(RayGun.BrushSize.small.radiusFraction, 0.024)
        XCTAssertEqual(RayGun.BrushSize.medium.radiusFraction, 0.052)
        XCTAssertEqual(RayGun.BrushSize.large.radiusFraction, 0.105)
        XCTAssertEqual(RayGun.BrushSize.large.radius(width: 1000, height: 400), 42, accuracy: 0.001)
        XCTAssertEqual(RayGun.BrushSize.small.radius(width: 60, height: 60), 4, "never under 4 px")
    }

    func testEraseBrushClearsTheStrokeAndKeepsTheRest() throws {
        let img = solid()
        let out = try XCTUnwrap(RayGun.eraseBrush(img, points: [CGPoint(x: 30, y: 45.5), CGPoint(x: 90, y: 45.5)], radius: 10))
        XCTAssertEqual(out.alpha(45 * w + 60), 0, "the middle of the stroke goes")
        XCTAssertEqual(out.alpha(45 * w + 25), 0, "the round cap at the start goes too")
        XCTAssertEqual(out.alpha(70 * w + 60), 1, "beside the stroke stays")
        XCTAssertEqual(out.alpha(45 * w + 15), 1, "past the cap stays")
        XCTAssertEqual(out.alpha(55 * w + 60), 0.5, accuracy: 0.05, "at the radius, the soft edge is half")
        XCTAssertEqual(out.rgb(70 * w + 60), img.rgb(70 * w + 60), "colours are untouched")
        // Pixel centres sit at +0.5: the stroke runs along row 45's centres.
        let erased = (0..<(w * h)).filter { out.alpha($0) == 0 }.count
        XCTAssertEqual(Double(erased), 60 * 17 + .pi * 8.5 * 8.5, accuracy: 120, "about the capsule's area")
    }

    func testEraseBrushDoesNotCompoundWhereSegmentsOverlap() throws {
        let back = [CGPoint(x: 30, y: 45.5), CGPoint(x: 90, y: 45.5), CGPoint(x: 30, y: 45.5), CGPoint(x: 90, y: 45.5)]
        let out = try XCTUnwrap(RayGun.eraseBrush(solid(), points: back, radius: 10))
        XCTAssertEqual(out.alpha(55 * w + 60), 0.5, accuracy: 0.05, "going over the same place keeps the soft edge at half")
    }

    func testEraseBrushRefusesToTakeEverythingOrNothing() {
        let small = RasterImage(width: 20, height: 20, pixels: [Float](repeating: 1, count: 1600))
        XCTAssertNil(RayGun.eraseBrush(small, points: [CGPoint(x: 10, y: 10)], radius: 40), "a stroke that takes everything")
        let clear = RasterImage(width: 20, height: 20, pixels: [Float](repeating: 0, count: 1600))
        XCTAssertNil(RayGun.eraseBrush(clear, points: [CGPoint(x: 10, y: 10)], radius: 4), "nothing there to erase")
        XCTAssertNil(RayGun.eraseBrush(small, points: [], radius: 4))
    }

    func testRestoreBrushPaintsThePhotoBackUnderTheStrokeOnly() throws {
        let photo = solid()
        var cut = photo
        for i in 0..<(w * h) where i % w < 60 { cut.pixels[i * 4 + 3] = 0 }   // the left half went
        var lighter = photo
        for i in 0..<(w * h) { lighter.pixels[i * 4] = 0.9 }                  // the photo, to tell its colour apart
        let out = try XCTUnwrap(RayGun.restoreBrush(cut, backdrop: lighter,
                                                    points: [CGPoint(x: 20, y: 30), CGPoint(x: 40, y: 30)], radius: 8))
        XCTAssertEqual(out.alpha(30 * w + 30), 1, "under the stroke the photo is back")
        XCTAssertEqual(out.rgb(30 * w + 30).x, 0.9, accuracy: 1e-6, "with the photo's colour")
        XCTAssertEqual(out.alpha(70 * w + 30), 0, "elsewhere it stays away")
        XCTAssertEqual(out.alpha(30 * w + 100), 1, "the kept half is untouched")
        XCTAssertEqual(out.rgb(30 * w + 100), cut.rgb(30 * w + 100))
    }

    func testRestoreBrushRespectsTheBackdropAndRefusesWhatCannotChange() {
        let photo = solid()
        var cut = photo
        for i in 0..<(w * h) { cut.pixels[i * 4 + 3] = 0 }
        var holed = photo
        for i in 0..<(w * h) { holed.pixels[i * 4 + 3] = 0 }
        XCTAssertNil(RayGun.restoreBrush(cut, backdrop: holed, points: [CGPoint(x: 30, y: 30)], radius: 8),
                     "nothing to bring back where the photo itself is transparent")
        XCTAssertNil(RayGun.restoreBrush(photo, backdrop: photo, points: [CGPoint(x: 30, y: 30)], radius: 8),
                     "already all there")
        let other = RasterImage(width: 10, height: 10, pixels: [Float](repeating: 1, count: 400))
        XCTAssertNil(RayGun.restoreBrush(cut, backdrop: other, points: [CGPoint(x: 30, y: 30)], radius: 8), "sizes differ")
    }
}
