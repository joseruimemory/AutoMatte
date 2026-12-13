import Foundation

/// The sound of a shot, made here rather than taken from the system's (Rui, 13-Dec-2026: «gostava do tiro mais Sci-fi,
/// tipo flash gordon»): the ray gun of the old serials, a buzzing tone that falls from high to low and warbles as it
/// goes, over a short crackle of sparks.
public enum RaySound {
    /// The shot as a WAV file: 16-bit mono PCM.
    public static func wav(rate: Int = 44_100, seconds: Double = 0.55) -> Data {
        let n = Int(Double(rate) * seconds)
        var samples = [Int16](repeating: 0, count: n)
        var phase = 0.0
        var seed: UInt32 = 0x2545_F491
        for i in 0..<n {
            let t = Double(i) / Double(rate)
            // The pitch: from about 2.6 kHz down to 300 Hz, wobbling 18 % up and down 35 times a second.
            let f = (2_300 * exp(-6 * t) + 300) * (1 + 0.18 * sin(2 * .pi * 35 * t))
            // The phase adds up step by step, so the fall and the wobble stay smooth.
            phase += 2 * .pi * f / Double(rate)
            // A sine pushed towards a square: the buzz of the old ray guns.
            let tone = tanh(2.5 * sin(phase)) / tanh(2.5)
            // Sparks: white noise over the first 60 ms.
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let spark = (Double(seed >> 8) / Double(1 << 23) - 1) * max(0, 1 - t / 0.06)
            // Up in 3 ms, dying away, and down to nothing over the last 20 ms: no click at either end.
            let envelope = min(1, t / 0.003) * exp(-3.5 * t) * min(1, (seconds - t) / 0.02)
            let s = (0.75 * tone + 0.3 * spark) * envelope * 0.7
            samples[i] = Int16(max(-1, min(1, s)) * 32_767)
        }
        var data = Data(capacity: 44 + n * 2)
        func text(_ s: String) { data.append(contentsOf: Array(s.utf8)) }
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        text("RIFF"); u32(UInt32(36 + n * 2)); text("WAVE")
        text("fmt "); u32(16); u16(1); u16(1); u32(UInt32(rate)); u32(UInt32(rate * 2)); u16(2); u16(16)
        text("data"); u32(UInt32(n * 2))
        for s in samples { withUnsafeBytes(of: s.littleEndian) { data.append(contentsOf: $0) } }
        return data
    }
}
