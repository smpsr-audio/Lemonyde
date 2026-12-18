// Lemonyde: original code, MIT licensed (see LICENSE).
import CoreAudioKit
import SwiftUI

public final class AudioUnitViewController: AUViewController, AUAudioUnitFactory {
    private var audioUnit: LemonydeAU?
    private let model = EditorModel()

    public override func viewDidLoad() {
        super.viewDidLoad()
        preferredContentSize = CGSize(width: 900, height: 600)
        let host = UIHostingController(rootView: EditorView(model: model))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        wire()
    }

    public func createAudioUnit(with componentDescription: AudioComponentDescription) throws -> AUAudioUnit {
        let au = try LemonydeAU(componentDescription: componentDescription, options: [])
        audioUnit = au
        DispatchQueue.main.async { self.wire() }
        return au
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
        model.status = "Plugin ready. Tap Record, play your host from the start of the part, then Stop capture."
    }
}
