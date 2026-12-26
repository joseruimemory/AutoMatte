import AutoMatteCore
import XCTest
@testable import AutoMatteApp

/// RGB-11 and RGA-07: the store keeps everything it persists (the shot counter, mute, the tuning) in the defaults it
/// is given, and works in the folder it is given. The tests use their own of both: never the runner's `xctest`
/// domain, never the app's settings, never the app's `$TMPDIR/AutoMatte`.
@MainActor
final class StoreDefaultsTests: StoreTestCase {
    func testCounterMuteAndTuningLiveInTheStoresOwnDefaults() async throws {
        let runnerLifetime = UserDefaults.standard.object(forKey: "automatte.lifetime") as? Int
        _ = try await cutOnce(try picture())
        XCTAssertEqual(store.lifetimeCuts, 1)
        XCTAssertEqual(suite.defaults.integer(forKey: "automatte.lifetime"), 1, "the counter is in the store's defaults")
        XCTAssertTrue(suite.defaults.bool(forKey: "am.muted"), "mute is in the store's defaults")
        XCTAssertEqual(UserDefaults.standard.object(forKey: "automatte.lifetime") as? Int, runnerLifetime,
                       "the runner's domain is untouched")

        let relaunched = Store(defaults: suite.defaults, root: root.url)
        XCTAssertTrue(relaunched.isMuted, "mute survives a relaunch")
        XCTAssertEqual(relaunched.lifetimeCuts, 1)

        suite.defaults.set(30.0, forKey: Keys.shadowTolerance)
        suite.defaults.set(true, forKey: Keys.visionOnly)
        let o = AppSettings.options(in: suite.defaults)
        XCTAssertEqual(o.shadowTolerance, 30)
        XCTAssertTrue(o.visionOnly)
        let fresh = TestDefaults()
        defer { fresh.remove() }
        AppSettings.register(in: fresh.defaults)
        XCTAssertEqual(AppSettings.options(in: fresh.defaults).shadowTolerance, 45, "registered defaults, per suite")
    }

    func testTheStoreWorksInItsOwnFolderAndClearLeavesTheAppsFolderAlone() async throws {
        let appFolder = Store.defaultRoot
        try FileManager.default.createDirectory(at: appFolder, withIntermediateDirectories: true)
        let sentinel = appFolder.appendingPathComponent("raygun-sentinel-\(UUID().uuidString).txt")
        try Data("the app's own work".utf8).write(to: sentinel)
        defer { try? FileManager.default.removeItem(at: sentinel) }

        let item = try await cutOnce(try picture())
        let cut = try XCTUnwrap(item.cut).standardizedFileURL.path
        XCTAssertTrue(cut.hasPrefix(root.url.standardizedFileURL.path), "the cut is in the store's folder: \(cut)")
        store.clear()
        XCTAssertTrue(FileManager.default.fileExists(atPath: sentinel.path), "clear() must not empty the app's work folder")
    }
}
