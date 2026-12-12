import XCTest
@testable import AutoMatteCore

/// The ray gun on a cut-out that kept its white background as an opaque rectangle (the 182138 case).
final class RayGunTests: XCTestCase {
    let w = 120, h = 90
    let box = (x0: 30, y0: 20, x1: 89, y1: 69)

    /// A blue box on an opaque white rectangle: what a cut that went wrong leaves.
    func boxOnWhite() -> RasterImage {
        var px = [Float](repeating: 1, count: w * h * 4)
        for y in box.y0...box.y1 {
            for x in box.x0...box.x1 {
                let i = (y * w + x) * 4
                px[i] = 0.1; px[i + 1] = 0.3; px[i + 2] = 0.8
            }
        }
        return RasterImage(width: w, height: h, pixels: px)
    }

    func testZapTakesTheWhiteAwayAndKeepsTheBox() throws {
        let img = boxOnWhite()
        let shot = try XCTUnwrap(RayGun.zap(img, x: 3, y: 3, tolerance: 8))
        XCTAssertEqual(shot.alpha(0), 0, "the corner goes")
        XCTAssertEqual(shot.alpha(5 * w + 110), 0, "all the white goes, not just around the click")
        XCTAssertEqual(shot.alpha(45 * w + 60), 1, "the box stays")
        let kept = (0..<(w * h)).filter { shot.alpha($0) > 0.5 }.count
        XCTAssertEqual(kept, 60 * 50, "exactly the box")
    }

    func testZapOnATransparentPixelDoesNothing() throws {
        let img = boxOnWhite()
        let shot = try XCTUnwrap(RayGun.zap(img, x: 3, y: 3, tolerance: 8))
        XCTAssertNil(RayGun.zap(shot, x: 3, y: 3, tolerance: 8))
        XCTAssertNil(RayGun.zap(img, x: -1, y: 3, tolerance: 8))
    }

    func testOptionClickBringsItBack() throws {
        let img = boxOnWhite()
        let shot = try XCTUnwrap(RayGun.zap(img, x: 3, y: 3, tolerance: 8))
        let back = try XCTUnwrap(RayGun.restore(shot, backdrop: img, x: 3, y: 3, tolerance: 8))
        XCTAssertEqual(back.alpha(0), 1)
        XCTAssertEqual(back.alpha(5 * w + 110), 1)
        XCTAssertEqual(back.rgb(0), SIMD3<Float>(1, 1, 1))
        XCTAssertNil(RayGun.restore(img, backdrop: img, x: 3, y: 3, tolerance: 8), "nothing missing there")
    }

    func testRetrimLeavesNoSpaceAndKeepsTheBackdropLinedUp() throws {
        let img = boxOnWhite()
        let shot = try XCTUnwrap(RayGun.zap(img, x: 3, y: 3, tolerance: 8))
        let again = RayGun.retrim(shot, backdrop: img)
        XCTAssertEqual(again.image.width, 60, accuracy: 2)
        XCTAssertEqual(again.image.height, 50, accuracy: 2)
        let back = try XCTUnwrap(again.backdrop)
        XCTAssertEqual(back.width, again.image.width)
        XCTAssertEqual(back.height, again.image.height)
    }

    func testAShotThatWouldTakeEverythingIsRefused() {
        let flat = RasterImage(width: 10, height: 10, pixels: [Float](repeating: 1, count: 400))
        XCTAssertNil(RayGun.zap(flat, x: 5, y: 5, tolerance: 8))
    }
}
