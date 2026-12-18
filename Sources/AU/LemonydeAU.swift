// Lemonyde: original code, MIT licensed (see LICENSE).
import AVFoundation
import AudioToolbox
import CoreAudioKit

/// State shared between the UI (main thread) and the render thread. Plain pointers, no locks:
/// good enough for a first version, but not formally real-time safe.
final class RT: @unchecked Sendable {
    var cap: UnsafeMutablePointer<Float>?
    var capCap = 0, capLen = 0
    var play: UnsafeMutablePointer<Float>?
    var playLen = 0
    var mode = 0          // 0 pass-through, 1 recording, 2 replacing with the edited audio
    var anchor = -1       // host sample position that maps to sample 0 of the captured clip
    var sampleRate: Double = 44100
    var tempo: Double = 0                  // host tempo in BPM, 0 until the host reports one
    var sigNum: Double = 4, sigDen = 4     // host time signature
    var lastBeat: Double = 0               // host beat position (quarter notes) at the start of the latest render call
    var anchorBeat: Double = 0             // host beat position that maps to sample 0 of the clip

    func prepare(seconds: Double, sampleRate sr: Double) {
        release()
        sampleRate = sr; capCap = Int(sr * seconds)
        cap = UnsafeMutablePointer<Float>.allocate(capacity: capCap); cap!.initialize(repeating: 0, count: capCap)
        capLen = 0
    }
    func release() { cap?.deallocate(); cap = nil; capCap = 0; capLen = 0 }

    func arm() { mode = 1; anchor = -1; capLen = 0 }
    func stopCapture() -> [Float] {
        mode = 0
        guard let c = cap else { return [] }
        return Array(UnsafeBufferPointer(start: c, count: min(capLen, capCap)))
    }
    func setPlay(_ a: [Float]) {
        let new = UnsafeMutablePointer<Float>.allocate(capacity: max(1, a.count))
        a.withUnsafeBufferPointer { if let b = $0.baseAddress { new.update(from: b, count: a.count) } }
        let old = play
        playLen = 0; play = new; playLen = a.count
        if let o = old { DispatchQueue.global().asyncAfter(deadline: .now() + 1) { o.deallocate() } }
    }
}

final class LemonydeAU: AUAudioUnit {
    let rt = RT()
    private var inputs: AUAudioUnitBusArray!, outputs: AUAudioUnitBusArray!
    private var inBuf: AVAudioPCMBuffer?

    override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        try super.init(componentDescription: componentDescription, options: options)
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
        inputs = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [try AUAudioUnitBus(format: fmt)])
        outputs = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [try AUAudioUnitBus(format: fmt)])
        maximumFramesToRender = 4096
    }

    // Hooks set by the view controller: save and restore the session inside the host project
    var stateProvider: (() -> [String: Any])?
    var stateConsumer: (([String: Any]) -> Void)?
    private(set) var pendingState: [String: Any]?

    override var fullState: [String: Any]? {
        get {
            var s = super.fullState ?? [:]
            var u = stateProvider?() ?? [:]
            u["anchor"] = rt.anchor; u["anchorBeat"] = rt.anchorBeat; u["replace"] = rt.mode == 2
            s["lemonyde"] = u
            return s
        }
        set {
            super.fullState = newValue
            if let u = newValue?["lemonyde"] as? [String: Any] { pendingState = u; stateConsumer?(u) }
        }
    }

    override var channelCapabilities: [NSNumber]? { [2, 2] }     // stereo in, stereo out
    override var latency: TimeInterval { 0 }

    /// GarageBand/Logic ask which window layouts the plugin supports (compact, expanded, full screen).
    /// Accepting them lets the host offer its expand control; the interface adapts to whatever size it gets.
    override func supportedViewConfigurations(_ availableViewConfigurations: [AUAudioUnitViewConfiguration]) -> IndexSet {
        var set = IndexSet()
        for (i, c) in availableViewConfigurations.enumerated() where c.width >= 300 && c.height >= 100 { set.insert(i) }
        return set
    }

    override var inputBusses: AUAudioUnitBusArray { inputs }
    override var outputBusses: AUAudioUnitBusArray { outputs }

    override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        let f = inputs[0].format
        inBuf = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: maximumFramesToRender)
        rt.prepare(seconds: 30, sampleRate: f.sampleRate)
    }

    override func deallocateRenderResources() {
        super.deallocateRenderResources()
        inBuf = nil; rt.release()
    }

    override var internalRenderBlock: AUInternalRenderBlock {
        return { [unowned self] _, timestamp, frameCount, _, outputData, _, pullInput in
            guard let pull = pullInput, let inBuf = self.inBuf else { return kAudioUnitErr_NoConnection }
            let n = Int(frameCount), rt = self.rt
            let inABL = inBuf.mutableAudioBufferList
            let inList = UnsafeMutableAudioBufferListPointer(inABL)
            for i in 0..<inList.count { inList[i].mDataByteSize = UInt32(n * 4) }
            var flags = AudioUnitRenderActionFlags(rawValue: 0)
            let st = pull(&flags, timestamp, frameCount, 0, inABL)
            if st != noErr { return st }

            // Dry signal first
            let outList = UnsafeMutableAudioBufferListPointer(outputData)
            for c in 0..<min(outList.count, inList.count) {
                if outList[c].mData == nil { outList[c].mData = inList[c].mData }
                else if outList[c].mData != inList[c].mData { memcpy(outList[c].mData, inList[c].mData, n * 4) }
                outList[c].mDataByteSize = UInt32(n * 4)
            }
            // Follow the host's tempo, time signature and beat position
            if let mc = self.musicalContextBlock {
                var tempo = 0.0, num = 4.0, den = 4, beat = 0.0
                if mc(&tempo, &num, &den, &beat, nil, nil), tempo > 0 {
                    rt.tempo = tempo; rt.sigNum = num; rt.sigDen = den; rt.lastBeat = beat
                }
            }
            guard rt.mode != 0, inList.count > 0, outList.count > 0 else { return noErr }

            // Host transport position (falls back to the render timestamp if the host gives none)
            var tf = AUHostTransportStateFlags(rawValue: 0), pos = 0.0, moving = true
            if let tb = self.transportStateBlock, tb(&tf, &pos, nil, nil) { moving = tf.contains(.moving) }
            else { pos = timestamp.pointee.mSampleTime }
            guard moving else { return noErr }
            let p = Int(pos)
            if rt.anchor < 0 { rt.anchor = p; rt.anchorBeat = rt.lastBeat }
            let base = p - rt.anchor

            if rt.mode == 1, let cp = rt.cap, base >= 0 {
                let a = inList[0].mData!.assumingMemoryBound(to: Float.self)
                let b = inList.count > 1 ? inList[1].mData!.assumingMemoryBound(to: Float.self) : a
                for i in 0..<n {
                    let j = base + i
                    if j >= rt.capCap { break }
                    cp[j] = 0.5 * (a[i] + b[i])
                }
                rt.capLen = max(rt.capLen, min(rt.capCap, base + n))
            } else if rt.mode == 2, let pp = rt.play {
                let o0 = outList[0].mData!.assumingMemoryBound(to: Float.self)
                let o1 = outList.count > 1 ? outList[1].mData!.assumingMemoryBound(to: Float.self) : o0
                let len = rt.playLen
                for i in 0..<n {
                    let j = base + i
                    if j >= 0 && j < len { o0[i] = pp[j]; o1[i] = pp[j] }
                }
            }
            return noErr
        }
    }
}
