// Lemonyde: original code, MIT licensed (see LICENSE).
import SwiftUI
import UniformTypeIdentifiers

/// True when the window is short (for example GarageBand's compact "letterbox" layout): smaller controls, one header row.
private struct CompactKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var compactUI: Bool { get { self[CompactKey.self] } set { self[CompactKey.self] = newValue } }
}

struct Pill: ButtonStyle {
    var active = false
    func makeBody(configuration: Configuration) -> some View { PillBody(configuration: configuration, active: active) }
    private struct PillBody: View {
        let configuration: Configuration
        let active: Bool
        @Environment(\.compactUI) private var compact
        var body: some View {
            configuration.label
                .font(.system(size: compact ? 11 : 12, weight: .medium)).tracking(0.3)
                .foregroundStyle(active ? Theme.ground : Theme.ink)
                .padding(.horizontal, compact ? 10 : 14).frame(minHeight: compact ? 34 : 44)
                .background(RoundedRectangle(cornerRadius: compact ? 8 : 10).fill(active ? Theme.accent : Theme.raised))
                .overlay(RoundedRectangle(cornerRadius: compact ? 8 : 10).stroke(active ? Theme.accent : Theme.line, lineWidth: 1))
                .shadow(color: active ? Theme.accent.opacity(0.35) : .clear, radius: 6)
                .opacity(configuration.isPressed ? 0.7 : 1)
        }
    }
}

/// Square icon button for undo and redo; dims when disabled.
struct IconPill: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { IconBody(configuration: configuration) }
    private struct IconBody: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled
        @Environment(\.compactUI) private var compact
        var body: some View {
            configuration.label
                .font(.system(size: compact ? 14 : 16, weight: .medium))
                .foregroundStyle(enabled ? Theme.ink : Theme.dim)
                .frame(width: compact ? 34 : 44, height: compact ? 34 : 44)
                .background(RoundedRectangle(cornerRadius: compact ? 8 : 10).fill(Theme.raised))
                .overlay(RoundedRectangle(cornerRadius: compact ? 8 : 10).stroke(Theme.line, lineWidth: 1))
                .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
        }
    }
}

/// Lays items out left to right and wraps to a new line when the width runs out.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxX: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > width { x = 0; y += rowH + lineSpacing; rowH = 0 }
            x += sz.width + spacing; rowH = max(rowH, sz.height); maxX = max(maxX, x - spacing)
        }
        return CGSize(width: proposal.width ?? maxX, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX { x = bounds.minX; y += rowH + lineSpacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
    }
}

/// The whole interface. It adapts to the window it is given:
/// full layout, compact layout for short windows (GarageBand's letterbox), and a small tile for tiny ones.
/// `uiScale` zooms everything, which helps when a host gives a small fixed window.
struct EditorView: View {
    @ObservedObject var model: EditorModel
    @State private var importing = false
    @State private var showGuide = false
    private var m: EditorModel { model }

    var body: some View {
        GeometryReader { geo in
            let scale = min(max(model.uiScale, 0.5), 2.0)
            let w = geo.size.width / scale, h = geo.size.height / scale
            let compact = h < 520
            Group {
                if w < 520 || h < 200 { tile } else { layout(compact: compact) }
            }
            .frame(width: w, height: h, alignment: .topLeading)
            .environment(\.compactUI, compact)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .clipped()
        }
        .background(Theme.ground)
        .preferredColorScheme(.dark)
        .environment(\.editHooks, EditHooks(begin: { m.beginEdit() }, end: { m.commitEdit() }))
        .onChange(of: m.segs) { _, _ in m.pushIfNeeded() }
        .onChange(of: m.sibDb) { _, _ in m.pushIfNeeded() }
        .onChange(of: m.dspEngine) { _, _ in m.pushIfNeeded() }
        .sheet(isPresented: $showGuide) { GuideView() }
        .fileImporter(isPresented: $importing, allowedContentTypes: AudioFormats.types) { r in
            if case .success(let u) = r { m.load(u) }
        }
    }

    private func layout(compact: Bool) -> some View {
        VStack(spacing: 0) {
            header(compact: compact)
            PianoRollView(model: model)
            controlPanel(compact: compact)
            statusBar(compact: compact)
        }
    }

    /// Very small window (for example a channel-strip tile): just the logo and the state.
    private var tile: some View {
        VStack(spacing: 8) {
            LemonydeWordmark().frame(width: 110)
            Text(m.recording ? "Recording…" : (m.replacing ? "Replacing" : "Ready"))
                .font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.dim)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.ground)
    }

    // MARK: Header pieces

    private var gridMenu: some View {
        Menu {
            Picker("Grid", selection: $model.gridDiv) {
                Text("Off").tag(0)
                ForEach([1, 2, 4, 8, 16, 32], id: \.self) { Text($0 == 1 ? "1" : "1/\($0)").tag($0) }
            }
        } label: {
            Text("Grid " + (model.gridDiv == 0 ? "off" : model.gridDiv == 1 ? "1" : "1/\(model.gridDiv)") + " ▾")
        }
        .buttonStyle(Pill(active: model.gridDiv > 0))
    }

    private func tempoControl(compact: Bool) -> some View {
        Group {
            if m.plugin == nil {
                Stepper(value: $model.bpm, in: 40...240, step: 1) {
                    Text("\(Int(model.bpm)) BPM").font(.system(size: compact ? 11 : 12, weight: .medium)).foregroundStyle(Theme.ink)
                }
                .fixedSize().padding(.horizontal, 10)
            } else {
                Text(model.hostTempo ? String(format: "Host %.1f BPM", model.bpm) : "Waiting for host tempo")
                    .font(.system(size: compact ? 11 : 12, weight: .medium)).foregroundStyle(model.hostTempo ? Theme.ink : Theme.dim)
                    .padding(.horizontal, 12)
            }
        }
        .frame(minHeight: compact ? 34 : 44)
        .background(RoundedRectangle(cornerRadius: compact ? 8 : 10).fill(Theme.raised))
        .overlay(RoundedRectangle(cornerRadius: compact ? 8 : 10).stroke(Theme.line, lineWidth: 1))
    }

    private var undoRedo: some View {
        HStack(spacing: 4) {
            Button { m.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .buttonStyle(IconPill()).disabled(!m.canUndo)
                .keyboardShortcut("z", modifiers: .command).accessibilityLabel("Undo")
            Button { m.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .buttonStyle(IconPill()).disabled(!m.canRedo)
                .keyboardShortcut("z", modifiers: [.command, .shift]).accessibilityLabel("Redo")
        }
    }

    private var toolPicker: some View {
        HStack(spacing: 4) {
            ForEach(Tool.allCases, id: \.self) { t in
                Button(t.rawValue) { model.tool = t }.buttonStyle(Pill(active: model.tool == t))
            }
        }
    }

    private var transport: some View {
        HStack(spacing: 8) {
            if m.plugin == nil {
                Button("Original") { m.play(edited: false) }.buttonStyle(Pill())
                Button("Edited") { m.play(edited: true) }.buttonStyle(Pill(active: m.playhead != nil))
                Button("Stop") { m.stop() }.buttonStyle(Pill())
                Button("Export") { m.exportEdited() }.buttonStyle(Pill())
                if let u = m.exportURL { ShareLink(item: u).foregroundStyle(Theme.accent) }
            } else {
                Button(m.recording ? "Stop capture" : "Record") { m.recording ? m.stopRecord() : m.armRecord() }
                    .buttonStyle(Pill(active: m.recording))
                Button("Replace in host") { m.setReplace(!m.replacing) }.buttonStyle(Pill(active: m.replacing))
            }
        }
    }

    private var enginePicker: some View {
        Picker("Engine", selection: $model.dspEngine) {
            ForEach(DSPEngine.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
    }

    private var zoomPicker: some View {
        Picker("Zoom", selection: $model.uiScale) {
            ForEach([0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { Text("\(Int($0 * 100))%").tag($0) }
        }
    }

    /// Options that do not fit in a compact header.
    private var moreMenu: some View {
        Menu {
            Toggle("Pitch snap", isOn: $model.snap)
            Toggle("Pencil only", isOn: $model.pencilOnly)
            Button("Demo") { m.demo() }
            if Renderer.audioKitAvailable { enginePicker }
            zoomPicker
            Button("Guide") { showGuide = true }
        } label: { Text("More ▾") }
        .buttonStyle(Pill())
    }

    /// Full layout: two rows (timing and transport, then tools and options). Compact layout: one row plus a More menu.
    /// If the window is narrow, items wrap onto an extra line instead of scrolling sideways.
    private func header(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if compact {
                FlowLayout(spacing: 6, lineSpacing: 4) {
                    LemonydeWordmark().frame(width: 96).frame(height: 34)
                    undoRedo
                    if m.plugin == nil { Button("Open…") { importing = true }.buttonStyle(Pill()) }
                    gridMenu
                    tempoControl(compact: true)
                    toolPicker
                    transport
                    Button("Reset") { m.perform { m.reset() } }.buttonStyle(Pill())
                    moreMenu
                }
            } else {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        LemonydeWordmark().frame(width: 118)
                        Text("PITCH EDITOR").font(.system(size: 8, weight: .medium)).tracking(2.2).foregroundStyle(Theme.dim)
                    }
                    Rectangle().fill(Theme.line).frame(width: 1, height: 30)
                    undoRedo
                    FlowLayout(spacing: 8, lineSpacing: 6) {
                        if m.plugin == nil { Button("Open…") { importing = true }.buttonStyle(Pill()) }
                        gridMenu
                        tempoControl(compact: false)
                        transport
                        Button("Reset") { m.perform { m.reset() } }.buttonStyle(Pill())
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                FlowLayout(spacing: 8, lineSpacing: 6) {
                    toolPicker
                    Button("Pitch snap") { model.snap.toggle() }.buttonStyle(Pill(active: model.snap))
                    Button("Pencil only") { model.pencilOnly.toggle() }.buttonStyle(Pill(active: model.pencilOnly))
                    Button("Demo") { m.demo() }.buttonStyle(Pill())
                    if Renderer.audioKitAvailable {
                        Menu { enginePicker } label: { Text("Engine: \(model.dspEngine.rawValue) ▾") }.buttonStyle(Pill())
                    }
                }
            }
        }
        .padding(.horizontal, compact ? 10 : 14).padding(.vertical, compact ? 4 : 8)
        .background(Theme.header)
    }

    // MARK: Controls and status

    private func bind(_ i: Int, _ kp: WritableKeyPath<NoteParams, Float>) -> Binding<Float> {
        Binding(get: { m.segs.indices.contains(i) ? m.segs[i].p[keyPath: kp] : 0 },
                set: { if m.segs.indices.contains(i) { m.segs[i].p[keyPath: kp] = $0 } })
    }

    private func sectionTitle(_ t: String) -> some View {
        Text(t).font(.system(size: 9, weight: .semibold)).tracking(1.6).foregroundStyle(Theme.accent)
            .rotationEffect(.degrees(-90)).fixedSize().frame(width: 12)
    }

    private func controlPanel(compact: Bool) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .center, spacing: compact ? 2 : 6) {
                sectionTitle("NOTE")
                if let i = m.selected, m.segs.indices.contains(i) {
                    Knob(title: "Length", value: bind(i, \.stretch), range: 0.25...3, reset: 1, unit: "×", digits: 2)
                    Knob(title: "Modulation", value: bind(i, \.mod), range: 0...2, reset: 1, unit: "×", digits: 2)
                    Knob(title: "Vib depth", value: bind(i, \.vibDepth), range: 0...1, unit: " st", digits: 2)
                    Knob(title: "Vib rate", value: bind(i, \.vibRate), range: 2...9, reset: 5.5, unit: " Hz")
                    Knob(title: "Left slope", value: bind(i, \.slopeL), range: -2...2, unit: " st", bipolar: true)
                    Knob(title: "Right slope", value: bind(i, \.slopeR), range: -2...2, unit: " st", bipolar: true)
                    Knob(title: "Amplitude", value: bind(i, \.gainDb), range: -24...12, unit: " dB", bipolar: true)
                    Knob(title: "Formant", value: bind(i, \.formant), range: -6...6, unit: " st", bipolar: true)
                    Button("Reset note") { m.perform { m.segs[i].p = NoteParams(); m.segs[i].gapAdd = 0 } }.buttonStyle(Pill()).padding(.leading, 6)
                    if m.segs.indices.contains(i + 1), m.segs[i].b == m.segs[i + 1].a {
                        Button("Join next") { m.perform { m.joinNote(i) } }.buttonStyle(Pill())
                    }
                } else {
                    Text("Select a note with the Shift tool to shape it.")
                        .font(.system(size: 12)).foregroundStyle(Theme.dim).frame(width: 330, alignment: .leading)
                }
                Rectangle().fill(Theme.line).frame(width: 1, height: compact ? 48 : 70).padding(.horizontal, 10)
                sectionTitle("GLOBAL")
                Knob(title: "Sibilance", value: $model.sibDb, range: -12...12, unit: " dB", bipolar: true)
            }
            .padding(.horizontal, 14).padding(.vertical, compact ? 4 : 8)
        }
        .background(Theme.panel)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private func smallMenuButton(_ label: String) -> some View {
        Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.ink)
            .padding(.horizontal, 14).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 9).fill(Theme.raised))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.line, lineWidth: 1))
            .frame(minHeight: 44).contentShape(Rectangle())
    }

    private func statusBar(compact: Bool) -> some View {
        HStack(spacing: 12) {
            Text(m.status).foregroundStyle(Theme.dim).lineLimit(1)
            Spacer()
            if !compact {
                Text("Double-tap a knob to reset  ·  © SMPSR Audio").foregroundStyle(Theme.dim.opacity(0.6))
                Menu { zoomPicker } label: { smallMenuButton("Zoom \(Int(model.uiScale * 100))% ▾") }
                Button { showGuide = true } label: { smallMenuButton("Guide") }
                    .accessibilityLabel("User guide")
            }
        }
        .font(.system(size: compact ? 10 : 11)).padding(.horizontal, 14)
        .frame(height: compact ? 24 : 44)
        .background(Theme.header)
    }
}
