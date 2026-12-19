# Lemonyde

Developed by SMPSR Audio.

A touch-first pitch editor for iPad (SwiftUI + AVAudioEngine, iPadOS 17+), as a standalone app and as an
AUv3 plugin. Open a short recording, see its pitch on a piano roll, shift notes or draw a new pitch curve
with finger or Apple Pencil, shape each note, and hear the result.

## Demo sound and note detection

The Demo button loads `Sources/Shared/Resources/welcome-vocal.wav` (the "Welcome to Lemonyde" vocal: mono, 48 kHz, trimmed to
5.5 seconds with a short fade-out). Note detection ignores audio more than about 25 dB below the loud parts, so reverb tails
and room noise do not create notes. Short glides between notes are merged into the closest note, blips under about 60 ms are dropped,
and the piano roll zooms to the stretch of the clip that contains pitch. Each note block shows its note name.
On the demo vocal the notes found are G4, A4, G4, F4 and D4.

## Supported audio formats

Open… accepts WAV, MP3, M4A/AAC, AIFF, CAF and FLAC (anything iPadOS can decode), up to 20 seconds.
Ogg Vorbis and Opus are not supported by the system decoder; convert them first.

## Built-in guide

The Guide button in the lower right corner opens a short user guide (getting started, tools, knobs, plugin use, tips)
and an About section with the version and developer name. The text lives in `Sources/Shared/GuideView.swift`.

## License and provenance

Original code, copyright SMPSR Audio, MIT licensed (change `LICENSE` if you prefer another license).
It uses no code from PitchNet, HachiTune, JUCE or any other AGPL project. The signal processing is the
published YIN pitch tracker and TD-PSOLA, written from scratch. Keep it that way: do not copy source from
AGPL projects into this repo, or the whole app would have to become AGPL. Only add models or libraries
whose licenses you have checked.

## Build in Codemagic

`codemagic.yaml` at the repository root defines two workflows. Neither needs an Apple Developer account.

1. Push this folder to GitHub (the repository root must contain `codemagic.yaml`, `project.yml` and `Sources`).
2. In Codemagic choose Add application, connect the GitHub repository and select the `codemagic.yaml` configuration.
3. Start a build and pick **Compile check** first. It builds for the iOS Simulator and prints any compiler errors.
   Send me the lines starting with `error:` if it fails.
4. When it passes, start **Unsigned IPA for sideloading**. Download `Lemonyde.ipa` from the build's artifacts and install it
   with Sideloadly or AltStore (see below).

Builds start manually, so they only use free build minutes when you start them. To build on every push, remove the `#` in the
`triggering` block of the compile-check workflow. A third, commented-out workflow shows how to upload to TestFlight later.
The GitHub Actions workflow in `.github/workflows/ios.yml` does the same on GitHub and can be deleted if you only use Codemagic.

## Build without a Mac

1. Create a GitHub repo and push this folder (including `.github/`). The project file is generated
   by XcodeGen in CI from `project.yml`, so no `.xcodeproj` is committed.
2. Every push runs an unsigned simulator build to catch compile errors. Open the Actions tab to read the log.
3. For a sideloadable app: Actions > Lemonyde iPad build > Run workflow > `sideload-ipa`.
   Download the `Lemonyde-unsigned-ipa` artifact, then install the `.ipa` with Sideloadly or AltStore
   (free Apple ID: expires after 7 days, 3 apps at a time).
4. For TestFlight (paid developer account): add the secrets `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` and
   variables `APPLE_TEAM_ID`, `IOS_BUNDLE_ID`, create the app in App Store Connect, then run `testflight`.

## Look

Dark, glowing, studio-plugin styling in the spirit of modern mixing plugins such as FabFilter's, using the
palette of the LEMONYDE logo: near-black #111111, cream #F4F1EA, lemon #F5D90A. The wordmark in the header
is drawn as vector strokes in `Theme.swift` (`LemonydeWordmark`), all letters white. Notes are glowing
rounded blobs on a piano roll with a keyboard strip, the edited pitch is a glowing line, and the controls are
rotary knobs (drag up or down, double-tap to reset). The app icon is the logo's Y on lemon yellow
(`Sources/App/Assets.xcassets`). All colours live in `Theme.swift`.

This is an original design inspired by that style. It uses no FabFilter artwork, fonts or code.

## DSP engines (AudioKit)

The Engine menu (second header row) picks how an edit is rendered:

- **AudioKit** (default): pitch shifting uses SoundpipeAudioKit's `PitchShifter`, driven every ~6 ms by the edited pitch
  curve. Time stretching, and the gap changes made by moving notes, use AudioKit's `TimePitch`. Each piece is rendered
  offline through an AudioKit engine (`startTest` manual rendering).
- **Built-in**: Lemonyde's own TD-PSOLA engine. No dependencies, formant-preserving, and the fallback when AudioKit is
  missing or fails.

Neither AudioKit nor SoundpipeAudioKit has a formant shifter: their pitch shifters move formants together with pitch
(the "chipmunk" effect). So Lemonyde adds its own formant stage (`Pitch.formantWarp`, pitch-synchronous grain
resampling). In the AudioKit engine it runs BEFORE the shifter and pre-compensates, so after the shift the formants
land where the Formant knob says. Amplitude, sibilance and the 2 ms seam fades are plain Lemonyde code.

Practical notes: SoundpipeAudioKit's shifter is a time-domain delay-line design, so large shifts on solo voices can sound
rougher than the built-in engine. Rendering through AudioKit is slower than the built-in engine (one offline pass per edited
note). To build without AudioKit, delete the `packages:` block and the three `package:` dependency lines in `project.yml`;
everything AudioKit-specific sits under `#if canImport(SoundpipeAudioKit)` and the Engine menu disappears. If the package
version `5.6.0` does not resolve, set `branch: main` for both packages. See `THIRD_PARTY_NOTICES.md`.

## GarageBand and Logic Pro

The AUv3 is an effect ("SMPSR Audio: Lemonyde"). In GarageBand for iPad add it from a track's plug-in slots (Audio Unit Extensions;
the menu wording can differ between versions). It reads the host's tempo, time signature, bar position and transport.

- **Window size:** the host chooses the plugin window size, and an AUv3 cannot resize it from inside (a drag handle inside the
  plugin cannot move GarageBand's window). Lemonyde therefore does what the format allows: it accepts every window layout the host
  offers (`supportedViewConfigurations`), so GarageBand can show its expand or full-screen control, and the interface fills whatever
  size it is given. Windows shorter than about 520 pt get a compact layout (one header row, smaller knobs, a More menu, GarageBand's
  1024 x 335 letterbox fits). Very small windows show a tile. To make the plugin big, use the host's expand or full-screen control.
- **Saved with the project:** the host's project state includes the captured clip (as 16-bit audio, about 190 KB per second at
  48 kHz), your edits, note settings, grid, engine and where the clip sits on the timeline, so it all returns on reopening.
  A 30 second clip adds roughly 3 MB to the project.
- **Not verified on a device:** this was written from Apple's documentation and developer reports, not tested in GarageBand or Logic.
  Please report what each host shows.

## Undo and redo

Two curved-arrow buttons at the left of the header undo and redo edits, up to 100 steps. One drag of a note, one stroke
of the Draw tool, one knob drag, a split, a join or a reset each count as one step. Cmd+Z and Cmd+Shift+Z work with a
hardware keyboard. The history covers edits, not loading a clip, and is cleared when a new clip is opened or recorded.
The system three-finger-swipe undo gesture is not wired up yet.

## Time stretch

With the Shift tool, every note shows small grips at its left and right ends. Drag a grip to make that note
shorter or longer (0.25× to 4×). Dragging the right end moves everything after the note. Dragging the left end
keeps the note's end in place and borrows or gives time from the gap before it. The Length knob sets an exact value.
Notes are re-synthesised with TD-PSOLA (grains repeated or skipped), and the gaps between notes are stretched with
overlap-add. Big stretches of breathy or noisy sounds can be rough. In the AUv3 plugin, stretching changes the
length of the replaced audio, so later material no longer lines up with other tracks.

## Grid, splitting and moving notes

- Grid menu: snaps note moves, stretches and splits to 1, 1/2, 1/4, 1/8, 1/16 (default) or 1/32 of a whole note
  (1 = four beats). Choose Off for free timing. The BPM stepper sets the tempo (4/4, time zero is bar 1). The piano roll
  draws bar numbers, beat lines and finer grid lines, and thins them out when zoomed far out. In the plugin, the grid follows the
  host automatically: tempo, time signature and bar positions are read from the music app and shown as "Host … BPM". They
  update while the host is running audio, so before the first playback the plugin shows "Waiting for host tempo". The old Snap button is now called Pitch snap (whole semitones).
- Move: with the Shift tool, drag a note sideways to move it in time. A mostly vertical drag changes its pitch. A note
  uses up the gap on the side it moves toward, and pushes later notes if there is no gap left. It cannot move before the
  start of the clip.
- Split: with the Split tool, press on a note, slide to the split point (a dashed line shows it, snapped to the grid) and
  lift your finger. Both parts keep the note's settings and can be moved or stretched separately. Select a part and tap
  Join next to put the note back together.
- An unmoved split is seamless: both parts continue the same grain train in the PSOLA synthesis.

## Note controls

Select a note with the Shift tool, then use the knobs (double-tap a knob to reset it). These are
Lemonyde's own definitions, which may differ from other pitch editors:

- Modulation: scales pitch deviation around the note's centre (0 flat, 1 original, 2 doubled).
- Vibrato depth and rate: adds a sine vibrato on top.
- Left / right slope: a pitch offset at the start / end of the note that eases out over a quarter of its length.
- Amplitude: gain in dB. Formant: moves vocal character up or down independently of pitch (grain resampling).
- Sibilance (global): raises or lowers "s", "sh" and "t" sounds, found by zero-crossing rate. Orange marks
  along the bottom of the roll show what was detected.

## AUv3 plugin

The app contains an Audio Unit extension ("SMPSR Audio: Lemonyde", effect type). It works as record, edit, replace:

1. Put it on a vocal track in an AUv3 host (GarageBand, AUM, Logic Pro for iPad, Cubasis and others).
2. Tap Record, play the host from the start of the part, then tap Stop capture (up to 30 seconds).
3. Edit as in the app. Turn on Replace in host, then play again from the same start position: the edited audio
   replaces the dry signal, aligned to the host transport. Outside the clip you hear the dry signal.

Limits: hosts that do not report transport
position may drift; the render thread shares memory with the UI without locks; there is no tempo sync. Open and Export are standalone-app features.
Free Apple IDs: the extension needs its own App ID, which counts toward the weekly limit. If sideloading
fails, remove the extension in your sideloading tool and use the standalone app.

- Navigate: one finger pans. Two fingers always pan and pinch (sideways zooms time, up and down zooms pitch).
- Shift: drag a boxed note up or down. Draw: paint a new pitch where the original is voiced.
- Pencil only: the Pencil edits and fingers navigate.
- Play original / Play edited, then Export to save the edited WAV through the share sheet.

## Limits of this first version

- Single voice only (monophonic), clips up to 20 seconds (30 in the plugin).
- TD-PSOLA is simple and can sound rough on big shifts, breathy or noisy voices.
- Never compiled by its author on a real device: expect a few Swift compile fixes on the first CI run.


## Sound quality notes

- Unedited audio is copied sample for sample. Only notes you changed (pitch, formant, gain, vibrato, slopes, stretch) are re-synthesised,
  and touching notes are re-synthesised together so there is no seam between them.
- The built-in engine (default) finds its analysis marks by waveform similarity so every grain has the same phase within the period,
  normalises the overlap of the grains, and fades edited stretches in and out against the copied audio.
- AudioKit stays available as an alternative engine, but its real-time-style pitch shifter is noisier on solo voice, so it is not the default.
