/*
 * CompanionSetupView.swift — making someone, one question at a time, and meeting them. The same
 * steps open one by one from their About page to change something later.
 */

import AVFoundation
import SwiftUI
import HubKit

enum CompanionStep: Int, CaseIterable {
    case who, look, like, life, photos, skills, first, prompts
    /// Only from their page, once explicit talk is on.
    case intimate

    static let making = allCases.filter { $0 != .intimate }

    func title(_ name: String) -> String {
        let n = name.isEmpty ? "they" : name, whose = name.isEmpty ? "Their" : "\(name)’s"
        switch self {
        case .who: return "Who are they?"
        case .look: return name.isEmpty ? "What do they look like?" : "What does \(n) look like?"
        case .like: return name.isEmpty ? "What are they like?" : "What’s \(n) like?"
        case .life: return "What’s their life?"
        case .photos: return "What are their photos like?"
        case .skills: return "What can \(n) do?"
        case .first: return name.isEmpty ? "When do they write first?" : "When does \(n) write first?"
        case .prompts: return "\(whose) prompts"
        case .intimate: return "When it’s just you two"
        }
    }
}

struct CompanionSetupView: View {
    let id: UUID
    /// One step on its own, to change something. Nil: making someone new.
    let step: Int?
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var at = CompanionStep.who
    @State private var met = false

    private var companion: Companion? { CompanionStore.shared.companion(id) }
    private var shownStep: CompanionStep { step.flatMap(CompanionStep.init) ?? at }
    private var name: String { companion?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }

    var body: some View {
        if met, let companion { MeetView(companion: companion) } else { steps }
    }

    private var steps: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xxl) {
                if step == nil {
                    HStack(spacing: 5) {
                        ForEach(CompanionStep.making, id: \.self) { s in
                            Capsule().fill(s.rawValue <= at.rawValue ? Theme.Palette.text : Theme.Palette.surfaceStrong).frame(height: 3)
                        }
                    }
                    .accessibilityElement()
                    .accessibilityLabel("Step \(at.rawValue + 1) of \(CompanionStep.making.count)")
                }
                Text(shownStep.title(name)).font(.system(size: 28, weight: .semibold)).foregroundStyle(Theme.Palette.text)
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                StepFields(id: id, step: shownStep, isNew: step == nil)
                if let p = companion?.problem, !name.isEmpty { ErrorNotice(text: p) }
            }
            .padding(.horizontal, sizeClass == .regular ? Theme.Space.xxxl : Theme.Space.page).padding(.vertical, Theme.Space.m)
            .readableWidth()
        }
        .id(shownStep)
        .softTop()
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(step == nil && at != .who)
        .toolbar {
            if step == nil, at != .who {
                ToolbarItem(placement: .topBarLeading) {
                    Button { go(-1) } label: { Image(systemName: "chevron.backward") }.accessibilityLabel("Back")
                }
            }
        }
        .pageFoot(fades: true) {
            HStack(spacing: Theme.Space.m) {
                if step == nil, at == .who { Button("Surprise me", action: surprise).buttonStyle(.wideQuiet) }
                Button(step != nil ? "Done" : at == .prompts ? "Meet \(name)" : "Next", action: next)
                    .buttonStyle(.wideMain)
                    .disabled(companion?.problem != nil)
            }
            .padding(.horizontal, sizeClass == .regular ? Theme.Space.xxxl : Theme.Space.page)
            .readableWidth()
        }
        .onAppear {
            if UIDemo.scene == "companion-look" { at = .look }
            if UIDemo.scene == "companion-meet" { met = true }
        }
    }

    private func surprise() {
        CompanionStore.shared.update(id) { c in
            var g = SystemRandomNumberGenerator()
            c = CompanionChoices.surprise(c, using: &g)
        }
    }

    private func go(_ n: Int) { withAnimation(Theme.Motion.page) { at = CompanionStep(rawValue: at.rawValue + n) ?? at } }

    private func next() {
        guard step == nil else { if !router.path.isEmpty { router.path.removeLast() }; return }
        // the picture is on its way while the rest is asked
        if at == .look, companion?.face == nil, CompanionPictures.painter != nil { CompanionPictures.shared.portrait(id, newFace: false) }
        guard at == .prompts else { go(1); return }
        CompanionStore.shared.update(id) { $0.isDraft = false; $0.created = Date() }
        withAnimation(Theme.Motion.page) { met = true }
    }
}

/// What one step asks.
private struct StepFields: View {
    let id: UUID
    let step: CompanionStep
    let isNew: Bool
    @State private var pictures = CompanionPictures.shared

    var body: some View {
        let c = CompanionStore.shared.binding(id)
        switch step {
        case .who:
            VStack(spacing: 0) {
                FieldRow(title: "Name") {
                    TextField("Name", text: c.name).multilineTextAlignment(.trailing).textContentType(.givenName).submitLabel(.done).foregroundStyle(Theme.Palette.text)
                }
                FieldRow(title: "Age") {
                    HStack(spacing: Theme.Space.m) {
                        Text("\(c.wrappedValue.age)").monospacedDigit()
                        Stepper("Age", value: Binding(get: { c.wrappedValue.age }, set: { n in CompanionStore.shared.update(id) { $0.setAge(n) } }), in: Companion.youngest...99).labelsHidden()
                    }
                }
                FieldRow(title: "Voice", last: true) {
                    HStack(spacing: Theme.Space.s) {
                        Button { sample(c.wrappedValue) } label: { Image(systemName: "speaker.wave.2").frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton) }
                            .buttonStyle(.press).accessibilityLabel("Hear the voice")
                        VoiceMenu(voice: c.voice)
                    }
                }
            }
            Pills("Person", CompanionChoices.kinds, one: c.portrait.kind.small)
        case .look:
            PortraitPicture(id: id, height: 300)
            if CompanionPictures.painter == nil, !UIDemo.isOn { GetPainter() }
            PortraitPicks(portrait: c.portrait)
        case .like:
            Pills("Personality", CompanionChoices.traits, many: c.traits)
            Pills("Texts", ["Short", "Long", "In bursts"], one: pick(c.texting.length, [("Short", .short), ("Long", .long), ("In bursts", .bursts)]))
            Pills("Emoji", ["Never", "Sometimes", "Lots"], one: pick(c.texting.emoji, [("Never", .never), ("Sometimes", .seldom), ("Lots", .often)]))
            Pills("Disagrees", ["Gently", "Openly"], one: pick(c.texting.disagreesOpenly, [("Gently", false), ("Openly", true)]))
        case .life:
            VStack(spacing: 0) {
                FieldRow(title: "Work") { TextField("Work", text: words(c.work)).multilineTextAlignment(.trailing).foregroundStyle(Theme.Palette.text) }
                FieldRow(title: "City", last: true) { TextField("City", text: words(c.city)).multilineTextAlignment(.trailing).foregroundStyle(Theme.Palette.text) }
            }
            Pills("You two", CompanionChoices.bonds, one: c.bond)
            Pills("Into", CompanionChoices.into, many: c.into)
        case .photos:
            PainterPick(id: id, photos: true)
            PhotoPicks(id: id, title: "Taken as", group: .takenAs, all: CompanionChoices.photoKinds, picks: c.photos.takenAs, many: true)
            PhotoPicks(id: id, title: "Wears", group: .wearing, all: CompanionChoices.photoClothes, picks: c.photos.wears, many: true)
            PhotoPicks(id: id, title: "Where", group: .place, all: CompanionChoices.photoPlaces, picks: c.photos.places, many: true)
            PhotoPicks(id: id, title: "Light", group: .light, all: CompanionChoices.lights, picks: c.photos.light.alone)
            Pills("Sends them", ["When asked", "Sometimes", "Often"], one: pick(c.photos.sends, [("When asked", .never), ("Sometimes", .seldom), ("Often", .often)]))
        case .skills:
            VStack(spacing: 0) {
                ForEach(CompanionSkill.allCases, id: \.self) { s in
                    VStack(spacing: 0) {
                        Toggle(s.title, isOn: has(s, c.skills)).toggleStyle(InkSwitch()).font(Theme.Typography.body).frame(minHeight: 54)
                        if s != CompanionSkill.allCases.last { Hairline() }
                    }
                }
            }
        case .first:
            Pills(["Never", "Now and then", "Daily", "Often"], one: pick(c.writes, [("Never", .never), ("Now and then", .seldom), ("Daily", .daily), ("Often", .often)]))
            if c.wrappedValue.writes != .never {
                let all: [(String, Companion.About)] = [("Your plans", .plans), ("Their day", .theirDay), ("Good morning", .goodMorning), ("Good night", .goodNight), ("A photo", .photo), ("Something they found", .found)]
                Pills(title: "About", all: all.map(\.0), isOn: { p in all.first { $0.0 == p }.map { c.wrappedValue.about.contains($0.1) } ?? false }, tap: { p in
                    guard let a = all.first(where: { $0.0 == p })?.1 else { return }
                    if c.wrappedValue.about.contains(a) { c.wrappedValue.about.remove(a) } else { c.wrappedValue.about.insert(a) }
                })
                FieldRow(title: "Hours", last: true) {
                    HStack(spacing: Theme.Space.s) {
                        hour(c.wrappedValue.hours.lowerBound, 5...(c.wrappedValue.hours.upperBound - 1)) { n in c.wrappedValue.hours = n...c.wrappedValue.hours.upperBound }
                        Text("to")
                        hour(c.wrappedValue.hours.upperBound, (c.wrappedValue.hours.lowerBound + 1)...23) { n in c.wrappedValue.hours = c.wrappedValue.hours.lowerBound...n }
                    }
                }
                NotificationsOff()
            }
        case .prompts:
            PromptField(title: "System prompt", usual: Prompts.persona(c.wrappedValue), own: c.ownPrompt)
            PromptField(title: "Portrait", usual: { var p = c.wrappedValue.portrait; p.own = nil; return p.prompt(age: c.wrappedValue.age) }(), own: c.portrait.own)
            PromptField(title: "Photos", usual: CompanionPhoto.template, own: c.photos.own)
        case .intimate:
            Pills("Pace", Intimacy.paces, one: c.intimacy.pace)
            Pills("Who leads", Intimacy.leads, one: c.intimacy.lead)
            Pills("Tone", Intimacy.tones, many: c.intimacy.tone)
            Pills("Writes", Intimacy.lengths, one: c.intimacy.length)
            Pills(title: "Scene", all: Intimacy.scenes, isOn: { c.wrappedValue.intimacy.scene == $0 }, tap: { s in c.wrappedValue.intimacy.scene = c.wrappedValue.intimacy.scene == s ? nil : s })
            TextField("Your own scene", text: Binding(get: { c.wrappedValue.intimacy.scene.flatMap { Intimacy.scenes.contains($0) ? nil : $0 } ?? "" }, set: { c.wrappedValue.intimacy.scene = $0.isEmpty ? nil : $0 }), axis: .vertical).lineLimit(1...5).fieldStyle()
            TextField("What you like", text: words(c.intimacy.likes), axis: .vertical).lineLimit(1...5).fieldStyle()
            TextField("Never", text: words(c.intimacy.never), axis: .vertical).lineLimit(1...5).fieldStyle()
        }
    }

    private func pick<T: Equatable>(_ v: Binding<T>, _ all: [(String, T)]) -> Binding<String> {
        Binding(get: { all.first { $0.1 == v.wrappedValue }?.0 ?? "" }, set: { n in if let x = all.first(where: { $0.0 == n }) { v.wrappedValue = x.1 } })
    }

    private func words(_ v: Binding<String?>) -> Binding<String> { Binding(get: { v.wrappedValue ?? "" }, set: { v.wrappedValue = $0.isEmpty ? nil : $0 }) }

    private func has(_ s: CompanionSkill, _ v: Binding<Set<CompanionSkill>>) -> Binding<Bool> {
        Binding(get: { v.wrappedValue.contains(s) }, set: { on in if on { _ = v.wrappedValue.insert(s) } else { _ = v.wrappedValue.remove(s) } })
    }

    private func hour(_ now: Int, _ range: ClosedRange<Int>, set: @escaping (Int) -> Void) -> some View {
        Menu {
            Picker("Hour", selection: Binding(get: { now }, set: set)) { ForEach(Array(range), id: \.self) { Text("\($0):00").tag($0) } }
        } label: {
            Text("\(now):00").monospacedDigit().foregroundStyle(Theme.Palette.text).frame(minHeight: Theme.Size.iconButton).contentShape(Rectangle())
        }
    }

    private func sample(_ c: Companion) {
        Task {
            guard let v = await NaturalVoice.voice(of: c) else { Speech.shared.speak(c.hello(at: Date())); return }
            let p = VoiceSample.shared
            await p.play(c.hello(at: Date()), v)
        }
    }
}

/// Plays a few words in some voice.
@MainActor
final class VoiceSample {
    static let shared = VoiceSample()
    private var player: AVAudioPlayer?

    func play(_ words: String, _ voice: NaturalVoice.Config) async {
        var samples: [Float] = []
        do { for try await s in NaturalVoice.samples(words, voice) { samples += s } }
        catch { DiagnosticsCenter.shared.log("voice sample: \(error.localizedDescription)"); return }
        guard let wav = SendVoiceNote.wav(samples) else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        player = try? AVAudioPlayer(data: wav)
        player?.play()
    }
}

/// A prompt as it's sent, to change; "Reset" goes back to what the picks make.
private struct PromptField: View {
    let title: String
    let usual: String
    @Binding var own: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack {
                Text(title).font(Theme.Typography.heading).foregroundStyle(Theme.Palette.textSecondary)
                Spacer()
                if own != nil { Button("Reset") { own = nil }.font(Theme.Typography.line).foregroundStyle(Theme.Palette.text).buttonStyle(.press) }
            }
            .frame(minHeight: Theme.Size.iconButton)
            TextField(title, text: Binding(get: { own ?? usual }, set: { own = $0 == usual ? nil : $0 }), axis: .vertical)
                .lineLimit(3...14).font(Theme.Typography.line).foregroundStyle(Theme.Palette.text)
                .padding(Theme.Space.l)
                .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
    }
}

/// They're here: their picture, and the first thing they say.
private struct MeetView: View {
    let companion: Companion
    @Environment(AppRouter.self) private var router
    @State private var pictures = CompanionPictures.shared
    @State private var hello = ""

    var body: some View {
        let c = CompanionStore.shared.companion(companion.id) ?? companion
        CompanionFace(companion: c, side: 420)
            .ignoresSafeArea()
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.black.opacity(0), .black.opacity(0.82)], startPoint: .top, endPoint: .bottom).frame(height: 420).ignoresSafeArea().allowsHitTesting(false)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    if let job = pictures.portrait(of: c.id) { ProgressLine(value: pictures.progress(job) ?? 0) }
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
                        Text(c.name).foregroundStyle(.white)
                        Text("\(c.age)").foregroundStyle(.white.opacity(0.7))
                    }
                    .font(.system(size: 34, weight: .semibold))
                    Text(hello).font(Theme.Typography.body).foregroundStyle(.white)
                        .padding(.horizontal, Theme.Space.xl).padding(.vertical, Theme.Space.m)
                        .background(.white.opacity(0.2), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    Button("Say hi", action: start).buttonStyle(.wideMain)
                }
                .padding(Theme.Space.page)
                .readableWidth()
            }
            .background(Theme.Palette.background.ignoresSafeArea())
            .navigationBarBackButtonHidden()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { router.open(.companions) } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
                }
            }
            .onAppear {
                hello = c.hello(at: Date())
                if HubServices.shared.store.chat(with: c.id) == nil, !UIDemo.isOn { CompanionChat.send([.text(hello)], from: c.id) }
            }
    }

    private func start() {
        router.path = [.companions, .companion(companion.id)]
    }
}
