import AppKit
import SwiftUI
import XCTest
@testable import AutoMatteApp

/// RGA3-02: the window opens where it was left. SwiftUI puts the window at its saved frame (`NSWindow Frame main`) with
/// the full-size content style, and only then does `styleMainWindow` give it the chamber's look, which takes that style
/// away. That used to move the window up by the title bar, 32 pt, on every launch, until it reached the menu bar.
///
/// The package tests have no app scene, so the window is made here as SwiftUI makes it: a titled window with full-size
/// content whose content is a SwiftUI view of fixed size (340 × 480, the chamber), which the window follows as the
/// `.contentSize` scene does. On Error Ray's real window the same sequence gives the same frames.
@MainActor
final class WindowPlacementTests: XCTestCase {
    private func settle(_ seconds: TimeInterval = 0.5) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func testTheChamberLookKeepsTheWindowWhereItWasLeft() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: Color.clear.frame(width: 340, height: 480))

        // The window as SwiftUI opens it at its saved frame: full-size content, the content under the title bar.
        let left = NSRect(x: 1073, y: 481, width: 340, height: 512)
        window.setFrame(left, display: false)
        settle()
        XCTAssertEqual(window.frame, left, "precondition: the window stands at its saved frame")
        XCTAssertEqual(window.contentRect(forFrameRect: window.frame).height, left.height, "precondition: full-size content")

        AppDelegate.styleChamber(window)
        settle()

        XCTAssertEqual(window.frame.origin, left.origin, "the window opens where it was left, not a title bar higher")
        XCTAssertEqual(window.frame.size, left.size, "the same size")
        XCTAssertEqual(window.contentRect(forFrameRect: window.frame).height, 480, "the chamber below the title bar")
        XCTAssertFalse(window.styleMask.contains(.fullSizeContentView))
        XCTAssertEqual(window.titleVisibility, .hidden)
    }
}
