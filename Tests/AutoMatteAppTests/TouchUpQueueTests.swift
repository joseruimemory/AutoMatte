import AutoMatteCore
import XCTest
@testable import AutoMatteApp

/// RGA-01 and RGA-06: touch-up strokes on big pictures and in batches.
@MainActor
final class TouchUpQueueTests: StoreTestCase {
    /// Three pictures: the first finishes and is touched up while the batch moves from the second to the third. The
    /// stroke belongs to its own picture, whatever the batch does: it is applied, and the picture is free again.
    func testAStrokeWhileTheBatchMovesOnIsApplied() async throws {
        // The two small pictures wait at the gate: the batch moves on only once the stroke is under way.
        let gate = Gate()
        store.maskProvider = BoxMask(gate: gate, gatedBelowWidth: 1000)
        let big = try picture(width: 2400, height: 1600), second = try picture(), third = try picture()
        store.add([big, second, third])
        store.pullTrigger()
        // A generous deadline: the 2400 px cut takes seconds, and longer on a loaded machine (seen at 20 s).
        let deadline = Date().addingTimeInterval(120)
        while !store.items[0].isDone && Date() < deadline { try await Task.sleep(nanoseconds: 5_000_000) }
        let first = store.items[0]
        XCTAssertTrue(first.isDone)
        XCTAssertTrue(store.items[1].isWorking, "precondition: the batch waits on the second picture")
        let cut = try RasterImage.load(try XCTUnwrap(first.cut))
        let depth = first.undoStack.count

        store.stroke(first.id, points: band(cut, at: 0.5), restore: false, size: .large)
        gate.open()
        try await waitIdle(seconds: 30)
        let after = try XCTUnwrap(store.items.first { $0.id == first.id })
        XCTAssertFalse(after.busy, "busy is always reset")
        XCTAssertEqual(after.undoStack.count, depth + 1, "the stroke is a step")
        XCTAssertEqual(try alpha(after.cut, x: 0.5, y: 0.5), 0, "the stroke is in the cut-out")
        XCTAssertEqual(after.result?.size.width, CGFloat(cut.width), "the preview is the stroked cut-out")
        XCTAssertTrue(store.items.allSatisfy(\.isDone), "the batch finished too")
    }

    /// A stroke made while the previous one is still being written waits its turn instead of being dropped.
    func testStrokesMadeWhileOneIsBeingWrittenAreQueued() async throws {
        let item = try await cutOnce(try picture(width: 1500, height: 1000))
        let cut = try RasterImage.load(try XCTUnwrap(item.cut))
        let depth = item.undoStack.count
        store.stroke(item.id, points: band(cut, at: 0.3), restore: false, size: .small)
        XCTAssertTrue(store.selected?.busy == true, "precondition: the first stroke is being written")
        store.stroke(item.id, points: band(cut, at: 0.7), restore: false, size: .small)
        try await waitIdle()
        XCTAssertEqual(store.selected?.undoStack.count, depth + 2, "both strokes count")
        XCTAssertEqual(try alpha(store.selected?.cut, x: 0.5, y: 0.3), 0, "the first stroke")
        XCTAssertEqual(try alpha(store.selected?.cut, x: 0.5, y: 0.7), 0, "the queued stroke")
    }

    /// RGA2-01: strokes drawn on the preview while an erase stroke along the object's edge is being written. That
    /// stroke cuts the picture to the object again, so the picture shrinks and its corner moves; the queued strokes
    /// still land where they were drawn on screen, as big as the brush shown there, and the object they never
    /// reached is untouched (before, they landed 64 px lower, with the smaller brush of the shrunk picture).
    func testStrokesQueuedBehindARecropLandWhereTheyWereDrawn() async throws {
        let item = try await cutOnce(try picture(width: 1500, height: 1000))
        XCTAssertNotNil(item.backdrop, "precondition: the trimmed layout, which cuts the picture to the object again")
        let before = try RasterImage.load(try XCTUnwrap(item.cut))
        let w = Double(before.width), h = Double(before.height)
        let depth = item.undoStack.count

        store.stroke(item.id, points: [CGPoint(x: -0.05 * w, y: 0), CGPoint(x: 1.05 * w, y: 0)], restore: false, size: .large)
        XCTAssertTrue(store.selected?.busy == true, "precondition: the stroke along the top edge is being written")
        // Two dabs on pixel centres of the preview on screen, drawn before the edge stroke lands.
        let dabs = [0.3, 0.7].map { CGPoint(x: (w * $0).rounded(.down) + 0.5, y: (h * 0.6).rounded(.down) + 0.5) }
        for dab in dabs { store.stroke(item.id, points: [dab], restore: false, size: .large) }
        XCTAssertEqual(store.selected?.pendingStrokes.count, 2, "precondition: both dabs wait their turn")
        try await waitIdle()

        let after = try RasterImage.load(try XCTUnwrap(store.selected?.cut))
        let dy = before.height - after.height
        XCTAssertEqual(after.width, before.width, "precondition: only the top was cut away")
        XCTAssertGreaterThan(dy, 20, "precondition: the edge stroke cut the picture to the object again")
        XCTAssertEqual(store.selected?.undoStack.count, depth + 3, "all three strokes count")
        let drawn = RayGun.BrushSize.large.radius(width: before.width, height: before.height)
        let shrunk = RayGun.BrushSize.large.radius(width: after.width, height: after.height)
        XCTAssertGreaterThan(drawn - shrunk, 3, "precondition: the two brush sizes can be told apart")
        let inside = Int(((drawn + shrunk) / 2).rounded()) // within the drawn brush, beyond the shrunk one
        let beyond = Int((drawn + 1.5).rounded(.up)) + 30  // out of the drawn brush's reach
        func alpha(_ x: Int, _ y: Int) -> Float { after.alpha(y * after.width + x) }
        for dab in dabs {
            let x = Int(dab.x), y = Int(dab.y) - dy // the dab's pixel in the shrunk picture
            XCTAssertEqual(alpha(x, y), 0, "the queued dab lands where it was drawn on the preview")
            XCTAssertEqual(alpha(x, y - inside), 0, "as big as the brush shown on the preview")
            XCTAssertEqual(alpha(x, y + beyond), 1, "the object below, which the dab never reached, is untouched")
        }
    }

    /// A stroke rewrites only the cut-out; the output formats are encoded when they are needed (Save, Copy, drag).
    func testStrokesLeaveTheEncodingToTheSave() async throws {
        let item = try await cutOnce(try picture(name: "lazy.png"))
        let output = try XCTUnwrap(item.files.first)
        let encoded = try Data(contentsOf: output)
        let cut = try RasterImage.load(try XCTUnwrap(item.cut))
        store.stroke(item.id, points: band(cut, at: 0.5), restore: false, size: .large)
        try await waitIdle()
        XCTAssertEqual(try Data(contentsOf: output), encoded, "the stroke did not encode the outputs again")
        store.saveCurrent()
        let saved = try XCTUnwrap(store.selected?.savedFiles.first)
        XCTAssertEqual(try alpha(saved, x: 0.5, y: 0.5), 0, "the saved file has the stroke")
    }

    /// The brush history keeps what each stroke changed (a restore stroke leaves the photo behind as it was, so no copy
    /// of it), and stays under the store's memory budget by dropping the oldest steps.
    func testBrushHistoryIsCappedAndARestoreStrokeKeepsNoCopyOfThePhoto() async throws {
        let item = try await cutOnce(try picture(width: 900, height: 600))
        let cutURL = try XCTUnwrap(item.cut)
        let cut = try RasterImage.load(cutURL)
        store.stroke(item.id, points: band(cut, at: 0.5), restore: false, size: .medium)
        try await waitIdle()
        store.stroke(item.id, points: band(cut, at: 0.5), restore: true, size: .medium)
        try await waitIdle()
        let restoreStep = try XCTUnwrap(store.selected?.undoStack.last)
        XCTAssertEqual(Array(restoreStep.cutData.keys), [cutURL], "a restore stroke keeps only the cut-out it changed")

        let one = restoreStep.cutData.values.reduce(0) { $0 + $1.count }
        store.undoByteBudget = one * 5 / 2
        for share in [0.3, 0.4, 0.6, 0.7] {
            store.stroke(item.id, points: band(cut, at: share), restore: false, size: .small)
            try await waitIdle()
        }
        let history = try XCTUnwrap(store.selected?.undoStack)
        let bytes = history.reduce(0) { $0 + $1.cutData.values.reduce(0) { $0 + $1.count } }
        XCTAssertLessThanOrEqual(bytes, store.undoByteBudget, "the history stays under its budget")
        XCTAssertGreaterThanOrEqual(history.count, 1, "the last step can always be undone")
        XCTAssertEqual(try alpha(store.selected?.cut, x: 0.5, y: 0.7), 0, "the strokes themselves all landed")
    }
}
