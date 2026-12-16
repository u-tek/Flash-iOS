/*
 * VoiceSettingsView.swift — Settings → Voice: the iPhone's own voices or a
 * natural voice through the user's OpenAI key. Styling comes from Theme / Components.
 */

import SwiftUI
import AVFoundation
import HubKit

struct VoiceSettingsView: View {
    @Environment(ProviderStore.self) private var providers
    @AppStorage(NaturalVoice.sourceKey) private var source = "system"
    @AppStorage(NaturalVoice.voiceKey) private var voice = NaturalVoice.voices[0]
    @State private var sample = CloudSpeaker()
    @State private var sampleError: String?

    var body: some View {
        let accounts = NaturalVoice.candidates(providers)
        Form {
            Section {
                Picker("Speak with", selection: $source) {
                    Text("iPhone voice (free, offline)").tag("system")
                    ForEach(accounts) { p in
                        Text("Natural voice (\(p.name))").tag(p.id.uuidString)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: { Text("Voice mode and Read aloud") } footer: {
                if accounts.isEmpty {
                    Text("Add an OpenAI account under Settings → AI providers to use natural voices.")
                } else {
                    Text("Natural voices cost about 1.5¢ per minute of speech, billed to that OpenAI key. The text being read is sent to OpenAI.")
                }
            }

            if source != "system" {
                Section {
                    Picker("Voice", selection: $voice) {
                        ForEach(NaturalVoice.voices, id: \.self) { Text($0.capitalized).tag($0) }
                    }
                    Button("Play a sample", systemImage: "play.circle") { playSample() }
                    if let sampleError { ErrorNotice(text: sampleError) }
                }
            } else {
                Section {
                    LabeledContent("Using", value: VoiceSession.voice.map { "\($0.name) (\(quality($0)))" } ?? "Default")
                    Button("Play a sample", systemImage: "play.circle") { Speech.shared.speak("Hi! This is how I'll sound when I read to you.") }
                } footer: {
                    Text("For a better built-in voice, download a Premium or Enhanced one in the Settings app → Accessibility → Spoken Content → Voices, then reopen this app.")
                }
            }
        }
        .navigationTitle("Voice")
        .onDisappear { sample.stop() }
    }

    private func playSample() {
        sampleError = nil
        sample.stop()
        guard let c = NaturalVoice.current() else { sampleError = "Choose an account first."; return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        sample.onError = { sampleError = $0 }
        sample.enqueue("Hi! This is how I'll sound when we talk.", c)
    }

    private func quality(_ v: AVSpeechSynthesisVoice) -> String {
        switch v.quality {
        case .premium: return "Premium"
        case .enhanced: return "Enhanced"
        default: return "Standard"
        }
    }
}
