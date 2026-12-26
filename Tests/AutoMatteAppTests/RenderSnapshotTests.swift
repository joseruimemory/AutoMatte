import AppKit
import AutoMatteCore
import ObjectiveC
import SwiftUI
import XCTest
@testable import AutoMatteApp

/// Visual check without a screen: renders the window offscreen (SwiftUI ImageRenderer) in four states (no image,
/// armed, DESCARREGADA, the erase brush in hand), light and dark, in Portuguese and in English, into two contact
/// sheets. Runs only when RAYGUN_RENDER_DIR names an output folder; a normal `swift test` skips it.
/// Each language comes from its own `.strings` table: the test puts a bundle that holds only that `.lproj` in place
/// of the main bundle while it renders.
@MainActor
final class RenderSnapshotTests: XCTestCase {
    private static let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    func testContactSheets() async throws {
        guard let dir = ProcessInfo.processInfo.environment["RAYGUN_RENDER_DIR"] else {
            throw XCTSkip("set RAYGUN_RENDER_DIR to render the contact sheets")
        }
        let out = URL(fileURLWithPath: dir, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let suite = TestDefaults(), root = TestRoot()
        defer { suite.remove(); root.remove() }
        AppSettings.register(in: suite.defaults)
        _ = suite.defaults.bool(forKey: "raygun.render") // fix the defaults domain before any bundle swap

        for (language, suffix) in [("pt-PT", "pt"), ("en", "en")] {
            let bundle = try Self.bundle(onlyWith: language)
            try await MainBundleSwap.with(bundle) {
                try await renderSheet(to: out.appendingPathComponent("AutoMatte-\(suffix).png"), language: language,
                                      defaults: suite.defaults, root: root.url)
            }
        }
    }

    private func renderSheet(to url: URL, language: String, defaults: UserDefaults, root: URL) async throws {
        let source = try ChamberChargeTests.boxPNG(width: 300, height: 200)
        defer { try? FileManager.default.removeItem(at: source) }
        let stores = (0..<4).map { _ in Store(defaults: defaults, root: root) }
        for store in stores {
            store.isMuted = true
            store.maskProvider = BoxMask()
        }
        let (empty, armed, spent, brush) = (stores[0], stores[1], stores[2], stores[3])
        _ = empty
        armed.add([source])
        for store in [spent, brush] {
            store.add([source])
            store.pullTrigger()
        }
        for _ in 0..<1500 where [spent, brush].contains(where: { $0.items.contains { $0.isWorking || $0.isQueued } }) {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(spent.isChamberSpent)
        brush.selectTouchTool(.erase)

        let row = { (scheme: ColorScheme) in
            HStack(spacing: 0) {
                ForEach(stores.indices, id: \.self) { i in
                    MainView().environmentObject(stores[i]).defaultAppStorage(defaults)
                }
            }
            .environment(\.colorScheme, scheme)
        }
        let sheet = VStack(spacing: 0) { row(.light); row(.dark) }
            .environment(\.locale, Locale(identifier: language))
            .environment(\.brushReadsTheMouse, false) // ImageRenderer cannot draw the brush's AppKit view
        let renderer = ImageRenderer(content: sheet)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage)
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try png.write(to: url)
        for store in stores { store.clear() }
    }

    /// A bundle whose sole localization is `language`, with that table copied from Resources/.
    static func bundle(onlyWith language: String) throws -> Bundle {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("raygun-\(language)-\(UUID().uuidString).bundle")
        let resources = root.appendingPathComponent("Contents/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleDevelopmentRegion": language, "CFBundleIdentifier": "raygun.render.\(language)"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: root.appendingPathComponent("Contents/Info.plist"))
        try FileManager.default.copyItem(at: repo.appendingPathComponent("Resources/\(language).lproj"),
                                         to: resources.appendingPathComponent("\(language).lproj"))
        return try XCTUnwrap(Bundle(url: root))
    }
}

/// Swaps `Bundle.main` for another bundle while a block runs (test-only).
@MainActor
enum MainBundleSwap {
    nonisolated(unsafe) static var replacement: Bundle?

    static func with(_ bundle: Bundle, _ body: () async throws -> Void) async throws {
        replacement = bundle
        let original = class_getClassMethod(Bundle.self, #selector(getter: Bundle.main))!
        let swapped = class_getClassMethod(MainBundleSwapTarget.self, #selector(MainBundleSwapTarget.raygunMain))!
        method_exchangeImplementations(original, swapped)
        defer { method_exchangeImplementations(original, swapped) }
        try await body()
    }
}

final class MainBundleSwapTarget: NSObject {
    @objc class func raygunMain() -> Bundle { MainBundleSwap.replacement! }
}
