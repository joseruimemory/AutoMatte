import Foundation
import AVFoundation

/// Motor sonoro unificado do Arsenal Ray Guns (mola dispersiva física de 40 estágios — preset 05 seco).
@MainActor
final class AMRaySoundEngine {
    static let shared = AMRaySoundEngine()

    var isMuted: Bool = UserDefaults.standard.bool(forKey: "am.muted") {
        didSet { UserDefaults.standard.set(isMuted, forKey: "am.muted") }
    }

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format: AVAudioFormat
    private var isStarted = false

    private var zapBuffer: AVAudioPCMBuffer?
    private var armBuffer: AVAudioPCMBuffer?
    private var holsterBuffer: AVAudioPCMBuffer?
    private var missBuffer: AVAudioPCMBuffer?

    private init() {
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        self.format = fmt
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: fmt)
        engine.mainMixerNode.outputVolume = 0.85

        zapBuffer = Self.makeZapBuffer(format: fmt)
        armBuffer = Self.makeArmBuffer(format: fmt)
        holsterBuffer = Self.makeHolsterBuffer(format: fmt)
        missBuffer = Self.makeMissBuffer(format: fmt)
    }

    private func ensureStarted() {
        guard !isStarted else { return }
        do {
            try engine.start()
            isStarted = true
        } catch {
            isStarted = false
        }
    }

    private func play(_ buffer: AVAudioPCMBuffer?) {
        guard !isMuted, let buffer else { return }
        ensureStarted()
        guard isStarted else { return }
        player.stop()
        player.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
        player.play()
    }

    func playZap()     { play(zapBuffer) }
    func playArm()     { play(armBuffer) }
    func playHolster() { play(holsterBuffer) }
    func playMiss()    { play(missBuffer) }

    /// Preset 05 seco: mola dispersiva de 40 estágios all-pass (cauda firme de 0,44 s).
    static func makeZapBuffer(format: AVAudioFormat) -> AVAudioPCMBuffer {
        let sr = format.sampleRate
        let duration = 0.44
        let count = Int(sr * duration)
        let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        buf.frameLength = AVAudioFrameCount(count)
        let data = buf.floatChannelData![0]

        let stages = 40
        let a: Double = 0.72
        var xPrev = [Double](repeating: 0, count: stages)
        var yPrev = [Double](repeating: 0, count: stages)
        var raw = [Double](repeating: 0, count: count)

        for i in 0..<count {
            let t = Double(i) / sr
            var exc = 0.0
            if t < 0.0045 {
                let p = t / 0.0045
                exc = sin(p * .pi) * 2.2
            }
            let burstEnv = exp(-t * 28.0)
            let snap = sin(2.0 * .pi * (2400.0 * exp(-t * 14.0)) * t) * 0.25 * burstEnv
            var s = exc + snap
            for k in 0..<stages {
                let y = -a * s + xPrev[k] + a * yPrev[k]
                xPrev[k] = s
                yPrev[k] = y
                s = y
            }
            raw[i] = s
        }

        let echoDelay = Int(0.088 * sr)
        for i in 0..<count {
            let t = Double(i) / sr
            var v = raw[i]
            if i >= echoDelay { v += raw[i - echoDelay] * 0.18 }
            let dryFade = exp(-t * 5.8)
            let gate = t > 0.34 ? max(0.0, 1.0 - (t - 0.34) / 0.10) : 1.0
            data[i] = Float(tanh(v * 0.95) * 0.78 * dryFade * gate)
        }
        return buf
    }

    static func makeArmBuffer(format: AVAudioFormat) -> AVAudioPCMBuffer {
        let sr = format.sampleRate
        let count = Int(sr * 0.13)
        let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        buf.frameLength = AVAudioFrameCount(count)
        let data = buf.floatChannelData![0]
        var phase = 0.0
        for i in 0..<count {
            let t = Double(i) / sr
            let freq = 420.0 + 780.0 * (t / 0.13)
            phase += 2.0 * .pi * freq / sr
            let env = min(1.0, t / 0.008) * exp(-t * 18.0)
            data[i] = Float(sin(phase) * 0.28 * env)
        }
        return buf
    }

    static func makeHolsterBuffer(format: AVAudioFormat) -> AVAudioPCMBuffer {
        let sr = format.sampleRate
        let count = Int(sr * 0.11)
        let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        buf.frameLength = AVAudioFrameCount(count)
        let data = buf.floatChannelData![0]
        var phase = 0.0
        for i in 0..<count {
            let t = Double(i) / sr
            let freq = 760.0 - 440.0 * (t / 0.11)
            phase += 2.0 * .pi * freq / sr
            let env = min(1.0, t / 0.006) * exp(-t * 22.0)
            data[i] = Float(sin(phase) * 0.24 * env)
        }
        return buf
    }

    static func makeMissBuffer(format: AVAudioFormat) -> AVAudioPCMBuffer {
        let sr = format.sampleRate
        let count = Int(sr * 0.14)
        let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        buf.frameLength = AVAudioFrameCount(count)
        let data = buf.floatChannelData![0]
        for i in 0..<count {
            let t = Double(i) / sr
            let env = min(1.0, t / 0.004) * exp(-t * 24.0)
            data[i] = Float(sin(2.0 * .pi * 155.0 * t) * 0.35 * env)
        }
        return buf
    }
}
