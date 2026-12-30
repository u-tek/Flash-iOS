/*
 * VoiceSettingsView.swift — Settings → Voice: who speaks in voice mode and Read aloud.
 * Phonon or ZONOS3-Mini on the phone, the iPhone's own voices, or OpenAI's with the user's key. The
 * models of dictation and of who says what in a recording. And running the app by asking.
 * Styling comes from Theme / Components.
 */

import SwiftUI
import AVFoundation
import HubKit

struct VoiceSettingsView: View {
    @Environment(ProviderStore.self) private var providers
    @AppStorage(NaturalVoice.sourceKey) private var source = NaturalVoice.defaultSource
    @AppStorage(NaturalVoice.voiceKey) private var voice = NaturalVoice.voices[0]
    @AppStorage(NaturalVoice.phononVoiceKey) private var phononVoice = PhononVoice.voices[0].id
    @AppStorage(NaturalVoice.livelyVoiceKey) private var livelyVoice = LivelyVoices.all[0].id
    @State private var pack = VoicePack.shared
    @State private var dictation = DictationPack.shared
    @State private var speakers = SpeakerPack.shared
    @State private var sampleError: String?

    var body: some View {
        SettingsPage(title: SettingEntry.Page.voice.name) {
            RowGroup {
                UnfoldRow(id: "voice", value: NaturalVoice.speaker(providers)) {
                    VStack(spacing: Theme.Space.s) {
                        ForEach(engines, id: \.id) { e in
                            PickRow(title: e.name, detail: e.detail, isOn: source == e.id) { source = e.id }
                        }
                    }
                    voices
                    if let sampleError { ErrorNotice(text: sampleError).padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.l) }
                }
                if SpeechModel.knowsLanguage {
                    UnfoldRow(id: "voice.dictation", value: dictation.isOnPhone ? "On" : "Off") {
                        PackRow(pack: dictation) { RowLine(title: "Parakeet Ultra", value: dictation.size) }
                        credit("NVIDIA and Moondream, CC BY 4.0", SpeechModel.page)
                    }
                }
                UnfoldRow(id: "voice.speakers", value: speakers.isOnPhone ? "On" : "Off") {
                    PackRow(pack: speakers) { RowLine(title: "Community-1", value: speakers.size) }
                    credit("pyannote, WeSpeaker, BUT Speech@FIT and Fluid Inference, CC BY 4.0", SpeakerModel.page)
                }
            }
            RowGroup(title: "Asking") {
                SwitchRow(id: "app.itself")
                SwitchRow(id: "app.touch")
                if !AppDesk.shared.commands.isEmpty {
                    UnfoldRow(id: "app.own", value: "\(AppDesk.shared.commands.count)") { OwnCommands() }
                }
            }
        }
        .animation(Theme.Motion.pane, value: source)
        .task(id: source) {
            Speech.shared.stop()
            sampleError = nil
            if source == NaturalVoice.livelySource { LivelyDesk.shared.warmUp() } else if PhononVoice.isOnPhone { pack.warmUp() }
        }
        .onDisappear { Speech.shared.stop() }
    }

    /// Whose model it is.
    private func credit(_ words: String, _ page: URL) -> some View {
        Link(destination: page) {
            RowLine(title: words) { Image(systemName: "arrow.up.right").foregroundStyle(Theme.Palette.textSecondary) }
        }
        .buttonStyle(RowStyle())
    }

    private struct Engine { let id: String, name: String, detail: String }

    private var engines: [Engine] {
        [Engine(id: NaturalVoice.phononSource, name: "Phonon", detail: "On this iPhone"),
         Engine(id: NaturalVoice.livelySource, name: LivelyModel.name, detail: "On this iPhone"),
         Engine(id: NaturalVoice.systemSource, name: "iPhone", detail: "On this iPhone")]
            + NaturalVoice.candidates(providers).map { Engine(id: $0.id.uuidString, name: $0.name, detail: "About 1.5¢ a minute") }
    }

    /// The voices of the one that's picked: tap one and it says hello.
    @ViewBuilder
    private var voices: some View {
        switch source {
        case NaturalVoice.phononSource:
            PackRow(pack: pack) { tiles(PhononVoice.voices.map { ($0.id, $0.name) }, picked: phononVoice) { phononVoice = $0 } }
        case NaturalVoice.livelySource:
            LivelyRow(problem: $sampleError) {
                tiles(LivelyVoices.all.map { ($0.id, $0.title) }, picked: livelyVoice) { livelyVoice = $0 }
            }
        case NaturalVoice.systemSource:
            RowLine(title: "Voice", value: SystemVoice.voice().map { "\($0.name), \(quality($0))" } ?? "Default")
            ActRow(title: "Play a sample", symbol: "play.fill", action: sample)
        default:
            tiles(NaturalVoice.voices.map { ($0, $0.capitalized) }, picked: voice) { voice = $0 }
        }
    }

    private func tiles(_ all: [(id: String, name: String)], picked: String, pick: @escaping (String) -> Void) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: Theme.Space.s + 2)], spacing: Theme.Space.s + 2) {
            ForEach(all, id: \.id) { v in
                let on = v.id == picked
                let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                Button {
                    Feel.tick()
                    withAnimation(Theme.Motion.pop) { pick(v.id) }
                    sample()
                } label: {
                    HStack(spacing: Theme.Space.s) {
                        Image(systemName: "waveform").font(.system(size: 13, weight: .semibold))
                            .symbolEffect(.variableColor.iterative, options: .repeat(2), value: on)
                            .foregroundStyle(on ? Theme.Palette.onProminent : Theme.Palette.textTertiary)
                        Text(v.name).font(Theme.Typography.line.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(on ? Theme.Palette.onProminent : Theme.Palette.text)
                    .padding(.horizontal, Theme.Space.m + 2).frame(height: 46)
                    .background(on ? Theme.Palette.prominent : Theme.Palette.surface, in: shape)
                    .contentShape(shape)
                }
                .buttonStyle(.press)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(RowSpace.side)
    }

    private func sample() {
        Speech.shared.stop()
        guard source == NaturalVoice.livelySource else { Speech.shared.speak("Hi! This is how I'll sound when we talk."); return }
        Speech.shared.speak(LivelyVoices.hello(LivelyVoices.voice(livelyVoice).language), talking: true)
    }

    private func quality(_ v: AVSpeechSynthesisVoice) -> String {
        switch v.quality {
        case .premium: return "Premium"
        case .enhanced: return "Enhanced"
        default: return "Standard"
        }
    }
}

/// Things the app was shown once, by the name it does them under.
private struct OwnCommands: View {
    @State private var desk = AppDesk.shared

    var body: some View {
        ForEach(desk.commands) { c in
            HStack(spacing: 0) {
                Button { desk.play(c) } label: {
                    VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                        Text(c.name).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                        Text(c.steps.map(desk.line).filter { !$0.isEmpty }.joined(separator: ", ")).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).lineLimit(3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.m)
                }
                .buttonStyle(RowStyle())
                CrossButton(label: "Forget \(c.name)", quiet: true) { withAnimation(Theme.Motion.quick) { desk.forget(c) } }.padding(.trailing, Theme.Space.xs)
            }
        }
    }
}

/// A model's download, or `content` once it's on the phone.
struct PackRow<Content: View>: View {
    let pack: ModelPack
    @ViewBuilder let content: Content

    var body: some View {
        switch pack.state {
        case .downloading(let f):
            VStack(alignment: .leading, spacing: 0) {
                RowLine(title: "Downloading", value: "\(Int(f * 100))% of \(pack.size)")
                ProgressLine(value: f, color: Theme.Palette.text).padding(.horizontal, RowSpace.side).padding(.bottom, Theme.Space.l)
            }
        case .loading:
            ProgressRow(text: "Getting it ready").padding(.horizontal, RowSpace.side).frame(maxWidth: .infinity, minHeight: RowSpace.height, alignment: .leading)
        case .missing:
            get
        case .failed(let why):
            get
            ErrorNotice(text: why).padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.l)
        case .stored, .ready:
            content
        }
    }

    private var get: some View { ActRow(title: "Download, \(pack.size)", symbol: "arrow.down") { pack.get() } }
}

/// The lively voice's download, or `content` once it's on the phone, with what deletes it.
private struct LivelyRow<Content: View>: View {
    @Binding var problem: String?
    @ViewBuilder let content: Content
    @State private var isDeleting = false
    private let desk = LivelyDesk.shared
    private let downloads = DownloadManager.shared

    private var isComing: Bool { downloads.activeDownload?.catalogId == LivelyModel.id && downloads.activeDownload?.status != .complete }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isComing {
                DownloadLine(id: LivelyModel.id, problem: $problem).padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.l)
            } else if downloads.isQueued(LivelyModel.id) {
                RowLine(title: "Waiting") { Button("Cancel", role: .destructive) { downloads.unqueue(LivelyModel.id) }.font(Theme.Typography.line).buttonStyle(.borderless) }
            } else if desk.isLoading {
                ProgressRow(text: "Getting it ready").padding(.horizontal, RowSpace.side).frame(maxWidth: .infinity, minHeight: RowSpace.height, alignment: .leading)
            } else if desk.isHere {
                content
                ActRow(title: "Delete, \(LivelyModel.size)", symbol: "trash", danger: true) { isDeleting = true }
            } else {
                ActRow(title: "Download, \(LivelyModel.size)", symbol: "arrow.down") {
                    problem = nil
                    do { try LivelyModel.startDownload() } catch { problem = error.localizedDescription }
                }
            }
        }
        .onChange(of: downloads.activeDownload?.status) { desk.warmUp() }
        .alert("Delete \(LivelyModel.name)?", isPresented: $isDeleting) {
            Button("Delete", role: .destructive) { Task { await LivelyModel.delete() } }
            Button("Cancel", role: .cancel) {}
        }
    }
}
