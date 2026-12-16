/*
 * Speech.swift — read replies aloud with the system voices.
 */

import AVFoundation

@MainActor
final class Speech: NSObject {
    static let shared = Speech()
    private let synth = AVSpeechSynthesizer()

    func speak(_ text: String) {
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate); return }
        // Strip the most common markdown so it isn't read out.
        var t = text
        for s in ["**", "__", "`", "#"] { t = t.replacingOccurrences(of: s, with: "") }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        let u = AVSpeechUtterance(string: t)
        u.voice = AVSpeechSynthesisVoice(language: Locale.current.language.languageCode?.identifier)
        synth.speak(u)
    }

    func stop() { synth.stopSpeaking(at: .immediate) }
}
