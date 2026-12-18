// Lemonyde: original code, MIT licensed (see LICENSE).
// Uses AudioKit (MIT) and SoundpipeAudioKit (MIT). Compiled only when the packages are present.
#if canImport(SoundpipeAudioKit)
import AVFoundation
import AudioKit
import SoundpipeAudioKit

/// One offline AudioKit graph:  AudioPlayer -> TimePitch (time stretch) -> PitchShifter (pitch, SoundpipeAudioKit).
/// The graph is rendered by hand in small steps, so the pitch shift can follow the edited pitch curve every few milliseconds.
private final class KitSession {
    let engine: AudioEngine
    let player: AudioPlayer
    let timePitch: TimePitch
    let shifter: PitchShifter
    let outBuf: AVAudioPCMBuffer
    let sr: Double
    let latency: Int

    init?(sampleRate: Double) {
        Settings.disableAVAudioSessionCategoryManagement = true   // never touch the app's or host's audio session
        Settings.sampleRate = sampleRate
        let eng = AudioEngine(), pl = AudioPlayer()
        let tp = TimePitch(pl)
        let ps = PitchShifter(tp, shift: 0, windowSize: 512, crossfade: 256)
        eng.output = ps
        _ = eng.startTest(totalDuration: 1)   // switches the engine to offline manual rendering and starts it
        guard eng.avEngine.isInManualRenderingMode,
              let b = AVAudioPCMBuffer(pcmFormat: eng.avEngine.manualRenderingFormat, frameCapacity: 4096) else { return nil }
        engine = eng; player = pl; timePitch = tp; shifter = ps; outBuf = b; sr = sampleRate
        latency = Int(((tp.avAudioNode as? AVAudioUnit)?.auAudioUnit.latency ?? 0) * sampleRate)
    }

    /// Time-stretches `seg` to `outLen` samples (rate = input length / output length) and pitch-shifts it by `shift(pos)`
    /// semitones, where `pos` is the output position in samples.
    func process(_ seg: [Float], outLen: Int, rate: Float, shift: (Int) -> Float) -> [Float]? {
        guard !seg.isEmpty, outLen > 0, let fmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2),
              let inBuf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(seg.count)) else { return nil }
        inBuf.frameLength = AVAudioFrameCount(seg.count)
        for c in 0..<2 { seg.withUnsafeBufferPointer { inBuf.floatChannelData![c].update(from: $0.baseAddress!, count: seg.count) } }
        player.stop()
        engine.avEngine.reset()                       // clears delay lines and stretch state between pieces
        timePitch.rate = AUValue(min(max(rate, 1.0 / 32), 32))
        timePitch.pitch = 0
        shifter.shift = 0
        player.buffer = inBuf
        player.play()
        let total = outLen + latency
        var out = [Float](); out.reserveCapacity(total)
        while out.count < total {
            let n = min(Pitch.hop, total - out.count)
            shifter.shift = AUValue(min(max(shift(max(0, out.count - latency)), -24), 24))
            guard let status = try? engine.avEngine.renderOffline(AVAudioFrameCount(n), to: outBuf), status == .success,
                  outBuf.frameLength > 0 else { break }
            out.append(contentsOf: UnsafeBufferPointer(start: outBuf.floatChannelData![0], count: Int(outBuf.frameLength)))
        }
        player.stop()
        guard out.count > latency else { return nil }
        var r = Array(out[latency...])
        if r.count < outLen { r += [Float](repeating: 0, count: outLen - r.count) }
        return Array(r.prefix(outLen))
    }

    func close() { engine.stop() }
}

enum AudioKitRenderer {
    private static let lock = NSLock()   // AudioKit's settings are global, so only one render runs at a time

    /// Returns nil if AudioKit could not render, so the caller can fall back to the built-in engine.
    static func render(_ x: [Float], sr: Float, orig: [Float], ed: [Float], segs: [Seg], sib: [Bool], sibDb: Float) -> [Float]? {
        let N = x.count
        guard N > 0, !orig.isEmpty, ed.count == orig.count else { return x }
        let tm = Pitch.timeMap(segs: segs, n: N), M = max(1, tm.outLength)
        let ct = Pitch.controls(ed: ed, segs: segs, sr: sr)
        func fr(_ k: Int) -> Int { min(max(Int((Float(k - Pitch.off) / Float(Pitch.hop)).rounded()), 0), orig.count - 1) }

        // Pitch shift per frame (semitones), and the formant pre-warp that keeps the wanted formants after the shifter
        var P = [Float](repeating: 0, count: orig.count), fw = P
        for i in 0..<orig.count where !orig[i].isNaN && !ct.pitch[i].isNaN {
            P[i] = ct.pitch[i] - orig[i]
            fw[i] = min(max(ct.formant[i] - P[i], -12), 12)
        }
        let sg = Pitch.sibilanceGain(count: orig.count, sib: sib, db: sibDb)
        let src = Pitch.formantWarp(x, sr: sr, orig: orig, formant: fw, sibGain: sg)

        lock.lock(); defer { lock.unlock() }
        var session: KitSession?
        defer { session?.close() }
        var y = [Float](repeating: 0, count: M)
        for pc in tm.pieces {
            let len = pc.s1 - pc.s0
            guard len > 0 else { continue }
            let scale = max(pc.scale, 0.05), o0 = Int((pc.o0 + pc.lead).rounded())
            let lo = fr(pc.s0), hi = max(lo, fr(pc.s1 - 1))
            let maxShift = P[lo...hi].map { abs($0) }.max() ?? 0
            var piece: [Float]
            if abs(scale - 1) > 0.001 || maxShift > 0.02 {
                if session == nil { session = KitSession(sampleRate: Double(sr)) }
                guard let ks = session else { return nil }
                let Lo = max(1, Int((Float(len) * scale).rounded()))
                guard let out = ks.process(Array(src[pc.s0..<pc.s1]), outLen: Lo, rate: Float(len) / Float(Lo),
                                           shift: { pos in P[fr(pc.s0 + Int(Float(pos) / scale))] }) else { return nil }
                piece = out
                let f = min(piece.count / 2, Int(sr * 0.002))          // 2 ms fades hide seams between processed pieces
                for i in 0..<f { let g = Float(i) / Float(f); piece[i] *= g; piece[piece.count - 1 - i] *= g }
            } else {
                piece = Array(src[pc.s0..<pc.s1])
            }
            for j in 0..<piece.count {
                let o = o0 + j
                if o < M { y[o] += piece[j] * ct.gain[fr(pc.s0 + Int(Float(j) / scale))] }
            }
        }
        return y
    }
}
#endif
