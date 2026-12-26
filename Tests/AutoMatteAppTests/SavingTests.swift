import AutoMatteCore
import XCTest
@testable import AutoMatteApp

/// RGA-08 and contract §3–4: Save writes `<original>-automatte.<ext>` beside the original, never over an existing
/// file (`-2`, `-3`, … on a collision); a touch-up after saving leaves the saved file as it was, and the next Save
/// takes the next free name.
@MainActor
final class SavingTests: StoreTestCase {
    func testSaveNamesTheFileAfterTheOriginalAndNeverWritesOverOne() async throws {
        let source = try picture(name: "box-photo.png")
        let original = try Data(contentsOf: source)
        let item = try await cutOnce(source)
        store.saveCurrent()
        let first = pictures.appendingPathComponent("box-photo-automatte.png")
        XCTAssertEqual(store.selected?.savedFiles, [first])
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertEqual(try Data(contentsOf: source), original, "the original is never touched")

        let saved = try Data(contentsOf: first)
        let cut = try RasterImage.load(try XCTUnwrap(item.cut))
        store.stroke(item.id, points: band(cut, at: 0.5), restore: false, size: .large)
        try await waitIdle()
        XCTAssertNil(store.selected?.savedTo, "the touched-up result is not saved yet")
        XCTAssertEqual(try Data(contentsOf: first), saved, "a saved file is never written over")
        store.saveCurrent()
        let second = pictures.appendingPathComponent("box-photo-automatte-2.png")
        XCTAssertEqual(store.selected?.savedFiles, [second])
        XCTAssertEqual(try alpha(second, x: 0.5, y: 0.5), 0, "the second file has the stroke")

        suite.defaults.set("png,jpeg", forKey: Keys.formats)
        store.reencodeSelectedFormats()
        try await waitIdle()
        store.saveCurrent()
        XCTAssertEqual(Set(store.selected?.savedFiles ?? []),
                       [pictures.appendingPathComponent("box-photo-automatte-3.png"),
                        pictures.appendingPathComponent("box-photo-automatte.jpg")],
                       "each format takes its own next free name")
    }
}
