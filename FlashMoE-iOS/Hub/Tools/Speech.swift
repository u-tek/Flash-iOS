/*
 * Speech.swift — read replies aloud: the natural voice when one is set up
 * (Settings → Voice), otherwise the best installed iPhone voice.
 */

import AVFoundation

@MainActor
final class Speech: NSObject {
    static let shared = Speech()
    private let synth = AVSpeechSynthesizer()
    private let cloud = CloudSpeaker()

    func speak(_ text: String) {
        if synth.isSpeaking || cloud.isSpeaking { stop(); return }
        // Strip the most common markdown so it isn't read out.
        var t = text
        for s in ["**", "__", "`", "#"] { t = t.replacingOccurrences(of: s, with: "") }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        if let c = NaturalVoice.current() {
            for chunk in Self.chunks(t) { cloud.enqueue(chunk, c) }
            return
        }
        let u = AVSpeechUtterance(string: t)
        u.voice = VoiceSession.voice
        synth.speak(u)
    }

    func stop() {
        synth.stopSpeaking(at: .immediate)
        cloud.stop()
    }

    /// Pieces of about `size` characters, cut after sentences, so speech starts quickly.
    static func chunks(_ text: String, size: Int = 500) -> [String] {
        var out: [String] = []
        var current = ""
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { s, _, _, _ in
            guard let s else { return }
            if current.count + s.count > size, !current.isEmpty { out.append(current); current = "" }
            current += s
        }
        if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(current) }
        return out
    }
}
