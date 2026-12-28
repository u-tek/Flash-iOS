/*
 * Speech.swift — read replies aloud, with the voice from Settings → Voice.
 */

import AVFoundation
import HubKit

@MainActor
final class Speech {
    static let shared = Speech()
    private let player = VoicePlayer()

    private init() {
        player.onIdle = { [weak self] in self?.rest() }
    }

    /// Reads a reply; again while it's reading stops it. `sealed`: its chat is. `talking`: said as in a talk.
    func speak(_ text: String, sealed: Bool = false, talking: Bool = false) {
        if player.isSpeaking { stop(); return }
        player.answering = talking ? "" : nil
        player.choose = { await NaturalVoice.current(sealed: sealed) }
        var cutter = SpeechCutter()
        let pieces = cutter.take(text, final: true)
        guard !pieces.isEmpty else { return }
        VoicePack.shared.warmUp()
        SongPlayer.makeWay()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
            try player.start()
        } catch {
            DiagnosticsCenter.shared.recordError("voice", error.localizedDescription)
            return
        }
        for p in pieces { player.say(p) }
    }

    func stop() {
        player.stop()
        rest()
    }

    private func rest() {
        guard player.isRunning else { return }   // the sound may be someone else's: voice mode, dictation
        player.shutDown()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
