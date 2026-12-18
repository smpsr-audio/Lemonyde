// Lemonyde: original code, MIT licensed (see LICENSE).
import SwiftUI
import AVFoundation

enum Tool: String, CaseIterable { case navigate = "Navigate", draw = "Draw", shift = "Shift", split = "Split" }

struct HostInfo { var tempo: Double; var num: Double; var den: Int; var anchorBeat: Double? }

/// Set by the AUv3 extension so the editor can record from, and send audio back to, the plugin's render thread.
struct PluginHooks {
    var arm: () -> Void
    var stopCapture: () -> [Float]
    var replace: (Bool) -> Void
    var push: ([Float]) -> Void
    var sampleRate: () -> Float
    var hostInfo: () -> HostInfo?
}

/// Everything an edit can change. Undo and redo swap these in and out.
struct EditState { var ed: [Float]; var segs: [Seg]; var sibDb: Float }

@MainActor
final class EditorModel: ObservableObject {
    @Published var x: [Float] = []
    @Published var sr: Float = 44100
    @Published var orig: [Float] = []
    @Published var ed: [Float] = []
    @Published var segs: [Seg] = []
    @Published var sib: [Bool] = []
    @Published var sibDb: Float = 0
    @Published var selected: Int? = nil
    @Published var tool: Tool = .navigate
    @Published var pencilOnly = false
    @Published var snap = true            // pitch snap: whole semitones
    @Published var gridDiv = 16           // time grid: 0 off, otherwise 1, 2, 4, 8, 16 or 32 (1/16 note by default)
    @Published var bpm: Double = 120      // tempo that defines the grid
    @Published var beatsPerBar: Double = 4
    @Published var beatOffset: Double = 0 // beat position (quarter notes) of the clip start; lines the grid up with the host
    @Published var dspEngine: DSPEngine = Renderer.audioKitAvailable ? .audioKit : .builtIn
    @Published var hostTempo = false      // true once the host has reported its tempo (plugin only)
    @Published var status = "Open an audio file (up to 20 seconds) or tap Demo."
    @Published var playhead: Double? = nil
    @Published var exportURL: URL? = nil
    @Published var plugin: PluginHooks? = nil
    @Published var canUndo = false
    @Published var canRedo = false
    @Published var uiScale: Double = 1     // interface zoom (0.75 to 2), for hosts that give a small fixed window
    @Published var recording = false
    @Published var replacing = false

    private let engine = AVAudioEngine(), player = AVAudioPlayerNode()
    private var timer: Timer?, startDate: Date?, pushTask: Task<Void, Never>?
    private var undoStack: [EditState] = [], redoStack: [EditState] = [], pending: EditState?

    init() { engine.attach(player) }

    // MARK: Loading and analysis

    func load(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let f = try AVAudioFile(forReading: url), fmt = f.processingFormat
            let n = AVAudioFrameCount(min(f.length, Int64(fmt.sampleRate * 20)))
            guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: n) else { return }
            try f.read(into: buf, frameCount: n)
            let ch = Int(fmt.channelCount), len = Int(buf.frameLength)
            var m = [Float](repeating: 0, count: len)
            for c in 0..<ch { let p = buf.floatChannelData![c]; for i in 0..<len { m[i] += p[i] / Float(ch) } }
            set(m, Float(fmt.sampleRate))
        } catch { status = "Could not read that file. Supported: \(AudioFormats.summary)." }
    }

    /// Loads the bundled "Welcome to Lemonyde" vocal. If the resource is missing, falls back to a synthesised melody.
    func demo() {
        if let url = Bundle.main.url(forResource: "welcome-vocal", withExtension: "wav") { load(url); return }
        demoTone()
    }

    private func demoTone() {
        let sr = 44100, N = sr * 5, notes: [Float] = [60, 64, 67, 64, 62]
        var y = [Float](repeating: 0, count: N), ph: Float = 0
        for i in 0..<N {
            let t = Float(i) / Float(sr), ni = min(4, Int(t)), f = t - Float(ni)
            let m = notes[ni] + 0.25 * sin(2 * .pi * 5.5 * t), f0 = Pitch.hz(m)
            ph += f0 / Float(sr)
            var v: Float = 0
            for h in 1...24 {
                let fh = f0 * Float(h)
                let env = exp(-pow((fh - 700) / 350, 2)) + 0.5 * exp(-pow((fh - 1200) / 400, 2)) + 0.08
                v += sin(2 * .pi * ph * Float(h)) * env / Float(h)
            }
            y[i] = 0.25 * v * max(0, min(1, f / 0.04) * min(1, (0.93 - f) / 0.04))
        }
        set(y, Float(sr))
    }

    private func set(_ m: [Float], _ rate: Float, restore: (ed: [Float]?, segs: [Seg]?)? = nil) {
        undoStack = []; redoStack = []; pending = nil; refreshHistory()
        stop(); x = m; sr = rate; orig = []; ed = []; segs = []; sib = []; selected = nil; exportURL = nil
        status = "Analyzing…"
        Task.detached {
            let o = Pitch.track(m, sr: rate), s = Pitch.segment(o), sb = Pitch.sibilant(m, orig: o)
            await MainActor.run {
                self.orig = o; self.ed = o; self.segs = s; self.sib = sb
                if let r = restore {   // put saved edits back on top of the fresh analysis
                    if let e = r.ed, e.count == o.count { self.ed = e }
                    if let sg = r.segs, sg.allSatisfy({ $0.a >= 0 && $0.a < $0.b && $0.b <= o.count }) { self.segs = sg }
                }
                self.status = s.isEmpty ? "No clear pitch found. Try a clean single voice."
                                        : "\(s.count) notes found. Use Shift to select and edit a note."
                self.pushIfNeeded()
            }
        }
    }

    // MARK: Undo and redo

    private var current: EditState { EditState(ed: ed, segs: segs, sibDb: sibDb) }

    private static func same(_ a: EditState, _ b: EditState) -> Bool {
        a.segs == b.segs && a.sibDb == b.sibDb && a.ed.count == b.ed.count
            && zip(a.ed, b.ed).allSatisfy { $0 == $1 || ($0.isNaN && $1.isNaN) }
    }

    /// Call before a gesture or knob drag changes anything. `commitEdit` then records one undo step if something changed.
    func beginEdit() { if pending == nil { pending = current } }

    func commitEdit() {
        guard let p = pending else { return }
        pending = nil
        if EditorModel.same(p, current) { return }
        undoStack.append(p)
        if undoStack.count > 100 { undoStack.removeFirst() }
        redoStack.removeAll()
        refreshHistory()
    }

    /// Runs a one-shot change (split, join, reset) as a single undo step.
    func perform(_ change: () -> Void) { beginEdit(); change(); commitEdit() }

    func undo() {
        commitEdit()
        guard let s = undoStack.popLast() else { return }
        redoStack.append(current); apply(s); status = "Undo"
    }

    func redo() {
        commitEdit()
        guard let s = redoStack.popLast() else { return }
        undoStack.append(current); apply(s); status = "Redo"
    }

    private func apply(_ s: EditState) {
        ed = s.ed; segs = s.segs; sibDb = s.sibDb; exportURL = nil
        if let i = selected, !segs.indices.contains(i) { selected = nil }
        refreshHistory(); pushIfNeeded()
    }

    private func refreshHistory() { canUndo = !undoStack.isEmpty; canRedo = !redoStack.isEmpty }

    /// Grid spacing in output samples (a division of 1 is one whole note, four beats), or nil when the grid is off.
    var gridSamples: Float? {
        gridDiv > 0 ? Float(Double(sr) * 60.0 / bpm * 4.0 / Double(gridDiv)) : nil
    }

    /// Called by the plugin a few times a second: the grid follows the host's tempo, time signature and beat position.
    func applyHost(_ h: HostInfo) {
        hostTempo = true
        if abs(bpm - h.tempo) > 0.001 { bpm = h.tempo }
        let bpb = h.num * 4 / Double(max(h.den, 1))
        if bpb > 0 && abs(beatsPerBar - bpb) > 0.001 { beatsPerBar = bpb }
        if let a = h.anchorBeat, abs(beatOffset - a) > 0.0001 { beatOffset = a }
    }

    /// Splits a note in two at a source frame. Both parts keep the note's settings and can then be moved separately.
    func splitNote(_ i: Int, atFrame f: Int) {
        guard segs.indices.contains(i), f >= segs[i].a + 3, f <= segs[i].b - 3 else {
            status = "Too close to the edge of the note to split."; return
        }
        var l = segs[i], r = segs[i]
        l.b = f; l.p.slopeR = 0
        r.a = f; r.gapAdd = 0; r.p.slopeL = 0
        segs.replaceSubrange(i...i, with: [l, r])
        selected = i + 1
        status = "Note split. Drag either part sideways to move it."
    }

    /// Joins a note with the part that follows it, if they were split from the same note.
    func joinNote(_ i: Int) {
        guard segs.indices.contains(i + 1), segs[i].b == segs[i + 1].a else { return }
        var m = segs[i]
        m.b = segs[i + 1].b; m.p.slopeR = segs[i + 1].p.slopeR
        segs.replaceSubrange(i...(i + 1), with: [m])
        selected = i
        status = "Notes joined."
    }

    func reset() { ed = orig; segs = segs.map { Seg(a: $0.a, b: $0.b) }; sibDb = 0; exportURL = nil; status = "Edits cleared"; pushIfNeeded() }

    // MARK: Rendering and playback

    private func buffer(_ data: [Float]) -> AVAudioPCMBuffer? {
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: Double(sr), channels: 1),
              let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(data.count)) else { return nil }
        buf.frameLength = AVAudioFrameCount(data.count)
        data.withUnsafeBufferPointer { buf.floatChannelData![0].update(from: $0.baseAddress!, count: data.count) }
        return buf
    }

    func play(edited: Bool) {
        guard !x.isEmpty, !orig.isEmpty else { status = "Load audio first."; return }
        stop()
        if !edited { startPlayback(x, label: "Playing original"); return }
        status = "Rendering with \(dspEngine.rawValue)…"
        let (xx, rate, o, e, s, sb, db, eng) = (x, sr, orig, ed, segs, sib, sibDb, dspEngine)
        Task.detached(priority: .userInitiated) {
            let out = Renderer.render(xx, sr: rate, orig: o, ed: e, segs: s, sib: sb, sibDb: db, engine: eng)
            await MainActor.run { self.startPlayback(out, label: "Playing edited (\(eng.rawValue))") }
        }
    }

    private func startPlayback(_ data: [Float], label: String) {
        guard let buf = buffer(data) else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        engine.disconnectNodeOutput(player)
        engine.connect(player, to: engine.mainMixerNode, format: buf.format)
        do { try engine.start() } catch { status = "Audio engine failed to start."; return }
        player.scheduleBuffer(buf) { [weak self] in
            Task { @MainActor in self?.playhead = nil; self?.timer?.invalidate() }
        }
        player.play()
        startDate = Date(); status = label
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let s = self, let d = s.startDate else { return }
                s.playhead = Date().timeIntervalSince(d)
            }
        }
    }

    func stop() { player.stop(); timer?.invalidate(); playhead = nil }

    func exportEdited() {
        guard !x.isEmpty, !orig.isEmpty else { return }
        status = "Rendering with \(dspEngine.rawValue)…"
        let (xx, rate, o, e, s, sb, db, eng) = (x, sr, orig, ed, segs, sib, sibDb, dspEngine)
        Task.detached(priority: .userInitiated) {
            let out = Renderer.render(xx, sr: rate, orig: o, ed: e, segs: s, sib: sb, sibDb: db, engine: eng)
            await MainActor.run { self.writeExport(out) }
        }
    }

    private func writeExport(_ data: [Float]) {
        guard let buf = buffer(data) else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Lemonyde edit.wav")
        do {
            let f = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Double(sr),
                AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false])
            try f.write(from: buf)
            exportURL = url; status = "Exported. Use the Share button to save it."
        } catch { status = "Export failed." }
    }

    // MARK: Saving into the host project (AUv3 state)

    /// Everything needed to bring the session back when a host project is reopened (property-list types only).
    func exportState() -> [String: Any] {
        var d: [String: Any] = ["v": 1, "grid": gridDiv, "engine": dspEngine.rawValue, "sibDb": Double(sibDb), "zoom": uiScale]
        guard !x.isEmpty else { return d }
        let pcm = x.map { Int16(max(-1, min(1, $0)) * 32767) }
        d["sr"] = Double(sr)
        d["clip"] = pcm.withUnsafeBufferPointer { Data(buffer: $0) }
        d["ed"] = ed.withUnsafeBufferPointer { Data(buffer: $0) }
        if let j = try? JSONEncoder().encode(segs) { d["segs"] = j }
        return d
    }

    func importState(_ d: [String: Any]) {
        if let g = d["grid"] as? Int { gridDiv = g }
        if let e = d["engine"] as? String, let eng = DSPEngine(rawValue: e), eng == .builtIn || Renderer.audioKitAvailable { dspEngine = eng }
        if let z = d["zoom"] as? Double { uiScale = min(max(z, 0.5), 2) }
        sibDb = Float(d["sibDb"] as? Double ?? 0)
        guard let clip = d["clip"] as? Data, let rate = d["sr"] as? Double, clip.count >= 2 else { return }
        var m = [Float](repeating: 0, count: clip.count / 2)
        clip.withUnsafeBytes { raw in
            let p = raw.bindMemory(to: Int16.self)
            for i in 0..<m.count { m[i] = Float(p[i]) / 32767 }
        }
        var saved: [Float]? = nil
        if let e = d["ed"] as? Data { saved = e.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) } }
        let segsSaved = (d["segs"] as? Data).flatMap { try? JSONDecoder().decode([Seg].self, from: $0) }
        set(m, Float(rate), restore: (saved, segsSaved))
    }

    // MARK: Plugin mode (AUv3)

    /// Re-renders the edit off the main thread and hands it to the plugin's render thread.
    func pushIfNeeded() {
        guard let hooks = plugin, !orig.isEmpty else { return }
        let (xx, rate, o, e, s, sb, db, eng) = (x, sr, orig, ed, segs, sib, sibDb, dspEngine)
        pushTask?.cancel()
        pushTask = Task.detached(priority: .userInitiated) {
            try? await Task.sleep(nanoseconds: 150_000_000)
            if Task.isCancelled { return }
            let out = Renderer.render(xx, sr: rate, orig: o, ed: e, segs: s, sib: sb, sibDb: db, engine: eng)
            if Task.isCancelled { return }
            hooks.push(out)
        }
    }

    func editEnded() { pushIfNeeded() }

    func armRecord() {
        guard let h = plugin else { return }
        h.arm(); recording = true
        status = "Recording. Start playback in your host, then tap Stop."
    }

    func stopRecord() {
        guard let h = plugin else { return }
        recording = false
        let a = h.stopCapture()
        if a.isEmpty { status = "Nothing captured. The host transport must be playing while recording." }
        else { set(a, h.sampleRate()) }
    }

    func setReplace(_ on: Bool) { replacing = on; plugin?.replace(on); if on { pushIfNeeded() } }
}
