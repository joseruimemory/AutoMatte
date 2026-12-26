import Foundation
import XCTest

/// English and PT-PT through `.strings` files with English keys (`Resources/en.lproj`, `Resources/pt-PT.lproj`):
/// both tables carry the same keys, with the same placeholders. The app is «AutoMatte Ray», as in Raybox, while the
/// bundle identifier, the executable and the command-line tool keep their names.
final class LocalizationStringsTests: XCTestCase {
    private static let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private static func table(_ language: String) throws -> [String: String] {
        let url = repo.appendingPathComponent("Resources/\(language).lproj/Localizable.strings")
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        return try XCTUnwrap(plist as? [String: String], "\(language) table does not parse")
    }

    /// Format placeholders with positions and flags removed, sorted: "%1$@ · %2$d" → ["@", "d"].
    static func placeholders(_ s: String) -> [String] {
        let pattern = #"%(?:\d+\$)?[-+ #0]*\d*(?:\.\d+)?((?:hh|h|ll|l|q|z|t|j)?[@dDiuUxXoOfeEgGcCsSpaA])"#
        let regex = try! NSRegularExpression(pattern: pattern)
        let text = s.replacingOccurrences(of: "%%", with: "")
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map {
            String(text[Range($0.range(at: 1), in: text)!])
        }.sorted()
    }

    func testBothTablesHaveTheSameKeys() throws {
        let en = try Self.table("en"), pt = try Self.table("pt-PT")
        XCTAssertGreaterThan(en.count, 100)
        XCTAssertEqual(Set(en.keys).subtracting(pt.keys).sorted(), [], "keys only in English")
        XCTAssertEqual(Set(pt.keys).subtracting(en.keys).sorted(), [], "keys only in Portuguese")
        for (key, english) in en {
            guard let portuguese = pt[key] else { continue }
            XCTAssertEqual(Self.placeholders(english), Self.placeholders(portuguese), "placeholders differ: «\(key)»")
            XCTAssertFalse(portuguese.isEmpty, "empty Portuguese for «\(key)»")
        }
    }

    func testTheAppIsAutoMatteRay() throws {
        let data = try Data(contentsOf: Self.repo.appendingPathComponent("Resources/Info.plist"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertEqual(plist["CFBundleName"] as? String, "AutoMatte Ray")
        XCTAssertEqual(plist["CFBundleDisplayName"] as? String, "AutoMatte Ray")
        XCTAssertEqual(plist["CFBundleIdentifier"] as? String, "io.github.joseruimemory.AutoMatte",
                       "the Accessibility permission and the settings hang on the identifier")
        XCTAssertEqual(plist["CFBundleExecutable"] as? String, "AutoMatte")
        XCTAssertEqual(plist["CFBundleDevelopmentRegion"] as? String, "en", "other languages fall back to English")
        XCTAssertEqual(Set(plist["CFBundleLocalizations"] as? [String] ?? []), ["en", "pt-PT", "pt"])

        let script = try String(contentsOf: Self.repo.appendingPathComponent("Scripts/build-app.sh"), encoding: .utf8)
        XCTAssertTrue(script.contains(#"APP="build/AutoMatte Ray.app""#), "the bundle is built as AutoMatte Ray.app")
        XCTAssertTrue(script.contains("pt.lproj"), "pt gets the PT-PT text")

        let en = try Self.table("en"), pt = try Self.table("pt-PT")
        for (table, name) in [(en, "en"), (pt, "pt-PT")] {
            let stale = table.filter { key, value in
                (key + value).replacingOccurrences(of: "AutoMatte Ray", with: "").replacingOccurrences(of: "AUTOMATTE RAY", with: "")
                    .range(of: "automatte", options: .caseInsensitive) != nil
            }
            XCTAssertEqual(stale.keys.sorted(), [], "\(name): the app's name without «Ray»")
        }
        XCTAssertEqual(pt["Quit AutoMatte Ray"], "Sair do AutoMatte Ray")
    }
}
