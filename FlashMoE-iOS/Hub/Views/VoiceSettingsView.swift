/*
 * VoiceSettingsView.swift — Settings → Voice: the iPhone's own voices, Kokoro on
 * the phone, or a natural voice through the user's OpenAI key. Styling comes from
 * Theme / Components.
 */

import SwiftUI
import AVFoundation
import HubKit

struct VoiceSettingsView: View {
    @Environment(ProviderStore.self) private var providers
    @AppStorage(NaturalVoice.sourceKey) private var source = "system"
    @AppStorage(NaturalVoice.voiceKey) private var voice = NaturalVoice.voices[0]
    @AppStorage(NaturalVoice.kokoroVoiceKey) private var kokoroVoice = KokoroVoice.voices[0].id
    @State private var sample = CloudSpeaker()
    @State private var sampleError: String?
    @State private var kokoroState: KokoroState = .unknown

    enum KokoroState { case unknown, loading, ready }

    var body: some View {
        let accounts = NaturalVoice.candidates(providers)
        Form {
            Section {
                Picker("Speak with", selection: $source) {
                    Text("iPhone voice (free, offline)").tag("system")
                    Text("Kokoro on this phone (free, offline, natural)").tag(NaturalVoice.kokoroSource)
                    ForEach(accounts) { p in
                        Text("Natural voice (\(p.name))").tag(p.id.uuidString)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: { Text("Voice mode and Read aloud") } footer: {
                if accounts.isEmpty {
                    Text("Kokoro downloads once (a few hundred MB) and runs on the Neural Engine. Add an OpenAI account under Settings → AI providers for OpenAI's voices.")
                } else {
                    Text("Kokoro downloads once (a few hundred MB) and runs on the Neural Engine. OpenAI voices cost about 1.5¢ per minute of speech, billed to that key, and the text being read is sent to OpenAI.")
                }
            }

            if source == NaturalVoice.kokoroSource {
                Section {
                    Picker("Voice", selection: $kokoroVoice) {
                        ForEach(KokoroVoice.voices) { Text($0.name).tag($0.id) }
                    }
                    Button("Play a sample", systemImage: "play.circle") { playSample() }
                        .disabled(kokoroState == .loading)
                    switch kokoroState {
                    case .loading: ProgressRow(text: "Getting the voice ready (the first time it downloads)…")
                    case .ready: Label("Ready, works offline", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                    case .unknown: EmptyView()
                    }
                    if let sampleError { ErrorNotice(text: sampleError) }
                }
                .task(id: source) { await prepareKokoro() }
            } else if source != "system" {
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

    private func prepareKokoro() async {
        if await KokoroVoice.shared.isReady { kokoroState = .ready; return }
        kokoroState = .loading
        sampleError = nil
        do {
            _ = try await KokoroVoice.shared.prepare()
            kokoroState = .ready
        } catch {
            kokoroState = .unknown
            sampleError = error.localizedDescription
        }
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
