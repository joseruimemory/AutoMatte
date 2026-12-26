import AutoMatteCore
import CoreGraphics
import XCTest
@testable import AutoMatteApp

/// A Store on its own defaults suite and its own work folder, muted, with the box as its subject mask; pictures for
/// it are drawn into `pictures` (outside the temporary folder, so Save writes beside them instead of asking).
@MainActor
class StoreTestCase: XCTestCase {
    var suite: TestDefaults!
    var root: TestRoot!
    var store: Store!
    var pictures: URL!

    override func setUp() async throws {
        suite = TestDefaults()
        root = TestRoot()
        AppSettings.register(in: suite.defaults)
        store = makeStore()
        let caches = try XCTUnwrap(FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first)
        pictures = caches.appendingPathComponent("raygun-tests-automatte-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        store.clear()
        try? FileManager.default.removeItem(at: pictures)
        root.remove()
        suite.remove()
    }

    func makeStore() -> Store {
        let s = Store(defaults: suite.defaults, root: root.url)
        s.isMuted = true // the test machine stays silent
        s.maskProvider = BoxMask()
        return s
    }

    func picture(width: Int = 240, height: Int = 160, name: String? = nil) throws -> URL {
        try ChamberChargeTests.boxPNG(width: width, height: height, in: pictures, name: name)
    }

    var isBusy: Bool { store.items.contains { $0.isWorking || $0.isQueued || $0.busy } }

    func waitIdle(seconds: Double = 15, file: StaticString = #filePath, line: UInt = #line) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while isBusy && Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertFalse(isBusy, "the chamber did not settle", file: file, line: line)
    }

    func cutOnce(_ url: URL) async throws -> Item {
        store.add([url])
        store.pullTrigger()
        try await waitIdle()
        let item = try XCTUnwrap(store.selected)
        XCTAssertTrue(item.isDone, "the cut finished: \(item.failureMessage ?? "")")
        return item
    }

    /// A horizontal stroke across the cut-out at `share` of its height.
    func band(_ cut: RasterImage, at share: Double) -> [CGPoint] {
        let y = Double(cut.height) * share
        return [CGPoint(x: Double(cut.width) * 0.1, y: y), CGPoint(x: Double(cut.width) * 0.9, y: y)]
    }

    func alpha(_ url: URL?, x: Double, y: Double) throws -> Float {
        let img = try RasterImage.load(try XCTUnwrap(url))
        return img.alpha(Int(Double(img.height) * y) * img.width + Int(Double(img.width) * x))
    }
}
