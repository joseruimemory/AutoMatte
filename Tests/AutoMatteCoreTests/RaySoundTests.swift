import XCTest
@testable import AutoMatteCore

/// The shot's sound: a WAV that macOS can play, loud in the middle and silent at both ends.
final class RaySoundTests: XCTestCase {
    func testTheShotIsAPlayableWAV() {
        let data = RaySound.wav(rate: 44_100, seconds: 0.55)
        let n = Int(44_100 * 0.55)
        XCTAssertEqual(data.count, 44 + n * 2)
        XCTAssertEqual(String(decoding: data[0..<4], as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: data[8..<16], as: UTF8.self), "WAVEfmt ")
        XCTAssertEqual(String(decoding: data[36..<40], as: UTF8.self), "data")
        let samples = (0..<n).map { i in Int16(littleEndian: data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 44 + i * 2, as: Int16.self) }) }
        XCTAssertGreaterThan(samples.map { abs(Int($0)) }.max() ?? 0, 12_000, "loud enough to hear")
        XCTAssertLessThan(abs(Int(samples[0])), 200, "no click at the start")
        XCTAssertLessThan(abs(Int(samples[n - 1])), 200, "no click at the end")
    }
}
