// Lemonyde: original code, MIT licensed (see LICENSE).
import SwiftUI
import UIKit

struct PianoRollView: UIViewRepresentable {
    @ObservedObject var model: EditorModel
    func makeUIView(context: Context) -> RollView {
        let v = RollView(); v.model = model; v.isMultipleTouchEnabled = true; v.backgroundColor = Theme.uiGround; return v
    }
    func updateUIView(_ v: RollView, context: Context) { v.setNeedsDisplay() }
}

/// Two fingers always pan and pinch. One touch edits or pans depending on the tool.
/// Shift tool: drag a note's grips to stretch it, drag its body up or down for pitch or sideways to move it in time.
/// Split tool: press on a note, slide to the split point, lift to split. Apple Pencil is detected with UITouch.type.
final class RollView: UIView {
    weak var model: EditorModel?
    private var t0 = 0.0, pps = 120.0, m0 = 80.0, pps2 = 16.0
    private var lastX = -1, lastO = -1, mode = 0, lastK: Int?, base: [Float] = [], baseC: Double = 0, y0: CGFloat = 0
    private var prev: [UITouch: CGPoint] = [:]
    // Gesture state (modes: 1 pan, 2 draw, 3 shift body, 4 pinch, 5 stretch, 6 split)
    private var startX: CGFloat = 0, startP = CGPoint.zero, axis = 0, idx = 0, side = 0, selSeg = Seg(a: 0, b: 0)
    private var s0Out: Float = 0, eOut: Float = 0, gapOut0: Float = 0, gapSrc0: Float = 0
    private var gapAdd0: Float = 0, nextAdd0: Float = 0, gapAfter0: Float = 0, splitOut: Float?
    private let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 10, weight: .medium), .foregroundColor: Theme.uiDim]

    private func X(_ t: Double) -> CGFloat { CGFloat((t - t0) * pps) }
    private func Y(_ m: Double) -> CGFloat { CGFloat((m0 - m) * pps2) }
    private func outSample(_ px: CGFloat, _ m: EditorModel) -> Float { Float((Double(px) / pps + t0) * Double(m.sr)) }

    /// Source frame under a screen x position, taking stretching and moves into account.
    private func frame(_ px: CGFloat, _ m: EditorModel) -> Int {
        let tm = Pitch.timeMap(segs: m.segs, n: m.x.count)
        return Int(((tm.src(outSample(px, m)) - Float(Pitch.off)) / Float(Pitch.hop)).rounded())
    }

    private func fit() {
        guard let m = model, !m.x.isEmpty else { return }
        // Zoom to the stretch of the clip that actually contains pitch, with a little margin
        let total = Double(m.x.count) / Double(m.sr)
        var first = Int.max, last = -1
        for (k, v) in m.orig.enumerated() where !v.isNaN { first = min(first, k); last = max(last, k) }
        var ta = 0.0, tb = total
        if last >= 0 {
            ta = max(0, Double(first * Pitch.hop + Pitch.off) / Double(m.sr) - 0.15)
            tb = min(total, Double(last * Pitch.hop + Pitch.off) / Double(m.sr) + 0.15)
            if tb - ta < 1 { tb = min(total, ta + 1) }
        }
        pps = max(20, Double(bounds.width - 90) / max(tb - ta, 0.5)); t0 = ta - 52 / pps
        let v = m.orig.filter { !$0.isNaN }
        if let lo = v.min(), let hi = v.max() {
            pps2 = min(max(Double(bounds.height) / Double(hi - lo + 8), 8), 40); m0 = Double(hi) + 4
        }
    }

    override func draw(_ rect: CGRect) {
        guard let m = model, let g = UIGraphicsGetCurrentContext() else { return }
        if m.x.count != lastX || m.orig.count != lastO { lastX = m.x.count; lastO = m.orig.count; fit() }
        let w = bounds.width, h = bounds.height, keyW: CGFloat = 40
        let tm = Pitch.timeMap(segs: m.segs, n: m.x.count), sr = m.sr
        let ft = { (k: Int) -> Double in Double(tm.out(Float(k * Pitch.hop + Pitch.off)) / sr) }
        if let bg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                               colors: [Theme.uiBgTop.cgColor, Theme.uiBgBottom.cgColor] as CFArray, locations: [0, 1]) {
            g.drawLinearGradient(bg, start: .zero, end: CGPoint(x: 0, y: h), options: [])
        }
        let rows = (Int(m0 - Double(h) / pps2) - 1)...(Int(m0) + 2)
        for n in rows {
            let y = Y(Double(n) + 0.5), pc = ((n % 12) + 12) % 12
            if [1, 3, 6, 8, 10].contains(pc) { UIColor.black.withAlphaComponent(0.22).setFill(); g.fill(CGRect(x: 0, y: y, width: w, height: CGFloat(pps2))) }
            UIColor.white.withAlphaComponent(pc == 0 ? 0.14 : 0.05).setFill(); g.fill(CGRect(x: 0, y: y, width: w, height: 0.5))
        }
        // Time grid: bars and beats follow the tempo, finer lines follow the chosen grid
        if m.gridDiv > 0 {
            let beat = 60.0 / m.bpm, bpb = max(m.beatsPerBar, 0.25), off = m.beatOffset
            var stepB = 4.0 / Double(m.gridDiv)                   // grid step in beats
            while stepB * beat * pps < 7 { stepB *= 2 }
            var bp = ((t0 / beat + off) / stepB).rounded(.up) * stepB   // beat position of the first line (host beats)
            while X((bp - off) * beat) < w {
                let t = (bp - off) * beat
                let onBeat = abs(bp - bp.rounded()) < 1e-4, onBar = abs(bp / bpb - (bp / bpb).rounded()) < 1e-4
                UIColor.white.withAlphaComponent(onBar ? 0.17 : onBeat ? 0.09 : 0.04).setFill()
                g.fill(CGRect(x: X(t), y: 0, width: 0.5, height: h))
                if onBar && bp > -1e-6 {
                    ("\(Int((bp / bpb).rounded()) + 1)" as NSString).draw(at: CGPoint(x: X(t) + 4, y: h - 16), withAttributes: attrs)
                }
                bp += stepB
            }
        } else {
            let step = pps > 300 ? 0.25 : pps > 80 ? 0.5 : 1.0
            var t = (t0 / step).rounded(.up) * step
            while X(t) < w {
                UIColor.white.withAlphaComponent(0.05).setFill(); g.fill(CGRect(x: X(t), y: 0, width: 0.5, height: h))
                (String(format: "%.1fs", t) as NSString).draw(at: CGPoint(x: X(t) + 4, y: h - 16), withAttributes: attrs); t += step
            }
        }
        if !m.orig.isEmpty, m.ed.count == m.orig.count {
            let shown = Pitch.controls(ed: m.ed, segs: m.segs, sr: m.sr).pitch
            Theme.uiHot.withAlphaComponent(0.75).setFill()
            for (k, on) in m.sib.enumerated() where on {
                g.fill(CGRect(x: X(ft(k)), y: h - 4, width: max(1, X(ft(k + 1)) - X(ft(k))), height: 4))
            }
            UIColor.white.withAlphaComponent(0.28).setFill()
            for (k, v) in m.orig.enumerated() where !v.isNaN { g.fill(CGRect(x: X(ft(k)) - 0.75, y: Y(Double(v)) - 0.75, width: 1.5, height: 1.5)) }
            for (n, s) in m.segs.enumerated() where s.b <= shown.count && n < tm.noteStart.count {
                let mean = shown[s.a..<s.b].reduce(0, +) / Float(s.b - s.a), on = n == m.selected
                let x1 = X(Double(tm.noteStart[n] / sr)), x2 = X(Double((tm.noteStart[n] + tm.noteLen[n]) / sr))
                let r = CGRect(x: x1, y: Y(Double(mean) + 0.42), width: max(6, x2 - x1), height: CGFloat(pps2) * 0.84)
                let bp = UIBezierPath(roundedRect: r, cornerRadius: min(r.height / 2, 8))
                Theme.uiAccent.withAlphaComponent(on ? 0.30 : 0.13).setFill(); bp.fill()
                g.saveGState()
                if on { g.setShadow(offset: .zero, blur: 10, color: Theme.uiAccent.withAlphaComponent(0.8).cgColor) }
                Theme.uiAccent.withAlphaComponent(on ? 0.95 : 0.40).setStroke(); bp.lineWidth = on ? 1.6 : 1; bp.stroke()
                g.restoreGState()
                if r.width >= 30 {
                    (Pitch.noteName(mean) as NSString).draw(at: CGPoint(x: r.minX + 3, y: r.minY - 13), withAttributes: [
                        .font: UIFont.systemFont(ofSize: 10, weight: .semibold),
                        .foregroundColor: on ? Theme.uiInk : Theme.uiAccent.withAlphaComponent(0.85)])
                }
                if m.tool == .shift {
                    Theme.uiAccent.withAlphaComponent(on ? 1 : 0.6).setFill()
                    for gx in [r.minX + 4, r.maxX - 7] {
                        UIBezierPath(roundedRect: CGRect(x: gx, y: r.midY - 8, width: 3, height: 16), cornerRadius: 1.5).fill()
                    }
                }
            }
            let path = UIBezierPath(); var pen = false
            for (k, v) in shown.enumerated() {
                if v.isNaN { pen = false; continue }
                let p = CGPoint(x: X(ft(k)), y: Y(Double(v)))
                pen ? path.addLine(to: p) : path.move(to: p); pen = true
            }
            path.lineJoinStyle = .round; path.lineCapStyle = .round
            g.saveGState()
            g.setShadow(offset: .zero, blur: 12, color: Theme.uiAccent.withAlphaComponent(0.9).cgColor)
            Theme.uiAccent.withAlphaComponent(0.35).setStroke(); path.lineWidth = 6; path.stroke()
            g.restoreGState()
            Theme.uiAccent.setStroke(); path.lineWidth = 2.2; path.stroke()
            if mode == 6, let so = splitOut {
                let sx = X(Double(so / sr))
                g.saveGState(); g.setLineDash(phase: 0, lengths: [5, 4]); g.setShadow(offset: .zero, blur: 8, color: Theme.uiInk.cgColor)
                Theme.uiInk.setStroke(); g.setLineWidth(1.5); g.move(to: CGPoint(x: sx, y: 0)); g.addLine(to: CGPoint(x: sx, y: h)); g.strokePath()
                g.restoreGState()
            }
            if let ph = m.playhead {
                g.saveGState(); g.setShadow(offset: .zero, blur: 8, color: Theme.uiInk.cgColor)
                Theme.uiInk.setFill(); g.fill(CGRect(x: X(ph), y: 0, width: 1.5, height: h)); g.restoreGState()
            }
        }
        // Piano strip on the left
        UIColor(hex: 0xD6D3CA).setFill(); g.fill(CGRect(x: 0, y: 0, width: keyW, height: h))
        for n in rows {
            let y = Y(Double(n) + 0.5), pc = ((n % 12) + 12) % 12
            if [1, 3, 6, 8, 10].contains(pc) {
                UIColor(hex: 0x19191B).setFill(); g.fill(CGRect(x: 0, y: y + 0.5, width: keyW * 0.62, height: CGFloat(pps2) - 1))
            } else {
                UIColor.black.withAlphaComponent(0.18).setFill(); g.fill(CGRect(x: 0, y: y, width: keyW, height: 0.5))
            }
            if pc == 0 { ("C\(n / 12 - 1)" as NSString).draw(at: CGPoint(x: keyW - 20, y: y + CGFloat(pps2) - 13),
                                                              withAttributes: [.font: UIFont.systemFont(ofSize: 9, weight: .semibold), .foregroundColor: UIColor(hex: 0x333330)]) }
        }
        UIColor.black.withAlphaComponent(0.5).setFill(); g.fill(CGRect(x: keyW, y: 0, width: 1, height: h))
    }

    private func setAt(_ p: CGPoint) {
        guard let m = model, !m.ed.isEmpty else { return }
        let k = frame(p.x, m); guard k >= 0, k < m.ed.count else { return }
        var pitch = m0 - Double(p.y) / pps2; if m.snap { pitch = pitch.rounded() }
        let a = lastK ?? k; var e = m.ed
        for i in min(a, k)...max(a, k) where i >= 0 && i < e.count && !m.orig[i].isNaN { e[i] = Float(pitch) }
        m.ed = e; lastK = k
    }

    private func gridSnap(_ v: Float, _ m: EditorModel) -> Float {
        guard let g = m.gridSamples else { return v }
        let shift = Float(m.beatOffset * 60.0 / m.bpm * Double(m.sr))   // lines the grid up with the host's beats
        return ((v + shift) / g).rounded() * g - shift
    }

    // MARK: Shift tool

    private func shiftBegin(_ p: CGPoint, _ m: EditorModel) {
        let tm = Pitch.timeMap(segs: m.segs, n: m.x.count), sr = m.sr
        var hit: (n: Int, side: Int)? = nil
        for n in m.segs.indices where n < tm.noteStart.count {
            let x1 = X(Double(tm.noteStart[n] / sr)), x2 = X(Double((tm.noteStart[n] + tm.noteLen[n]) / sr)), z = min(26, (x2 - x1) / 3)
            if p.x >= x1 - 14 && p.x <= x1 + z { hit = (n, -1); break }
            if p.x >= x2 - z && p.x <= x2 + 14 { hit = (n, 1); break }
            if p.x > x1 && p.x < x2 { hit = (n, 0); break }
        }
        guard let h = hit else { mode = 0; return }
        let s = m.segs[h.n]
        selSeg = s; m.selected = h.n; idx = h.n; side = h.side; startX = p.x; startP = p; axis = 0
        gapAdd0 = s.gapAdd; gapSrc0 = tm.gapSrc[h.n]; gapOut0 = tm.gapOut[h.n]
        nextAdd0 = h.n + 1 < m.segs.count ? m.segs[h.n + 1].gapAdd : 0
        gapAfter0 = h.n + 1 < m.segs.count ? tm.gapOut[h.n + 1] : 0
        s0Out = tm.noteStart[h.n]; eOut = s0Out + tm.noteLen[h.n]
        if h.side == 0 { mode = 3; base = Array(m.ed[s.a..<s.b]); y0 = p.y
            let fin = base.filter { !$0.isNaN }.map { Double($0) }
            baseC = fin.isEmpty ? 0 : fin.reduce(0, +) / Double(fin.count) } else { mode = 5 }
    }

    /// Right grip: the note changes length and everything after it moves along.
    /// Left grip: the note changes length and the gap before it gives or takes the time.
    private func stretchMove(_ p: CGPoint) {
        guard let m = model, m.segs.indices.contains(idx) else { return }
        let s = m.segs[idx], srcLen = Float(s.b - s.a) * Float(Pitch.hop)
        let dx = Float((p.x - startX) / CGFloat(pps)) * m.sr
        if side > 0 {
            let len = min(max(gridSnap(eOut + dx, m) - s0Out, srcLen * 0.25), srcLen * 4)
            m.segs[idx].p.stretch = len / srcLen
        } else {
            let lo = max(s0Out - gapOut0, eOut - srcLen * 4), hi = eOut - srcLen * 0.25
            guard lo <= hi else { return }
            let s1 = min(max(gridSnap(s0Out + dx, m), lo), hi)
            m.segs[idx].p.stretch = (eOut - s1) / srcLen
            m.segs[idx].gapAdd = gapOut0 + (s1 - s0Out) - gapSrc0
        }
        m.status = String(format: "Note length %.2f×", m.segs[idx].p.stretch)
    }

    /// Moves a note in time. It uses up the gap on the side it moves toward, and pushes later notes if there is none left.
    private func moveNote(_ p: CGPoint) {
        guard let m = model, m.segs.indices.contains(idx) else { return }
        var d = Float((p.x - startX) / CGFloat(pps)) * m.sr
        d = gridSnap(s0Out + d, m) - s0Out
        d = max(d, -gapOut0)
        m.segs[idx].gapAdd = gapAdd0 + d
        if idx + 1 < m.segs.count { m.segs[idx + 1].gapAdd = nextAdd0 - (d >= 0 ? min(d, gapAfter0) : d) }
        m.status = String(format: "Note start %+.0f ms", Double(d / m.sr) * 1000)
    }

    // MARK: Split tool

    private func splitPosition(_ p: CGPoint, _ m: EditorModel, _ tm: Pitch.TimeMap, _ n: Int) -> Float? {
        guard n < tm.noteStart.count else { return nil }
        let st = tm.noteStart[n], en = st + tm.noteLen[n], margin = Float(3 * Pitch.hop) * m.segs[n].p.stretch
        guard en - st > 2 * margin else { return nil }
        return min(max(gridSnap(outSample(p.x, m), m), st + margin), en - margin)
    }

    private func splitBegin(_ p: CGPoint, _ m: EditorModel) {
        let tm = Pitch.timeMap(segs: m.segs, n: m.x.count), o = outSample(p.x, m)
        for n in m.segs.indices where n < tm.noteStart.count {
            if o >= tm.noteStart[n] && o <= tm.noteStart[n] + tm.noteLen[n] {
                guard let sp = splitPosition(p, m, tm, n) else { m.status = "That note is too short to split."; mode = 0; return }
                idx = n; mode = 6; m.selected = n; splitOut = sp; return
            }
        }
        mode = 0
    }

    private func splitCommit() {
        guard let m = model, let so = splitOut, m.segs.indices.contains(idx) else { return }
        let tm = Pitch.timeMap(segs: m.segs, n: m.x.count)
        let f = Int(((tm.src(so) - Float(Pitch.off) + Float(Pitch.hop) / 2) / Float(Pitch.hop)).rounded())
        m.perform { m.splitNote(idx, atFrame: f) }
        m.editEnded()
    }

    // MARK: Touches

    private func geo() -> (cx: Double, cy: Double, dx: Double, dy: Double)? {
        guard prev.count == 2 else { return nil }
        let v = Array(prev.values)
        return (Double(v[0].x + v[1].x) / 2, Double(v[0].y + v[1].y) / 2, Double(abs(v[0].x - v[1].x)), Double(abs(v[0].y - v[1].y)))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches { prev[t] = t.location(in: self) }
        guard let m = model else { return }
        if prev.count > 1 { mode = 4; splitOut = nil; return }
        guard let t = touches.first, !m.orig.isEmpty else { mode = 1; return }
        let p = t.location(in: self)
        if m.tool != .navigate && (!m.pencilOnly || t.type == .pencil) {
            switch m.tool {
            case .draw: m.beginEdit(); mode = 2; lastK = nil; setAt(p)
            case .shift: shiftBegin(p, m); if mode == 3 || mode == 5 { m.beginEdit() }
            case .split: splitBegin(p, m)
            case .navigate: mode = 1
            }
        } else { mode = 1 }
        setNeedsDisplay()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let m = model else { return }
        if let a = geo() {
            for t in touches where prev[t] != nil { prev[t] = t.location(in: self) }
            if let b = geo() {
                let tc = a.cx / pps + t0, mc = m0 - a.cy / pps2
                if a.dx > 40 && b.dx > 40 { pps = min(max(pps * b.dx / a.dx, 20), 3000) }
                if a.dy > 40 && b.dy > 40 { pps2 = min(max(pps2 * b.dy / a.dy, 6), 60) }
                t0 = tc - b.cx / pps; m0 = mc + b.cy / pps2
            }
        } else if let t = touches.first {
            let p = t.location(in: self), q = prev[t] ?? p; prev[t] = p
            switch mode {
            case 1: t0 -= Double(p.x - q.x) / pps; m0 += Double(p.y - q.y) / pps2
            case 2: setAt(p)
            case 3:
                if axis == 0 {
                    let dx = p.x - startP.x, dy = p.y - startP.y
                    if hypot(dx, dy) > 10 { axis = abs(dx) > abs(dy) ? 1 : 2 }
                }
                if axis == 1 { moveNote(p) }
                else if axis == 2 {
                    var dm = Double(y0 - p.y) / pps2
                    // Snap on: the note’s centre pitch lands exactly on a semitone (a real note), never between notes.
                    if m.snap { dm = (baseC + dm).rounded() - baseC }
                    var e = m.ed; for i in 0..<base.count { e[selSeg.a + i] = base[i] + Float(dm) }
                    m.ed = e
                    m.status = (t.type == .pencil ? "Pencil" : "Finger") + String(format: " · shifted %+.2f semitones", dm)
                }
            case 5: stretchMove(p)
            case 6:
                let tm = Pitch.timeMap(segs: m.segs, n: m.x.count)
                if let sp = splitPosition(p, m, tm, idx) { splitOut = sp }
            default: break
            }
        }
        setNeedsDisplay()
    }

    private func finish(_ touches: Set<UITouch>, commit: Bool) {
        for t in touches { prev[t] = nil }
        if commit {
            if mode == 6 { splitCommit() }
            else if mode == 2 || mode == 3 || mode == 5 { model?.editEnded() }
        }
        mode = 0; splitOut = nil
        if prev.isEmpty { lastK = nil; model?.commitEdit() }
        setNeedsDisplay()
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { finish(touches, commit: true) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { finish(touches, commit: false) }
}
