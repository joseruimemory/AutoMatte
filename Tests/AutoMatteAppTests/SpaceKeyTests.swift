import XCTest
@testable import AutoMatteApp

/// RGA2-09: what Space does in the chamber (contract §7: «It never fires»), as in group B (RGB-13). With a result it
/// shows the original; with none it does nothing and is swallowed, so it never reaches the focused button, which with
/// the Mac's keyboard navigation could be the ZAP trigger. The key monitor in `AutoMatteApp` follows this decision.
@MainActor
final class SpaceKeyTests: XCTestCase {
    func testSpaceWithoutAResultIsSwallowedAndNeverReachesTheTrigger() {
        XCTAssertEqual(Store.spaceKeyAction(isPlainSpace: true, inMainWindow: true, textHasFocus: false, hasResult: false), .swallow)
        XCTAssertEqual(Store.spaceKeyAction(isPlainSpace: true, inMainWindow: true, textHasFocus: false, hasResult: true), .toggle)
    }

    func testOtherWindowsModifiedSpaceAndTextFieldsKeepTheirSpace() {
        for hasResult in [false, true] {
            XCTAssertEqual(Store.spaceKeyAction(isPlainSpace: true, inMainWindow: true, textHasFocus: true, hasResult: hasResult), .passThrough, "a text field keeps its Space")
            XCTAssertEqual(Store.spaceKeyAction(isPlainSpace: false, inMainWindow: true, textHasFocus: false, hasResult: hasResult), .passThrough, "⌥Space and friends are not ours")
            XCTAssertEqual(Store.spaceKeyAction(isPlainSpace: true, inMainWindow: false, textHasFocus: false, hasResult: hasResult), .passThrough, "Settings, panels and the aiming gun keep their Space")
        }
    }
}
