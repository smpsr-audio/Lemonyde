# Third-party software

Lemonyde uses these open-source packages, added through Swift Package Manager (see `project.yml`).
Keep their copyright and licence notices with any distribution of the app, as their licences require.

| Package | Used for | Licence |
|---|---|---|
| AudioKit (github.com/AudioKit/AudioKit) | Audio engine, offline rendering, time stretching (TimePitch) | MIT |
| AudioKitEX (github.com/AudioKit/AudioKitEX) | Pulled in by SoundpipeAudioKit | MIT |
| SoundpipeAudioKit (github.com/AudioKit/SoundpipeAudioKit) | Pitch shifting (PitchShifter, based on Soundpipe) | MIT |
| Soundpipe (inside SoundpipeAudioKit) | Low-level DSP in C | MIT |
| KissFFT (github.com/AudioKit/KissFFT) | FFT, pulled in by AudioKit | BSD |

Check each package's LICENSE file in its repository for the exact text. If you add or update packages, update this list.
