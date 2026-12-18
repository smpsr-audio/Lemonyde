// Lemonyde: original code, MIT licensed (see LICENSE).
import CoreAudioKit
import SwiftUI

public final class AudioUnitViewController: AUViewController, AUAudioUnitFactory {
    private var audioUnit: LemonydeAU?
    private let model = EditorModel()

    public override func viewDidLoad() {
        super.viewDidLoad()
        preferredContentSize = CGSize(width: 1024, height: 640)   // used by hosts that do not offer layouts
        let host = UIHostingController(rootView: EditorView(model: model))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        wire()
    }

    /// GarageBand/Logic ask which window layouts the plugin supports (compact, expanded, full screen).
    /// Accepting them lets the host offer its expand control; the interface adapts to whatever size it gets.
    public override func supportedViewConfigurations(_ availableViewConfigurations: [AUAudioUnitViewConfiguration]) -> IndexSet {
        var set = IndexSet()
        for (i, c) in availableViewConfigurations.enumerated() where c.width >= 300 && c.height >= 100 { set.insert(i) }
        return set
    }

    public func createAudioUnit(with componentDescription: AudioComponentDescription) throws -> AUAudioUnit {
        let au = try LemonydeAU(componentDescription: componentDescription, options: [])
        audioUnit = au
        DispatchQueue.main.async { self.wire() }
        return au
    }

    /// Runs main-actor work from whichever thread the host calls us on (it may ask for state off the main thread).
    private static func onMain<T>(_ f: @MainActor () -> T) -> T {
        if Thread.isMainThread { return MainActor.assumeIsolated { f() } }
        return DispatchQueue.main.sync { MainActor.assumeIsolated { f() } }
    }

    private func apply(_ d: [String: Any]) {
        model.importState(d)
        if let rt = audioUnit?.rt {
            if let a = d["anchor"] as? Int { rt.anchor = a }
            if let b = d["anchorBeat"] as? Double { rt.anchorBeat = b }
            let rep = d["replace"] as? Bool ?? false
            model.replacing = rep; rt.mode = rep ? 2 : 0
        }
    }

    private func wire() {
        guard let rt = audioUnit?.rt, model.plugin == nil else { return }
        model.plugin = PluginHooks(
            arm: { rt.arm() },
            stopCapture: { rt.stopCapture() },
            replace: { on in rt.mode = on ? 2 : 0 },
            push: { audio in rt.setPlay(audio) },
            sampleRate: { Float(rt.sampleRate) },
            hostInfo: { rt.tempo > 0 ? HostInfo(tempo: rt.tempo, num: rt.sigNum, den: rt.sigDen,
                                                anchorBeat: rt.anchor >= 0 ? rt.anchorBeat : nil) : nil })
        // The render thread records the host's tempo, time signature and beat position; the grid follows them.
        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            Task { @MainActor in
                if let info = self.model.plugin?.hostInfo() { self.model.applyHost(info) }
            }
        }
        audioUnit?.stateProvider = { [weak self] in
            guard let self else { return [:] }
            return AudioUnitViewController.onMain { self.model.exportState() }
        }
        audioUnit?.stateConsumer = { [weak self] d in DispatchQueue.main.async { self?.apply(d) } }
        if let saved = audioUnit?.pendingState { apply(saved) }
        model.status = "Plugin ready. Tap Record, play your host from the start of the part, then Stop capture."
    }
}
