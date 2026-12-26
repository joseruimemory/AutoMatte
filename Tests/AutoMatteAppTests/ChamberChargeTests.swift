import AVFoundation
import AutoMatteCore
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import AutoMatteApp

/// A gate the test opens: until then, a cut that waits at it does not finish.
final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var opened = false
    func open() { lock.lock(); opened = true; lock.unlock() }
    var isOpen: Bool { lock.lock(); defer { lock.unlock() }; return opened }
    func wait() { while !isOpen { Thread.sleep(forTimeInterval: 0.002) } }
}

/// The subject mask for the tests: the drawn box (`ChamberChargeTests.box`, in shares of the picture), so the cut
/// does not depend on Vision. Pictures narrower than `gatedBelowWidth` wait at `gate`, to hold a batch.
struct BoxMask: ForegroundMaskProvider {
    var gate: Gate? = nil
    var gatedBelowWidth = 0
    func mask(for image: CGImage) throws -> [Float]? {
        if image.width < gatedBelowWidth { gate?.wait() }
        let box = ChamberChargeTests.box(width: image.width, height: image.height)
        var m = [Float](repeating: 0, count: image.width * image.height)
        for y in 0..<image.height {
            for x in 0..<image.width where box.contains(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)) {
                m[y * image.width + x] = 1
            }
        }
        return m
    }
}

/// DESCARREGADA (EMPTY 0/1), ported from Raybox: AutoMatte is a single-shot gun. A cut spends the image's charge,
/// and pulling the trigger on a spent chamber only dry-fires (no second cut, no undo step) until a setting changes,
/// another image is loaded, or Undo/Redo brings back a cut made with other settings. Touch-up strokes, as in Raybox,
/// neither spend nor re-arm the charge.
@MainActor
final class ChamberChargeTests: XCTestCase {
    /// The box in a 240 × 160 picture, scaled with the picture.
    nonisolated static func box(width: Int = 240, height: Int = 160) -> CGRect {
        CGRect(x: Double(width) * 40 / 240, y: Double(height) * 30 / 160,
               width: Double(width) * 160 / 240, height: Double(height) * 100 / 160)
    }

    private var store: Store!
    private var source: URL!
    private var suite: TestDefaults!
    private var root: TestRoot!

    override func setUp() async throws {
        suite = TestDefaults()
        root = TestRoot()
        AppSettings.register(in: suite.defaults)
        store = Store(defaults: suite.defaults, root: root.url)
        store.isMuted = true // the test machine stays silent
        store.maskProvider = BoxMask()
        source = try Self.boxPNG()
    }

    override func tearDown() async throws {
        store.clear()
        try? FileManager.default.removeItem(at: source)
        root.remove()
        suite.remove()
    }

    /// A setting changed in the store's own defaults, as the tuning popover or Settings would.
    private func changeShadowTolerance(to value: Double) {
        suite.defaults.set(value, forKey: Keys.shadowTolerance)
        store.markNeedsZap()
    }

    private var isBusy: Bool { store.items.contains { $0.isWorking || $0.isQueued || $0.busy } }

    private func waitIdle(file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<1500 where isBusy { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertFalse(isBusy, "the chamber did not settle", file: file, line: line)
    }

    private func cutOnce() async throws -> Item {
        store.add([source])
        store.pullTrigger()
        try await waitIdle()
        let item = try XCTUnwrap(store.selected)
        XCTAssertTrue(item.isDone, "the cut finished: \(item.failureMessage ?? "")")
        return item
    }

    func testOneCutSpendsTheChargeAndAnEmptyChamberDoesNotCutAgain() async throws {
        store.add([source])
        XCTAssertFalse(store.isChamberSpent, "a freshly loaded image is armed")
        store.pullTrigger()
        XCTAssertTrue(isBusy, "the trigger cuts")
        try await waitIdle()
        let first = try XCTUnwrap(store.selected?.cut)
        XCTAssertTrue(store.isChamberSpent, "one cut spends the single-shot chamber (0/1)")

        let cuts = store.lifetimeCuts
        let depth = store.selected?.undoStack.count
        store.pullTrigger()
        XCTAssertFalse(isBusy, "pulling the trigger on an empty chamber must not cut")
        try await waitIdle()
        XCTAssertEqual(store.selected?.cut, first)
        XCTAssertEqual(store.lifetimeCuts, cuts)
        XCTAssertEqual(store.selected?.undoStack.count, depth, "a dry fire leaves no undo step")
        XCTAssertTrue(store.isChamberSpent)
    }

    func testChangingASettingRearmsAndUndoRestoresEachCutsCharge() async throws {
        _ = try await cutOnce()
        XCTAssertTrue(store.isChamberSpent)

        changeShadowTolerance(to: 30)
        XCTAssertFalse(store.isChamberSpent, "a new setting re-arms the gun")
        store.pullTrigger()
        XCTAssertTrue(isBusy)
        try await waitIdle()
        XCTAssertTrue(store.isChamberSpent)

        store.undoSelected() // the first cut, made with the old settings: armed
        XCTAssertEqual(store.selected?.isDone, true)
        XCTAssertFalse(store.isChamberSpent, "a cut made with other settings still needs its ZAP")
        store.redoSelected() // the second cut, made with these settings: spent
        XCTAssertTrue(store.isChamberSpent)
        store.undoSelected()
        store.undoSelected() // the original, before any cut
        XCTAssertEqual(store.selected?.isArmed, true)
        XCTAssertFalse(store.isChamberSpent)
    }

    /// A setting changed while the cut is still running: the cut used the settings it started with, so when it lands
    /// the chamber is armed and says so (CHANGED · ZAP), instead of a spent chamber on a stale result.
    func testASettingChangedDuringTheCutLeavesTheChamberArmed() async throws {
        store.add([source])
        store.pullTrigger()
        XCTAssertTrue(isBusy)
        changeShadowTolerance(to: 30)
        try await waitIdle()
        XCTAssertEqual(store.selected?.isDone, true)
        XCTAssertFalse(store.isChamberSpent, "the result is from the old settings: the trigger must still fire")
        XCTAssertTrue(store.needsZap, "the change is not wiped out when the cut lands")
        store.pullTrigger()
        XCTAssertTrue(isBusy, "the trigger cuts again with the new settings")
        try await waitIdle()
        XCTAssertTrue(store.isChamberSpent)
        XCTAssertFalse(store.needsZap)
    }

    func testAnotherImageRearmsTheChamber() async throws {
        _ = try await cutOnce()
        XCTAssertTrue(store.isChamberSpent)
        let other = try Self.boxPNG()
        defer { try? FileManager.default.removeItem(at: other) }
        store.add([other])
        XCTAssertFalse(store.isChamberSpent)
        store.pullTrigger()
        XCTAssertTrue(isBusy)
        try await waitIdle()
        XCTAssertTrue(store.isChamberSpent)
    }

    func testNoImageNoTrigger() {
        XCTAssertFalse(store.isChamberSpent)
        store.pullTrigger()
        XCTAssertFalse(isBusy)
        XCTAssertNil(store.selected)
    }

    /// As in Raybox, a touch-up stroke is a step of its own (Undo takes it back) that leaves the charge as it was:
    /// a spent chamber stays spent, an armed one stays armed. The stroke really changes the cut-out's pixels.
    func testTouchUpStrokesLeaveTheChargeAsItIs() async throws {
        let item = try await cutOnce()
        let cutURL = try XCTUnwrap(item.cut)
        let before = try RasterImage.load(cutURL)
        let y = CGFloat(before.height) / 2
        let stroke = [CGPoint(x: 20, y: y), CGPoint(x: CGFloat(before.width) - 20, y: y)]
        let centre = Int(y) * before.width + before.width / 2
        XCTAssertEqual(before.alpha(centre), 1, "precondition: the box is there")
        let cuts = store.lifetimeCuts
        let depth = item.undoStack.count

        store.stroke(item.id, points: stroke, restore: false, size: .large)
        XCTAssertTrue(isBusy, "the stroke is being worked out")
        try await waitIdle()
        XCTAssertEqual(store.selected?.undoStack.count, depth + 1, "a stroke is an undo step")
        XCTAssertTrue(store.isChamberSpent, "a stroke neither spends nor re-arms")
        XCTAssertEqual(store.lifetimeCuts, cuts)
        let erased = try RasterImage.load(try XCTUnwrap(store.selected?.cut))
        XCTAssertEqual(erased.width, before.width, "a band across the middle keeps the edges")
        XCTAssertEqual(erased.alpha(centre), 0, "the erase stroke took the middle away")
        XCTAssertEqual(erased.alpha(2 * before.width + before.width / 2), 1, "above the stroke the box stays")

        store.pullTrigger()
        XCTAssertFalse(isBusy, "still spent: a dry fire")

        store.stroke(item.id, points: stroke, restore: true, size: .large)
        try await waitIdle()
        let restored = try RasterImage.load(try XCTUnwrap(store.selected?.cut))
        XCTAssertEqual(restored.alpha(centre), 1, "the restore stroke paints the photo back")
        XCTAssertTrue(store.isChamberSpent)

        store.undoSelected()
        let undone = try RasterImage.load(try XCTUnwrap(store.selected?.cut))
        XCTAssertEqual(undone.alpha(centre), 0, "Undo takes the restore stroke back")
        XCTAssertTrue(store.isChamberSpent)

        changeShadowTolerance(to: 30)
        XCTAssertFalse(store.isChamberSpent)
        store.stroke(item.id, points: stroke, restore: true, size: .large)
        try await waitIdle()
        XCTAssertFalse(store.isChamberSpent, "an armed chamber stays armed after a stroke")
    }

    /// The trigger pulled while a touch-up stroke is still being worked out, on a spent chamber: a dry fire. It must
    /// neither cut again nor throw the stroke away (second review round).
    func testTheTriggerDuringAStrokeDryFiresAndKeepsTheStroke() async throws {
        let item = try await cutOnce()
        let before = try RasterImage.load(try XCTUnwrap(item.cut))
        let y = CGFloat(before.height) / 2
        let stroke = [CGPoint(x: 20, y: y), CGPoint(x: CGFloat(before.width) - 20, y: y)]
        let centre = Int(y) * before.width + before.width / 2
        let cuts = store.lifetimeCuts
        let depth = item.undoStack.count

        store.stroke(item.id, points: stroke, restore: false, size: .large)
        XCTAssertTrue(store.isChamberSpent, "still spent while the stroke is worked out")
        store.pullTrigger()
        try await waitIdle()
        XCTAssertEqual(store.lifetimeCuts, cuts, "no second cut")
        XCTAssertEqual(store.selected?.undoStack.count, depth + 1, "the stroke landed as its own step")
        let erased = try RasterImage.load(try XCTUnwrap(store.selected?.cut))
        XCTAssertEqual(erased.alpha(centre), 0, "the stroke was kept")
        XCTAssertTrue(store.isChamberSpent)
    }

    /// The dry-fire click is Raybox's, sample for sample (`RayboxAudioHaptics.makeDryFireClick`): 32 ms of noise,
    /// a 1420 Hz pin and a 240 Hz body, clipped at ±0.7.
    func testDryFireClickIsRayboxsClickSampleForSample() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let buffer = AMRaySoundEngine.makeDryFireClick(format: format)
        let sr = format.sampleRate
        let frames = Int(sr * 0.032)
        XCTAssertEqual(Int(buffer.frameLength), frames)
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        var seed: UInt32 = 0x2F6E_2B11
        var peak: Float = 0
        var mismatches = 0, maxError: Float = 0
        for i in 0..<frames {
            let t = Double(i) / sr
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let noise = Float(Double(seed >> 8) / 8_388_608.0 - 1.0) * Float(exp(-t * 520.0)) * 0.24
            let pin = Float(sin(2.0 * .pi * 1420.0 * t)) * Float(exp(-t * 210.0)) * 0.20
            let body = Float(sin(2.0 * .pi * 240.0 * t)) * Float(exp(-t * 140.0)) * 0.16
            let expected = max(-0.7, min(0.7, noise + pin + body))
            let error = abs(samples[i] - expected)
            if error > 1e-6 { mismatches += 1 }
            maxError = max(maxError, error)
            peak = max(peak, abs(samples[i]))
        }
        XCTAssertEqual(mismatches, 0, "\(mismatches) of \(frames) samples differ from Raybox (max error \(maxError))")
        XCTAssertGreaterThan(peak, 0.1, "the click is audible")
        let zap = AMRaySoundEngine.makeZapBuffer(pitch: 1, format: format)
        XCTAssertLessThan(Int(buffer.frameLength) * 10, Int(zap.frameLength), "far shorter than a ZAP")
    }

    /// A blue box on white, the box at `box(width:height:)`, in `folder` (the temporary folder by default).
    static func boxPNG(width: Int = 240, height: Int = 160, in folder: URL = FileManager.default.temporaryDirectory,
                       name: String? = nil) throws -> URL {
        let box = Self.box(width: width, height: height)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setFillColor(CGColor(colorSpace: cs, components: [1, 1, 1, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(colorSpace: cs, components: [0.2, 0.4, 0.75, 1])!)
        ctx.fill(box)
        ctx.setFillColor(CGColor(colorSpace: cs, components: [0.9, 0.55, 0.1, 1])!)
        ctx.fill(CGRect(x: box.minX + box.width / 8, y: box.minY + box.height / 5, width: box.width * 5 / 16, height: box.height * 2 / 5))
        let url = folder.appendingPathComponent(name ?? "automatte-chamber-\(UUID().uuidString).png")
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try XCTUnwrap(ctx.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url
    }
}
