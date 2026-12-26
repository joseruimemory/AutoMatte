import AutoMatteCore
import CoreGraphics
import XCTest
@testable import AutoMatteApp

/// RGA-02: the engine's failures read as text in the user's language, not as the system's «The operation couldn't
/// be completed (…MatteError error 0.)».
@MainActor
final class ErrorTextTests: StoreTestCase {
    private struct NoSubject: ForegroundMaskProvider {
        func mask(for image: CGImage) throws -> [Float]? { nil }
    }

    func testNothingFoundReadsAsTextInBothLanguages() async throws {
        XCTAssertEqual(MatteError.nothingFound.localizedDescription, "No object found to cut out")
        let portuguese = try RenderSnapshotTests.bundle(onlyWith: "pt-PT")
        try await MainBundleSwap.with(portuguese) {
            XCTAssertEqual(MatteError.nothingFound.localizedDescription, "Não há nenhum objecto para recortar")
        }
    }

    /// The normal failure of the AI SUBJECT engine: no subject. The chamber says so in words.
    func testAVisionOnlyCutWithoutASubjectSaysSo() async throws {
        store.maskProvider = NoSubject()
        suite.defaults.set(true, forKey: Keys.visionOnly)
        store.add([try picture()])
        store.pullTrigger()
        try await waitIdle()
        XCTAssertEqual(store.selected?.failureMessage, "No object found to cut out")
    }
}
