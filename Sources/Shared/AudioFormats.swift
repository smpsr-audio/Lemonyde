// Lemonyde: original code, MIT licensed (see LICENSE).
import UniformTypeIdentifiers

/// File types offered by "Open…". iPadOS decodes all of these natively through AVAudioFile.
/// (Ogg Vorbis and Opus files are not supported by the system decoder.)
enum AudioFormats {
    static let summary = "WAV, MP3, M4A/AAC, AIFF, CAF and FLAC"
    static let types: [UTType] = {
        var t: [UTType] = [.wav, .mp3, .mpeg4Audio, .aiff]
        for ext in ["m4a", "aac", "flac", "caf", "aif", "aifc"] {
            if let u = UTType(filenameExtension: ext), !t.contains(u) { t.append(u) }
        }
        t.append(.audio)   // catch-all for anything else the system can decode
        return t
    }()
}
