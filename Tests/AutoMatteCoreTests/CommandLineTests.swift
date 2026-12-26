import Foundation
import XCTest

/// The `automatte` tool, run as built next to the tests: `--vision-only` is Raybox's «AI subject» engine (the
/// subject mask alone), as in the app.
final class CommandLineTests: XCTestCase {
    private func tool() throws -> URL {
        let products = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        let url = products.appendingPathComponent("automatte")
        guard FileManager.default.isExecutableFile(atPath: url.path) else { throw XCTSkip("automatte not built at \(url.path)") }
        return url
    }

    private func run(_ arguments: [String]) throws -> (status: Int32, out: String, err: String) {
        let p = Process()
        p.executableURL = try tool()
        p.arguments = arguments
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        try p.run()
        let o = out.fileHandleForReading.readDataToEndOfFile(), e = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: o, as: UTF8.self), String(decoding: e, as: UTF8.self))
    }

    func testVisionOnlyIsAnOption() throws {
        XCTAssertTrue(try run(["--help"]).out.contains("--vision-only"), "the help lists --vision-only")
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("raygun-missing-\(UUID().uuidString).png")
        let r = try run(["--vision-only", missing.path, "-o", FileManager.default.temporaryDirectory.path])
        XCTAssertFalse(r.err.contains("unknown option"), r.err)
        XCTAssertTrue(r.err.contains("Cannot read image"), "the option is taken, and the tool goes on to the image: \(r.err)")
        XCTAssertEqual(r.status, 1)
    }
}
