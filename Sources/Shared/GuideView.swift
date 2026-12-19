// Lemonyde: original code, MIT licensed (see LICENSE).
import SwiftUI

struct GuideView: View {
    @Environment(\.dismiss) private var dismiss
    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.2.0" }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("USER GUIDE").font(.system(size: 11, weight: .semibold)).tracking(2).foregroundStyle(Theme.accent)
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(Pill(active: true))
            }
            .padding(.horizontal, 20).padding(.vertical, 10).background(Theme.header)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 8) {
                        LemonydeWordmark().frame(width: 220)
                        Text("Pitch editor by SMPSR Audio").font(.system(size: 13)).foregroundStyle(Theme.dim)
                    }
                    section("Getting started", [
                        "Tap Open… and choose a recording: \(AudioFormats.summary). Clips are limited to 20 seconds, and one voice or instrument works best. Or tap Demo to load the built-in “Welcome to Lemonyde” vocal.",
                        "Lemonyde analyses the pitch. Each note appears as a glowing block on the piano roll, labelled with its note name, and the view zooms to the part of the clip that has pitch. Grey dots show the original pitch and the yellow line shows your edit.",
                        "Undo and redo: the curved arrows at the left of the header step back and forward through your edits (pitch, timing, splits, knobs and sibilance, up to 100 steps). With a hardware keyboard use Cmd+Z and Cmd+Shift+Z. Opening a new clip clears the history.",
                        "Tap Original or Edited to listen, Stop to stop, and Export to save the edit as a WAV file."])
                    section("Tools", [
                        "Navigate: drag with one finger to move around the roll.",
                        "Shift: drag a note up or down to retune it. Tap a note to select it and show its knobs.",
                        "Grid: the Grid menu snaps note moves, stretches and splits to 1, 1/2, 1/4, 1/8, 1/16 (default) or 1/32 of a whole note. Set the tempo with the BPM stepper (in the plugin it follows your music app\u{2019}s tempo automatically). Choose Off for free timing.",
                        "Move in time: with the Shift tool, drag a note sideways. A mostly vertical drag changes its pitch instead.",
                        "Split: with the Split tool, press on a note, slide to the split point and lift your finger. The two parts can then be moved separately. Select a part and tap Join next to put them back together.",
                        "Stretch: with the Shift tool, drag the small grips at the left or right end of a note to make it shorter or longer. Dragging the right end moves everything after it. Dragging the left end borrows or gives time from the gap before the note.",
                        "Draw: paint a new pitch with a finger or Apple Pencil on the voiced parts.",
                        "Pitch snap always puts a note exactly on a semitone (a real note, never between two notes), both when you shift a note and when you draw. Pencil only lets the Pencil edit while fingers just move around.",
                        "Two fingers always pan, and pinching zooms time (sideways) or pitch (up and down)."])
                    section("Note knobs", [
                        "Drag a knob up or down to change it. Double-tap it to reset.",
                        "Length: exact note length (0.25× to 3×). Large stretches can sound rough.",
                        "Modulation: how much natural pitch movement is kept (0 flat, 1 original, 2 exaggerated).",
                        "Vib depth and Vib rate: add vibrato.",
                        "Left and right slope: bend the start or end of the note up or down.",
                        "Amplitude: note volume. Formant: changes vocal character without changing pitch.",
                        "Engine: Built-in (default) is Lemonyde\u{2019}s own pitch-synchronous engine and gives the cleanest sound. AudioKit (pitch shifting and time stretching by AudioKit and SoundpipeAudioKit) is available as an alternative and is more experimental. Parts of the clip you have not edited are always played back exactly as recorded, and only edited notes are re-synthesised.",
                        "Sibilance: raises or lowers \"s\" and \"sh\" sounds across the clip. Orange marks at the bottom show what was found.",
                        "Reset note restores one note's knobs. Reset restores everything."])
                    section("Using it as a plugin (AUv3)", [
                        "Add Lemonyde to a track in your music app. Tap Record, play from the start of the part, then tap Stop capture.",
                        "Edit as usual, then switch on Replace in host and play again from the same start position.",
                        "Your session (clip, edits, grid and settings) is saved inside the host project and comes back when you reopen it."])
                    section("GarageBand and Logic Pro", [
                        "Add Lemonyde as an Audio Unit effect on a track, then follow the plugin steps above.",
                        "The host decides the window size. If it offers layouts (GarageBand has a compact strip and bigger views), Lemonyde accepts all of them and adapts. Use the host\u{2019}s expand or full-screen control to make the window as large as you like; the interface fills it.",
                        "Short windows get a compact layout: one header row, smaller knobs and a More menu with the rest. Very small windows show a small tile.",
                        "The grid follows the host tempo and bars."])
                    section("Tips", [
                        "Clean, dry, single-voice recordings give the best results.",
                        "Large pitch shifts, strong formant changes and breathy voices can sound rough.",
                        "Ogg Vorbis and Opus files are not supported by iPadOS. Convert them to WAV or M4A first."])
                    VStack(alignment: .leading, spacing: 4) {
                        Text("ABOUT").font(.system(size: 10, weight: .semibold)).tracking(1.6).foregroundStyle(Theme.accent)
                        Text("Lemonyde \(version)").foregroundStyle(Theme.ink)
                        Text("Developed by SMPSR Audio").foregroundStyle(Theme.ink)
                        Text("© 2026 SMPSR Audio. MIT licensed.").foregroundStyle(Theme.dim)
                        Text("Uses AudioKit and SoundpipeAudioKit (MIT licensed).").foregroundStyle(Theme.dim)
                    }
                    .font(.system(size: 13))
                }
                .padding(24).frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity)
            }
        }
        .background(Theme.ground)
        .preferredColorScheme(.dark)
    }

    private func section(_ title: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(1.6).foregroundStyle(Theme.accent)
            ForEach(lines, id: \.self) { l in
                HStack(alignment: .top, spacing: 8) {
                    Text("•").foregroundStyle(Theme.dim)
                    Text(l).fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 14)).foregroundStyle(Theme.ink)
            }
        }
    }
}
