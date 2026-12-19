// Lemonyde: original code, MIT licensed (see LICENSE). Not derived from PitchNet or any AGPL code.
// Algorithms: YIN (de Cheveigné & Kawahara, 2002) and TD-PSOLA, both published techniques.
import Foundation

/// Per-note controls. The meanings below are Lemonyde's own definitions.
struct NoteParams: Equatable, Codable {
    var mod: Float = 1        // scales pitch deviation around the note's centre: 0 flat, 1 original, 2 doubled
    var vibDepth: Float = 0   // added sine vibrato, semitones (peak)
    var vibRate: Float = 5.5  // vibrato rate, Hz
    var slopeL: Float = 0     // semitone offset at note start, easing to 0 over the first quarter of the note
    var slopeR: Float = 0     // semitone offset reached at note end, easing in over the last quarter
    var gainDb: Float = 0     // amplitude
    var formant: Float = 0    // formant shift, semitones (independent of pitch)
    var stretch: Float = 1    // note length scale (1 = original). Later audio moves along
}

struct Seg: Equatable, Codable { var a: Int; var b: Int; var gapAdd: Float = 0; var p = NoteParams() }   // frames [a, b); gapAdd = samples added to the gap before this note (moves it in time)
struct Controls { var pitch: [Float]; var formant: [Float]; var gain: [Float] }

enum Pitch {
    static let hop = 256, off = 1024
    static func hz(_ m: Float) -> Float { 440 * pow(2, (m - 69) / 12) }

    /// MIDI pitch per frame (NaN where unvoiced). Frame k is centred at sample k*hop + off.
    static func track(_ x: [Float], sr: Float) -> [Float] {
        let D = 4, n = x.count / D
        var y = [Float](repeating: 0, count: n)
        for i in 0..<n { var s: Float = 0; for k in 0..<D { s += x[i * D + k] }; y[i] = s / Float(D) }
        let r = sr / Float(D), W = 512, tmin = max(2, Int(r / 800)), tmax = Int((r / 70).rounded(.up)), H = hop / D
        var out: [Float] = [], d = [Float](repeating: 0, count: tmax + 2), p = 0
        // Loudness gate relative to the loud parts of the clip (about -25 dB), so reverb tails and room noise are ignored
        var energies: [Float] = []
        y.withUnsafeBufferPointer { yp in
            var q = 0
            while q + W + tmax + 1 < n {
                var e: Float = 0
                for i in 0..<W { e += yp[q + i] * yp[q + i] }
                energies.append(e / Float(W)); q += H
            }
        }
        let loud = energies.filter { $0 > 1e-8 }.sorted()
        let gate = max(1e-5, (loud.isEmpty ? 0 : loud[Int(Float(loud.count - 1) * 0.95)]) * 3e-3)
        y.withUnsafeBufferPointer { yp in
            while p + W + tmax + 1 < n {
                defer { p += H }
                if energies[out.count] < gate { out.append(.nan); continue }
                for t in 1...tmax {
                    var s: Float = 0
                    for i in 0..<W { let q = yp[p + i] - yp[p + i + t]; s += q * q }
                    d[t] = s
                }
                var run: Float = 0
                for t in 1...tmax { run += d[t]; d[t] = run > 0 ? d[t] * Float(t) / run : 1 }
                var b = -1, t = tmin
                while t < tmax {
                    if d[t] < 0.15 { while t + 1 < tmax && d[t + 1] < d[t] { t += 1 }; b = t; break }
                    t += 1
                }
                if b < 2 { out.append(.nan); continue }
                let a = d[b - 1], c = d[b + 1], den = a - 2 * d[b] + c
                let tt = Float(b) + (den != 0 ? 0.5 * (a - c) / den : 0)
                out.append(69 + 12 * log2(r / tt / 440))
            }
        }
        return out
    }

    /// Splits voiced runs into notes whenever pitch moves more than a semitone from the running mean.
    static func segment(_ m: [Float]) -> [Seg] {
        var segs: [Seg] = [], cur: (a: Int, sum: Float, n: Int)? = nil
        func end(_ i: Int) { if let c = cur, i - c.a >= 4 { segs.append(Seg(a: c.a, b: i)) }; cur = nil }
        for i in 0..<m.count {
            if m[i].isNaN { end(i); continue }
            if let c = cur, abs(m[i] - c.sum / Float(c.n)) > 1 { end(i) }
            if cur == nil { cur = (i, 0, 0) }
            cur!.sum += m[i]; cur!.n += 1
        }
        end(m.count)
        // Short fragments that touch a neighbour are glides between notes: merge them into the closest-sounding neighbour
        func mean(_ s: Seg) -> Float {
            var t: Float = 0, c: Float = 0
            for i in s.a..<s.b where !m[i].isNaN { t += m[i]; c += 1 }
            return c > 0 ? t / c : 0
        }
        var changed = true
        while changed {
            changed = false
            for i in 0..<segs.count where segs[i].b - segs[i].a < 14 {
                let touchPrev = i > 0 && segs[i - 1].b == segs[i].a
                let touchNext = i + 1 < segs.count && segs[i].b == segs[i + 1].a
                guard touchPrev || touchNext else { continue }
                var target = touchPrev ? i - 1 : i + 1
                if touchPrev && touchNext {
                    let me = mean(segs[i]), dp = abs(mean(segs[i - 1]) - me), dn = abs(mean(segs[i + 1]) - me)
                    let longerPrev = segs[i - 1].b - segs[i - 1].a >= segs[i + 1].b - segs[i + 1].a
                    target = dp < dn ? i - 1 : (dn < dp ? i + 1 : (longerPrev ? i - 1 : i + 1))
                }
                if target < i { segs[target].b = segs[i].b } else { segs[target].a = segs[i].a }
                segs.remove(at: i); changed = true; break
            }
        }
        segs.removeAll { $0.b - $0.a < 10 }   // isolated blips are not notes
        return segs
    }

    static func noteName(_ midi: Float) -> String {
        let n = Int(midi.rounded()), names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        return names[((n % 12) + 12) % 12] + String(n / 12 - 1)
    }

    /// Unvoiced frames with a high zero-crossing rate and enough energy are treated as sibilants (s, sh, t).
    static func sibilant(_ x: [Float], orig: [Float]) -> [Bool] {
        var out = [Bool](repeating: false, count: orig.count)
        for k in 0..<orig.count where orig[k].isNaN {
            let c = k * hop + off, lo = max(1, c - 256), hi = min(x.count, c + 256)
            guard hi - lo > 64 else { continue }
            var z = 0, e: Float = 0
            for i in lo..<hi { if (x[i] >= 0) != (x[i - 1] >= 0) { z += 1 }; e += x[i] * x[i] }
            let n = Float(hi - lo)
            out[k] = Float(z) / n > 0.2 && e / n > 2.5e-5
        }
        return out
    }

    private static func smooth(_ a: [Float]) -> [Float] {
        var o = a
        for i in 0..<a.count {
            var s: Float = 0, n: Float = 0
            for j in max(0, i - 2)...min(a.count - 1, i + 2) { s += a[j]; n += 1 }
            o[i] = s / n
        }
        return o
    }

    /// Frame-wise pitch (MIDI), formant shift (semitones) and gain after applying every note's controls.
    static func controls(ed: [Float], segs: [Seg], sr: Float) -> Controls {
        var pitch = ed, formant = [Float](repeating: 0, count: ed.count), gain = [Float](repeating: 1, count: ed.count)
        for s in segs where s.a >= 0 && s.b <= ed.count && s.b > s.a {
            let n = s.b - s.a, c = ed[s.a..<s.b].reduce(0, +) / Float(n), w = max(3, n / 4), q = s.p
            let g = pow(10, q.gainDb / 20)
            for i in s.a..<s.b {
                var m = c + (ed[i] - c) * q.mod
                m += q.vibDepth * sin(2 * .pi * q.vibRate * Float((i - s.a) * hop) / sr)
                let l = i - s.a, r = i - (s.b - w)
                if l < w { m += q.slopeL * (1 - Float(l) / Float(w)) }
                if r >= 0 { m += q.slopeR * Float(r) / Float(w) }
                pitch[i] = m; formant[i] = q.formant; gain[i] = g
            }
        }
        return Controls(pitch: pitch, formant: formant, gain: smooth(gain))
    }

    // MARK: Timing

    /// One stretch of the output: a note, or the gap before one. `lead` is silence added in front of a gap's audio.
    struct Piece {
        var s0: Int, s1: Int, o0: Float, outLen: Float, lead: Float, note: Int?
        var scale: Float { s1 > s0 ? (outLen - lead) / Float(s1 - s0) : 1 }
    }

    /// Maps source samples to output samples. The clip is cut into notes and the gaps before them.
    /// Notes can be stretched, and moved in time by changing the gaps.
    struct TimeMap {
        var pieces: [Piece] = []
        var outLength = 0
        var gapSrc: [Float] = [], gapOut: [Float] = []        // per note: natural and current gap before it
        var noteStart: [Float] = [], noteLen: [Float] = []    // per note: output start and length (samples)
        private func find(_ v: Float, out: Bool) -> Int {
            var lo = 0, hi = pieces.count - 1
            while lo < hi {
                let mid = (lo + hi + 1) / 2
                if (out ? pieces[mid].o0 : Float(pieces[mid].s0)) <= v { lo = mid } else { hi = mid - 1 }
            }
            return lo
        }
        func out(_ s: Float) -> Float {
            guard !pieces.isEmpty else { return s }
            let p = pieces[find(s, out: false)]
            return p.o0 + p.lead + (s - Float(p.s0)) * p.scale
        }
        func src(_ o: Float) -> Float {
            guard !pieces.isEmpty else { return o }
            let p = pieces[find(o, out: true)]
            if o < p.o0 + p.lead { return Float(p.s0) }
            return Float(p.s0) + (o - p.o0 - p.lead) / max(p.scale, 0.05)
        }
    }

    static func timeMap(segs: [Seg], n: Int) -> TimeMap {
        func bs(_ k: Int) -> Int { min(max(k * hop + off - hop / 2, 0), n) }
        var tm = TimeMap(), cursor = 0, o: Float = 0
        func add(_ s0: Int, _ s1: Int, outLen: Float, lead: Float, note: Int?) {
            guard s1 > s0 || outLen > 0 else { return }
            tm.pieces.append(Piece(s0: s0, s1: s1, o0: o, outLen: outLen, lead: lead, note: note))
            o += outLen
        }
        for (i, s) in segs.enumerated() {
            let a = max(bs(s.a), cursor), b = max(bs(s.b), a)
            let gs = Float(a - cursor), g = max(0, gs + s.gapAdd)
            tm.gapSrc.append(gs); tm.gapOut.append(g)
            add(cursor, a, outLen: g, lead: g > gs ? g - gs : 0, note: nil)
            let len = Float(b - a) * s.p.stretch
            tm.noteStart.append(o); tm.noteLen.append(len)
            add(a, b, outLen: len, lead: 0, note: i)
            cursor = b
        }
        add(cursor, n, outLen: Float(n - cursor), lead: 0, note: nil)
        tm.outLength = Int(o.rounded())
        return tm
    }

    /// Analysis marks (sample position and period) for every voiced stretch of the source.
    /// Each mark is found by waveform similarity with the previous one, so all grains share the same phase
    /// within the period. (Picking the largest peak instead flips between peaks and makes the output rough.)
    static func pitchMarks(_ x: [Float], sr: Float, orig: [Float], fr: (Int) -> Int) -> [(pos: Int, T: Float)] {
        let N = x.count
        var marks: [(pos: Int, T: Float)] = []
        var k = 0
        while k < orig.count {
            guard !orig[k].isNaN else { k += 1; continue }
            var e = k; while e < orig.count && !orig[e].isNaN { e += 1 }
            if e - k >= 4 {
                let s0 = max(0, k * hop + off - hop / 2), s1 = min(N, e * hop + off + hop / 2)
                let T0 = Int((sr / hz(orig[k])).rounded())
                // Start at the strongest peak of the first one and a half periods
                var pos = s0, bv: Float = -1
                let up = min(N, s0 + max(1, T0 * 3 / 2))
                if up > s0 { for q in s0..<up where abs(x[q]) > bv { bv = abs(x[q]); pos = q } }
                x.withUnsafeBufferPointer { xp in
                    while pos < s1 {
                        var f = orig[fr(pos)]; if f.isNaN { f = orig[k] }
                        let Tl = sr / hz(f), Ti = max(8, Int(Tl.rounded())), h = Ti / 2
                        marks.append((pos, Tl))
                        let guess = pos + Ti, rr = max(2, Int(Float(Ti) * 0.2))
                        if guess + rr + h + Ti >= N || pos - h < 0 { break }
                        var er: Float = 0
                        for i in 0..<Ti { er += xp[pos - h + i] * xp[pos - h + i] }
                        var best: Float = -2, bc = guess
                        for c in (guess - rr)...(guess + rr) {
                            var d: Float = 0, ec: Float = 0
                            for i in 0..<Ti { let a = xp[pos - h + i], b = xp[c - h + i]; d += a * b; ec += b * b }
                            let nc = d / (sqrt(er * ec) + 1e-12)
                            if nc > best { best = nc; bc = c }
                        }
                        pos = bc
                    }
                }
            }
            k = e
        }
        return marks
    }

    /// Index of the analysis mark closest to sample `u` (marks are sorted by position).
    static func nearestMark(_ marks: [(pos: Int, T: Float)], _ u: Float) -> Int {
        var lo = 0, hi = marks.count - 1
        while lo < hi { let mid = (lo + hi) / 2; if Float(marks[mid].pos) < u { lo = mid + 1 } else { hi = mid } }
        if lo > 0 && abs(Float(marks[lo - 1].pos) - u) <= abs(Float(marks[lo].pos) - u) { lo -= 1 }
        return lo
    }

    /// Per-frame gain for sibilant frames (smoothed), 1 elsewhere.
    static func sibilanceGain(count: Int, sib: [Bool], db: Float) -> [Float] {
        var sg = [Float](repeating: 1, count: count)
        if sib.count == count && db != 0 {
            let g = pow(10, db / 20)
            for i in 0..<count where sib[i] { sg[i] = g }
            sg = smooth(smooth(sg))
        }
        return sg
    }

    /// Moves the formants of voiced audio by `formant` semitones (per frame) WITHOUT changing pitch or timing,
    /// by resampling each pitch-synchronous grain. Unvoiced audio is copied with the sibilance gain applied, and so is
    /// any voiced audio whose formant is not changed (it stays bit-exact).
    /// The AudioKit engine uses this as a pre-stage: AudioKit's pitch shifters move formants together with pitch,
    /// so formants are pre-shifted by (wanted formant shift minus pitch shift) and end up where they should.
    static func formantWarp(_ x: [Float], sr: Float, orig: [Float], formant: [Float], sibGain: [Float]) -> [Float] {
        let N = x.count
        guard N > 0, !orig.isEmpty, formant.count == orig.count, sibGain.count == orig.count else { return x }
        func fr(_ k: Int) -> Int { min(max(Int((Float(k - off) / Float(hop)).rounded()), 0), orig.count - 1) }
        var y = [Float](repeating: 0, count: N)
        var warped = [Bool](repeating: false, count: N)
        let warp = formant.contains { abs($0) > 0.01 }
        for k in 0..<N {
            let i = fr(k)
            if orig[i].isNaN { y[k] = x[k] * sibGain[i] }
            else if warp && abs(formant[i]) > 0.01 { warped[k] = true }
            else { y[k] = x[k] }
        }
        guard warp else { return y }
        let marks = pitchMarks(x, sr: sr, orig: orig, fr: fr)
        guard !marks.isEmpty else { return x }
        var acc = [Float](repeating: 0, count: N), ws = acc
        var s: Float = 0
        while Int(s) < N {
            let i = fr(Int(s))
            if orig[i].isNaN || abs(formant[i]) <= 0.01 { s += Float(hop); continue }
            let j = nearestMark(marks, s)
            let c = marks[j].pos, Ta = marks[j].T, L = max(1, Int(Ta.rounded())), al = pow(2, -formant[i] / 12), o0 = Int(s.rounded())
            for q in -L...L {
                let o = o0 + q
                if o < 0 || o >= N { continue }
                let sp = Float(c) + Float(q) * al, i0 = Int(sp.rounded(.down))
                if i0 < 0 || i0 + 1 >= N { continue }
                let f = sp - Float(i0), v = x[i0] * (1 - f) + x[i0 + 1] * f
                let w = 0.5 + 0.5 * cos(Float.pi * Float(q) / Float(L))
                acc[o] += v * w; ws[o] += w
            }
            s += Ta
        }
        for k in 0..<N where warped[k] { y[k] = ws[k] > 0.05 ? acc[k] / max(ws[k], 0.6) : x[k] }
        return y
    }

    /// True when a note's audio must be re-synthesised (pitch, formant, gain, vibrato, slopes or length changed).
    /// Moving a note in time does not change its sound, so a moved note is still copied.
    static func isEdited(_ s: Seg, orig: [Float], ed: [Float]) -> Bool {
        let q = s.p
        if q.mod != 1 || q.vibDepth != 0 || q.slopeL != 0 || q.slopeR != 0 || q.gainDb != 0 || q.formant != 0 || q.stretch != 1 { return true }
        for i in s.a..<min(s.b, ed.count) where !orig[i].isNaN && abs(ed[i] - orig[i]) > 0.001 { return true }
        return false
    }

    /// Built-in engine (TD-PSOLA): re-synthesises edited notes at the edited pitch, formant, gain and length.
    /// Everything that was not edited (gaps, unvoiced audio, untouched notes) is copied sample for sample, so playback
    /// without edits is identical to the original. Gaps are time-stretched with overlap-add when they change length.
    static func render(_ x: [Float], sr: Float, orig: [Float], ed: [Float], segs: [Seg], sib: [Bool], sibDb: Float) -> [Float] {
        let N = x.count
        guard N > 0, !orig.isEmpty, ed.count == orig.count else { return x }
        let tm = timeMap(segs: segs, n: N), M = max(1, tm.outLength)
        var y = [Float](repeating: 0, count: M)
        let ct = controls(ed: ed, segs: segs, sr: sr)
        func fr(_ k: Int) -> Int { min(max(Int((Float(k - off) / Float(hop)).rounded()), 0), orig.count - 1) }
        let sg = sibilanceGain(count: orig.count, sib: sib, db: sibDb)
        var raw = x
        if sibDb != 0 { for k in 0..<N where orig[fr(k)].isNaN { raw[k] = x[k] * sg[fr(k)] } }

        // Gaps between notes: copy, or stretch with overlap-add
        let Wn = 1024, Hs = 512
        let win = (0..<Wn).map { 0.5 - 0.5 * cos(2 * Float.pi * Float($0) / Float(Wn)) }
        for pc in tm.pieces where pc.note == nil {
            let len = pc.s1 - pc.s0
            guard len > 0 else { continue }
            let o0 = Int((pc.o0 + pc.lead).rounded())
            if abs(pc.scale - 1) < 0.001 {
                for i in 0..<len where o0 + i < M { y[o0 + i] = raw[pc.s0 + i] }
            } else {
                let Lo = Int(Float(len) * pc.scale)
                guard Lo > 0 else { continue }
                var k = 0
                while k * Hs - Hs < Lo {
                    let ow = k * Hs - Hs, aw = Int(Float(ow) / pc.scale)
                    for i in 0..<Wn {
                        let oi = ow + i, ai = aw + i
                        if oi >= 0 && oi < Lo && ai >= 0 && ai < len && o0 + oi < M { y[o0 + oi] += raw[pc.s0 + ai] * win[i] }
                    }
                    k += 1
                }
            }
        }

        // Group touching notes into runs. A run with any edited note is re-synthesised as a whole, so there is no seam
        // inside it; a run with no edited note is copied.
        var runs: [[Piece]] = []
        for pc in tm.pieces where pc.note != nil {
            if let last = runs.last?.last, abs(last.o0 + last.outLen - pc.o0) < 1, last.s1 == pc.s0 { runs[runs.count - 1].append(pc) }
            else { runs.append([pc]) }
        }
        var marks: [(pos: Int, T: Float)]? = nil
        let fade = max(8, Int(sr * 0.004))
        for run in runs {
            let edited = run.contains { isEdited(segs[$0.note!], orig: orig, ed: ed) }
            if !edited {
                for pc in run {
                    let o0 = Int(pc.o0.rounded())
                    for i in 0..<(pc.s1 - pc.s0) where o0 + i < M { y[o0 + i] = raw[pc.s0 + i] }
                }
                continue
            }
            if marks == nil { marks = pitchMarks(x, sr: sr, orig: orig, fr: fr) }
            guard let mk = marks, !mk.isEmpty else { continue }
            let r0 = Int(run[0].o0.rounded()), last = run[run.count - 1], r1 = min(M, Int((last.o0 + last.outLen).rounded()))
            guard r1 > r0 else { continue }
            let pad = 2048, base = r0 - pad, len = r1 - r0 + 2 * pad
            var acc = [Float](repeating: 0, count: len), ws = acc
            var t: Float = run[0].o0
            for pc in run {
                t = max(t, pc.o0)
                let end = pc.o0 + pc.outLen
                while t < end {
                    let u = Float(pc.s0) + (t - pc.o0) / pc.scale, i = fr(Int(u))
                    if ct.pitch[i].isNaN { t += Float(hop); continue }
                    let Ts = sr / hz(ct.pitch[i]), al = pow(2, -ct.formant[i] / 12)
                    let c = mk[nearestMark(mk, u)]
                    let Ta = c.T, L = max(1, Int(Ta.rounded())), g = Ts / Ta
                    let o0 = Int(t.rounded())
                    for q in -L...L {
                        let o = o0 + q - base
                        if o < 0 || o >= len { continue }
                        let sp = Float(c.pos) + Float(q) * al, i0 = Int(sp.rounded(.down))
                        if i0 < 0 || i0 + 1 >= N { continue }
                        let f = sp - Float(i0), v = x[i0] * (1 - f) + x[i0 + 1] * f
                        let w = (0.5 + 0.5 * cos(Float.pi * Float(q) / Float(L))) * g
                        acc[o] += v * w * ct.gain[i]; ws[o] += w
                    }
                    t += Ts
                }
            }
            // Normalise the overlap, and fade the run in and out so it joins the copied audio around it without a click
            for o in r0..<r1 where o >= 0 && o < M {
                let k = o - base, a = min(1, Float(o - r0) / Float(fade)), b = min(1, Float(r1 - 1 - o) / Float(fade))
                let w = (0.5 - 0.5 * cos(Float.pi * a)) * (0.5 - 0.5 * cos(Float.pi * b))
                y[o] = acc[k] / max(ws[k], 0.6) * w + y[o] * (1 - w)
            }
        }
        return y
    }
}
