// Lemonyde: original code, MIT licensed (see LICENSE).
import Foundation

/// Which DSP engine renders the edit.
enum DSPEngine: String, CaseIterable {
    case audioKit = "AudioKit"   // SoundpipeAudioKit pitch shifter + AudioKit time stretch (formants pre-warped by Lemonyde)
    case builtIn = "Built-in"    // Lemonyde's own TD-PSOLA engine (formant-preserving, no dependencies)
}

enum Renderer {
    static var audioKitAvailable: Bool {
        #if canImport(SoundpipeAudioKit)
        return true
        #else
        return false
        #endif
    }

    /// Renders the edited audio. If AudioKit is unavailable or fails, the built-in engine is used instead.
    static func render(_ x: [Float], sr: Float, orig: [Float], ed: [Float], segs: [Seg], sib: [Bool], sibDb: Float,
                       engine: DSPEngine) -> [Float] {
        #if canImport(SoundpipeAudioKit)
        if engine == .audioKit,
           let out = AudioKitRenderer.render(x, sr: sr, orig: orig, ed: ed, segs: segs, sib: sib, sibDb: sibDb) { return out }
        #endif
        return Pitch.render(x, sr: sr, orig: orig, ed: ed, segs: segs, sib: sib, sibDb: sibDb)
    }
}
