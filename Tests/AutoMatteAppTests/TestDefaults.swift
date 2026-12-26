import Foundation

/// A throwaway defaults suite for one test: the app's settings never touch the test runner's or the app's own domain.
/// It lives at a path in a temporary folder of its own, never in ~/Library/Preferences: a named suite emptied with
/// `removePersistentDomain` leaves its empty file there, 64 of them per full run of the seven apps (RGA2-06).
struct TestDefaults {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("raygun-tests-automatte-defaults-\(UUID().uuidString)", isDirectory: true)
    let name: String
    let defaults: UserDefaults

    init() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        name = folder.appendingPathComponent("defaults").path
        defaults = UserDefaults(suiteName: name)!
    }

    func remove() {
        defaults.removePersistentDomain(forName: name)
        CFPreferencesAppSynchronize(name as CFString)
        try? FileManager.default.removeItem(at: folder)
    }
}

/// A throwaway work folder for one test's Store, never the app's own `$TMPDIR/AutoMatte`.
struct TestRoot {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("raygun-tests-automatte-\(UUID().uuidString)",
                                                                               isDirectory: true)
    func remove() { try? FileManager.default.removeItem(at: url) }
}
