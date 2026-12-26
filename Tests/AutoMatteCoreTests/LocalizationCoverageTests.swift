import Foundation
import XCTest

/// Every string the code shows must be in the `.strings` tables, or it reaches the user as its bare English key
/// (and Portuguese users get English). This runs Apple's source extractor (`xcstringstool extract`: SwiftUI literals,
/// `String(localized:)`, `NSLocalizedString`) over `Sources/` and fails on any key `en.lproj` lacks
/// (`LocalizationStringsTests` keeps `pt-PT.lproj` in step with it). Placeholders are compared loosely (the light
/// extractor writes `%arg` where the compiler writes `%lld` or `%@`). `Scripts/l10n-extract.sh` lists the same keys.
final class LocalizationCoverageTests: XCTestCase {
    private static let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func normalised(_ key: String) -> String {
        key.replacingOccurrences(of: #"%(\d+\$)?(arg|lld|llu|ld|lu|d|u|@|lf|f|\.\d+f)"#, with: "%", options: .regularExpression)
    }

    func testEverySourceStringIsInTheTables() throws {
        let fm = FileManager.default
        let sources = try XCTUnwrap(fm.enumerator(at: Self.repo.appendingPathComponent("Sources"), includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }.map(\.path)
        XCTAssertFalse(sources.isEmpty)
        let out = fm.temporaryDirectory.appendingPathComponent("raygun-l10n-\(UUID().uuidString)")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: out) }

        let extract = Process()
        extract.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        extract.arguments = ["xcstringstool", "extract", "--SwiftUI", "--modern-localizable-strings",
                             "--legacy-localizable-strings", "-o", out.path] + sources
        extract.standardError = FileHandle.nullDevice
        do { try extract.run() } catch { throw XCTSkip("xcstringstool is not available: \(error)") }
        extract.waitUntilExit()
        XCTAssertEqual(extract.terminationStatus, 0)

        var keys = Set<String>()
        for file in try fm.contentsOfDirectory(at: out, includingPropertiesForKeys: nil) where file.pathExtension == "stringsdata" {
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            for case let table as [[String: Any]] in (json["tables"] as? [String: Any] ?? [:]).values {
                keys.formUnion(table.compactMap { $0["key"] as? String })
            }
        }
        XCTAssertGreaterThan(keys.count, 50, "the extractor found the app's strings")

        let data = try Data(contentsOf: Self.repo.appendingPathComponent("Resources/en.lproj/Localizable.strings"))
        let table = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
        let known = Set(table.keys.map(Self.normalised))
        let missing = keys.filter { !known.contains(Self.normalised($0)) }.sorted()
        XCTAssertEqual(missing, [], "in the code but not in Resources/en.lproj and pt-PT.lproj (run Scripts/l10n-extract.sh)")
    }
}
