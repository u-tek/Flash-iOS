/*
 * VoiceSettingsView.swift — Settings → Voice: who speaks in voice mode and Read aloud.
 * Phonon or Kokoro on the phone, the iPhone's own voices, or OpenAI's with the user's key.
 * Styling comes from Theme / Components.
 */

import SwiftUI
import AVFoundation
import HubKit

struct VoiceSettingsView: View {
    @Environment(ProviderStore.self) private var providers
    @AppStorage(NaturalVoice.sourceKey) private var source = NaturalVoice.defaultSource
    @AppStorage(NaturalVoice.voiceKey) private var voice = NaturalVoice.voices[0]
    @AppStorage(NaturalVoice.kokoroVoiceKey) private var kokoroVoice = KokoroVoice.voices[0].id
    @AppStorage(NaturalVoice.phononVoiceKey) private var phononVoice = PhononVoice.voices[0].id
    @State private var pack = VoicePack.shared
    @State private var sampleError: String?
    @State private var kokoroLoading = false

    var body: some View {
        let accounts = NaturalVoice.candidates(providers)
        Form {
            Section {
                Picker("Speak with", selection: $source) {
                    Text("Phonon").tag(NaturalVoice.phononSource)
                    Text("Kokoro").tag(NaturalVoice.kokoroSource)
                    Text("iPhone").tag(NaturalVoice.systemSource)
                    ForEach(accounts) { p in
                        Text("\(p.name), about 1.5¢ a minute").tag(p.id.uuidString)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: { Text("Voice mode and Read aloud") }

            Section {
                switch source {
                case NaturalVoice.phononSource:
                    Picker("Voice", selection: $phononVoice) {
                        ForEach(PhononVoice.voices) { Text($0.name).tag($0.id) }
                    }
                    phononRow
                case NaturalVoice.kokoroSource:
                    Picker("Voice", selection: $kokoroVoice) {
                        ForEach(KokoroVoice.voices) { Text($0.name).tag($0.id) }
                    }
                    if kokoroLoading { ProgressRow(text: "Getting the voice ready") } else { sampleButton }
                case NaturalVoice.systemSource:
                    LabeledContent("Using", value: SystemVoice.voice().map { "\($0.name) (\(quality($0)))" } ?? "Default")
                    sampleButton
                default:
                    Picker("Voice", selection: $voice) {
                        ForEach(NaturalVoice.voices, id: \.self) { Text($0.capitalized).tag($0) }
                    }
                    sampleButton
                }
                if let sampleError { ErrorNotice(text: sampleError) }
            }
        }
        .navigationTitle("Voice")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: source) {
            Speech.shared.stop()
            sampleError = nil
            if source == NaturalVoice.kokoroSource { await prepareKokoro() } else if PhononVoice.isOnPhone { pack.warmUp() }
        }
        .onDisappear { Speech.shared.stop() }
    }

    @ViewBuilder private var phononRow: some View {
        switch pack.state {
        case .downloading(let f):
            ProgressView(value: f) { Text("Downloading, \(Int(f * 100))% of \(VoicePack.size)").font(Theme.Typography.secondary) }
        case .loading:
            ProgressRow(text: "Getting the voice ready")
        case .missing:
            Button("Download, \(VoicePack.size)", systemImage: "arrow.down.circle") { pack.get() }
        case .failed(let why):
            Button("Download, \(VoicePack.size)", systemImage: "arrow.down.circle") { pack.get() }
            ErrorNotice(text: why)
        case .stored, .ready:
            sampleButton
        }
    }

    private var sampleButton: some View {
        Button("Play a sample", systemImage: "play.circle") {
            Speech.shared.stop()
            Speech.shared.speak("Hi! This is how I'll sound when we talk.")
        }
    }

    private func prepareKokoro() async {
        if await KokoroVoice.shared.isReady { return }
        kokoroLoading = true
        do { try await KokoroVoice.shared.prepare() } catch { sampleError = error.localizedDescription }
        kokoroLoading = false
    }

    private func quality(_ v: AVSpeechSynthesisVoice) -> String {
        switch v.quality {
        case .premium: return "Premium"
        case .enhanced: return "Enhanced"
        default: return "Standard"
        }
    }
}
