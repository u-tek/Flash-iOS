/*
 * CompanionAboutView.swift — who they are, on one page: their portrait and what decides it,
 * what they remember about you, when they write first, their voice, what they're like, their
 * photos and their prompt. Everything is changed where it stands; the ask box tells them
 * something to remember.
 */

import SwiftUI
import HubKit

struct CompanionAboutView: View {
    let id: UUID
    @Environment(ConversationStore.self) private var store
    @Environment(ChatRunner.self) private var runner
    @Environment(AppRouter.self) private var router
    @Environment(\.isCover) private var cover
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var companions = CompanionStore.shared
    @State private var stage = AskStage.shared
    @State private var show: PictureShow?
    @Namespace private var space
    @State private var askingAge = false
    @State private var deleting = false
    @State private var calling = false
    /// The portrait's picks are out.
    @State private var showsLook = false
    @State private var isPast = false
    /// What was just forgotten, and where it stood.
    @State private var gone: Gone?
    @State private var problem: String?

    private struct Gone: Equatable { let memory: Remembered; let at: Int }

    private var ask: AskModel { stage.model(for: .companionAbout(id)) }

    var body: some View {
        ScrollViewReader { page in
            ScrollView {
                if let c = companions.companion(id) {
                    VStack(alignment: .leading, spacing: Theme.Space.xxl) {
                        VStack(alignment: .leading, spacing: Theme.Space.xl) {
                            hero(c)
                            if showsLook { LookPicks(id: id).transition(.opacity.combined(with: .offset(y: -Theme.Space.l))) }
                        }
                        remembers(c).id("remembers")
                        writes(c)
                        VStack(alignment: .leading, spacing: Theme.Space.m) { title("Voice"); VoiceTiles(id: id) }
                        personality(c)
                        pictures(c)
                        VStack(alignment: .leading, spacing: Theme.Space.m) {
                            title("Prompt")
                            OwnWords(parts: Prompts.personaParts(c), own: companions.binding(id).ownPrompt)
                            if let p = c.problem { ErrorNotice(text: p) }
                        }
                        justUs(c)
                        RowGroup { ActRow(title: "Delete \(c.name)", danger: true) { deleting = true } }
                    }
                    .padding(.horizontal, sizeClass == .regular ? Theme.Space.xxxl : Theme.Space.page).padding(.vertical, Theme.Space.m)
                    .readableWidth()
                }
            }
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 230 } action: { _, now in withAnimation(Theme.Motion.quick) { isPast = now } }
            .onAppear { fillAskBox { withAnimation(Theme.Motion.page) { page.scrollTo("remembers", anchor: .top) } } }
        }
        .softTop()
        .scrollDismissesKeyboard(.interactively)
        .roomForAskBox()
        .overlay(alignment: .bottom) {
            ZStack { if let g = gone { Toast(word: "Forgotten") { undo(g) }.id(g.memory.id) } }
                .padding(.bottom, stage.height + Theme.Space.m)
                .animation(Theme.Motion.pop, value: gone)
        }
        .task(id: gone) {
            guard gone != nil else { return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { gone = nil }
        }
        .screenBackground()
        .navigationTitle(isPast ? companions.companion(id)?.name ?? "" : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { stage.takeCursorOut(); calling = true } label: { Image(systemName: "phone") }
                    .disabled(runner.isRunning).accessibilityLabel("Call")
            }
        }
        .fullScreenCover(isPresented: $calling) { if let chat = companions.chat(with: id) { VoiceModeView(conversationId: chat) } }
        .pictureViewer($show, from: space)
        .sheet(isPresented: $askingAge) { AgeSheet { companions.update(id) { $0.explicit = true } } }
        .confirmationDialog("Delete \(companions.companion(id)?.name ?? "")?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { router.open(.companions); companions.remove(id) }
        } message: { Text("Your chat, their photos and what they remember go too.") }
        .onAppear {
            if UIDemo.scene == "companion-age" { askingAge = true }
            if UIDemo.scene == "companion-portrait" { showsLook = true }
        }
    }

    private func title(_ t: String) -> some View {
        Text(t).font(Theme.Typography.groupTitle).foregroundStyle(Theme.Palette.text).padding(.leading, Theme.Space.s).accessibilityAddTraits(.isHeader)
    }

    // MARK: the portrait

    private func hero(_ c: Companion) -> some View {
        Button { withAnimation(Theme.Motion.grow) { showsLook.toggle() } } label: {
            GrowingPortrait(companion: c, side: 360)
                .visualEffect { v, g in v.offset(y: max(0, -g.frame(in: .scrollView).minY) * 0.28) }
                .frame(height: cover || sizeClass == .regular ? 250 : 320).frame(maxWidth: .infinity)
                .pictureFade()
                .overlay(alignment: .bottom) {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
                        Text(c.name).foregroundStyle(.white)
                        Text("\(c.age)").foregroundStyle(.white.opacity(0.7)).monospacedDigit()
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
                            .rotationEffect(.degrees(showsLook ? 180 : 0))
                    }
                    .font(.system(size: 26, weight: .semibold)).lineLimit(1)
                    .padding(Theme.Space.xl)
                }
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
        .buttonStyle(.press)
        .accessibilityLabel("\(c.name), \(c.age)")
        .accessibilityHint(showsLook ? "Folds how they look" : "Changes how they look")
    }

    // MARK: what they remember

    private func remembers(_ c: Companion) -> some View {
        RowGroup(title: "Remembers") {
            if c.memories.isEmpty { RowLine(title: "Nothing yet") {} }
            ForEach(c.memories.sorted { $0.learned > $1.learned }) { m in
                MemoryRow(memory: m, day: Self.day(m)) { t in
                    companions.update(id) { c in if let i = c.memories.firstIndex(where: { $0.id == m.id }) { c.memories[i].text = t } }
                } forget: {
                    guard let i = companions.companion(id)?.memories.firstIndex(where: { $0.id == m.id }) else { return }
                    Feel.tick()
                    withAnimation(Theme.Motion.quick) { companions.update(id) { $0.memories.removeAll { $0.id == m.id } }; gone = Gone(memory: m, at: i) }
                }
            }
        }
        .animation(Theme.Motion.pop, value: c.memories.map(\.id))
    }

    private func undo(_ g: Gone) {
        withAnimation(Theme.Motion.quick) {
            companions.update(id) { c in if !c.memories.contains(where: { $0.id == g.memory.id }) { c.memories.insert(g.memory, at: min(g.at, c.memories.count)) } }
            gone = nil
        }
    }

    /// "2027-01-08" and "05-14" as people write them; when it was learned, for the rest.
    private static func day(_ m: Remembered) -> String {
        guard let p = m.day?.split(separator: "-").compactMap({ Int($0) }), p.count >= 2 else {
            return Calendar.current.isDateInToday(m.learned) ? "Today" : m.learned.formatted(.dateTime.day().month(.abbreviated))
        }
        var d = DateComponents()
        d.year = p.count == 3 ? p[0] : 2028; d.month = p[p.count - 2]; d.day = p[p.count - 1]
        return Calendar.current.date(from: d)?.formatted(.dateTime.day().month(.abbreviated)) ?? ""
    }

    private func fillAskBox(_ shown: @escaping () -> Void) {
        ask.configure { a in
            a.modes = [.chat]; a.mode = .chat
            a.placeholder = "Tell \(companions.companion(id)?.name ?? "them") something"
            a.allowsAttachments = false
            a.light = { problem != nil ? .error : CompanionPictures.shared.progress(CompanionPictures.shared.portrait(of: id)).map(LightState.image) ?? .rest }
            a.onSend = {
                guard let m = Remembering.told(ask.text, day: Self.date(in: ask.text)) else { stage.say("Numbers and passwords aren’t kept"); return }
                ask.text = ""
                stage.sent(); stage.takeCursorOut()
                withAnimation(Theme.Motion.pop) { companions.update(id) { $0.memories = Remembering.merge([m], into: $0.memories) } }
                shown()
            }
        }
    }

    /// The day that's in what was typed: "second interview on Friday".
    private static func date(in t: String) -> String? {
        guard let d = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
              let day = d.firstMatch(in: t, range: NSRange(t.startIndex..., in: t))?.date else { return nil }
        let yearly = t.range(of: #"(?i)\b(birthday|anniversary)\b"#, options: .regularExpression) != nil
        guard yearly || day > Calendar.current.startOfDay(for: Date()) else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = yearly ? "MM-dd" : "yyyy-MM-dd"
        return f.string(from: day)
    }

    // MARK: writing first

    private func writes(_ c: Companion) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            HStack(alignment: .firstTextBaseline) {
                title("Writes first")
                Spacer(minLength: Theme.Space.m)
                if c.writes != .never, let next = CompanionLife.shared.next(id) { Text(Self.when(next)).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).monospacedDigit() }
            }
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                Seg(all: CompanionChoices.often, picked: c.writes) { w in withAnimation(Theme.Motion.grow) { companions.update(id) { $0.writes = w } } }
                if c.writes != .never {
                    VStack(alignment: .leading, spacing: Theme.Space.l) {
                        DayLine(hours: companions.binding(id).hours)
                        Pills(title: nil, all: Self.abouts.map(\.0), isOn: { p in Self.abouts.first { $0.0 == p }.map { c.about.contains($0.1) } ?? false }, tap: { p in
                            guard let a = Self.abouts.first(where: { $0.0 == p })?.1 else { return }
                            companions.update(id) { c in if c.about.contains(a) { c.about.remove(a) } else { c.about.insert(a) } }
                        })
                        NotificationsOff()
                    }
                    .transition(.opacity.combined(with: .offset(y: -Theme.Space.m)))
                }
            }
            .padding(RowSpace.side)
            .background(Theme.Palette.card, in: RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))
        }
    }

    private static let abouts: [(String, Companion.About)] = [("Your plans", .plans), ("Their day", .theirDay), ("Good morning", .goodMorning), ("Good night", .goodNight), ("A photo", .photo), ("Something they found", .found)]

    /// "14:10", "Tomorrow 9:20", "Sat 11:00"
    private static func when(_ d: Date) -> String {
        let time = d.formatted(date: .omitted, time: .shortened), cal = Calendar.current
        return cal.isDateInToday(d) ? time : cal.isDateInTomorrow(d) ? "Tomorrow \(time)" : "\(d.formatted(.dateTime.weekday(.abbreviated))) \(time)"
    }

    // MARK: what they're like

    private func personality(_ c: Companion) -> some View {
        let b = companions.binding(id)
        return VStack(alignment: .leading, spacing: Theme.Space.l) {
            title("Personality")
            Pills(title: nil, all: CompanionChoices.traits + c.traits.filter { !CompanionChoices.traits.contains($0) }, isOn: { c.traits.contains($0) },
                  tap: { t in companions.update(id) { CompanionMaking.pick(t, for: .traits, in: &$0) } })
            RowGroup {
                UnfoldRow(id: "companion.life", title: "Life", value: c.work ?? c.city) {
                    inside {
                        VStack(spacing: 0) {
                            FieldRow(title: "Work") { TextField("Work", text: words(b.work)).multilineTextAlignment(.trailing).foregroundStyle(Theme.Palette.text) }
                            FieldRow(title: "City") { TextField("City", text: words(b.city)).multilineTextAlignment(.trailing).foregroundStyle(Theme.Palette.text) }
                            FieldRow(title: "Name", last: true) { TextField("Name", text: b.name).multilineTextAlignment(.trailing).foregroundStyle(Theme.Palette.text) }
                        }
                        AgeRuler(age: c.age) { n in companions.update(id) { $0.setAge(n) } }
                        Pills("You two", CompanionChoices.bonds + (CompanionChoices.bonds.contains(c.bond) ? [] : [c.bond]), one: b.bond)
                        Pills("Into", CompanionChoices.into, many: b.into)
                    }
                }
                UnfoldRow(id: "companion.texts", title: "Texts", value: Self.lengths.first { $0.1 == c.texting.length }?.0) {
                    inside {
                        Pills("Length", Self.lengths.map(\.0), one: pick(b.texting.length, Self.lengths))
                        Pills("Emoji", ["Never", "Sometimes", "Lots"], one: pick(b.texting.emoji, [("Never", .never), ("Sometimes", .seldom), ("Lots", .often)]))
                        Pills("Disagrees", ["Gently", "Openly"], one: pick(b.texting.disagreesOpenly, [("Gently", false), ("Openly", true)]))
                    }
                }
                UnfoldRow(id: "companion.skills", title: "Skills", value: "\(c.skills.count)") {
                    ForEach(CompanionSkill.allCases, id: \.self) { s in
                        Toggle(s.title, isOn: has(s, b.skills)).toggleStyle(InkSwitch()).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                            .padding(.horizontal, RowSpace.side).frame(minHeight: 48)
                    }
                }
            }
        }
    }

    private static let lengths: [(String, Texting.Length)] = [("Short", .short), ("Long", .long), ("In bursts", .bursts)]

    private func inside<V: View>(@ViewBuilder _ content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.s)
    }

    // MARK: photos

    private var photos: [Attachment] { (store.chat(with: id)?.messages ?? []).filter { $0.role == .assistant }.flatMap(\.attachments).filter { $0.kind == .image }.reversed() }

    private func pictures(_ c: Companion) -> some View {
        let all = photos, b = companions.binding(id)
        return VStack(alignment: .leading, spacing: Theme.Space.l) {
            title("Photos")
            if !all.isEmpty {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: Theme.Space.m) {
                        ForEach(all) { a in
                            Button { show = PictureShow(all, first: a.id) } label: {
                                AttachmentThumb(attachment: a, side: 130).frame(width: 104, height: 130).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                    .modifier(GrowsFrom(id: a.id, space: space, radius: 18))
                            }
                            .buttonStyle(.press)
                            .accessibilityLabel(a.displayName)
                        }
                    }
                    .frame(height: 130)
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
                .slidesItself()
            }
            RowGroup {
                UnfoldRow(id: "companion.photos", title: "How they’re taken", value: CompanionPictures.painter(for: c, photos: true).flatMap { p in CompanionPictures.painters(photos: true).first { $0.id == p }?.name }) {
                    inside {
                        PainterPick(id: id, photos: true)
                        PhotoPicks(id: id, title: "Taken as", group: .takenAs, all: CompanionChoices.photoKinds, picks: b.photos.takenAs, many: true)
                        PhotoPicks(id: id, title: "Wears", group: .wearing, all: CompanionChoices.photoClothes, picks: b.photos.wears, many: true)
                        PhotoPicks(id: id, title: "Where", group: .place, all: CompanionChoices.photoPlaces, picks: b.photos.places, many: true)
                        PhotoPicks(id: id, title: "Light", group: .light, all: CompanionChoices.lights, picks: b.photos.light.alone)
                        Pills("Sends them", ["When asked", "Sometimes", "Often"], one: pick(b.photos.sends, [("When asked", .never), ("Sometimes", .seldom), ("Often", .often)]))
                        OwnWords(usual: CompanionPhoto.template, own: b.photos.own)
                    }
                }
            }
        }
    }

    // MARK: just you two

    private func justUs(_ c: Companion) -> some View {
        let b = companions.binding(id), isOn = c.explicit && companions.isAdult
        return RowGroup {
            VStack(alignment: .leading, spacing: 0) {
                Toggle("Explicit", isOn: Binding(get: { isOn }, set: { on in
                    if on, !companions.isAdult { askingAge = true } else { companions.update(id) { $0.explicit = on } }
                }))
                .toggleStyle(InkSwitch()).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).frame(minHeight: RowSpace.height)
                if isOn, let block = c.explicitBlock(adult: true, onPhone: onPhone) {
                    Text(block).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.needsYou).padding(.bottom, Theme.Space.l)
                }
            }
            .padding(.horizontal, RowSpace.side)
            if isOn {
                UnfoldRow(id: "companion.intimacy", title: "Intimacy", value: c.intimacy.scene ?? c.intimacy.pace) {
                    inside {
                        Pills("Pace", Intimacy.paces, one: b.intimacy.pace)
                        Pills("Who leads", Intimacy.leads, one: b.intimacy.lead)
                        Pills("Tone", Intimacy.tones, many: b.intimacy.tone)
                        Pills("Writes", Intimacy.lengths, one: b.intimacy.length)
                        Pills(title: "Scene", all: Intimacy.scenes, isOn: { c.intimacy.scene == $0 }, tap: { s in companions.update(id) { $0.intimacy.scene = $0.intimacy.scene == s ? nil : s } })
                        TextField("Your own scene", text: Binding(get: { c.intimacy.scene.flatMap { Intimacy.scenes.contains($0) ? nil : $0 } ?? "" }, set: { t in companions.update(id) { $0.intimacy.scene = t.isEmpty ? nil : t } }), axis: .vertical).lineLimit(1...5).fieldStyle()
                        TextField("What you like", text: words(b.intimacy.likes), axis: .vertical).lineLimit(1...5).fieldStyle()
                        TextField("Never", text: words(b.intimacy.never), axis: .vertical).lineLimit(1...5).fieldStyle()
                    }
                }
            }
        }
    }

    /// Whether what they answer with runs here or on the user's own computer.
    private var onPhone: Bool {
        let hub = HubServices.shared
        guard let ref = hub.store.chat(with: id)?.model ?? hub.providers.resolvedDefault() else { return true }
        return hub.providers.provider(ref.providerId)?.kind == .onDevice || PCLink.shared.runs(ref)
    }

    // MARK: bindings

    private func pick<T: Equatable>(_ v: Binding<T>, _ all: [(String, T)]) -> Binding<String> {
        Binding(get: { all.first { $0.1 == v.wrappedValue }?.0 ?? "" }, set: { n in if let x = all.first(where: { $0.0 == n }) { v.wrappedValue = x.1 } })
    }

    private func words(_ v: Binding<String?>) -> Binding<String> { Binding(get: { v.wrappedValue ?? "" }, set: { v.wrappedValue = $0.isEmpty ? nil : $0 }) }

    private func has(_ s: CompanionSkill, _ v: Binding<Set<CompanionSkill>>) -> Binding<Bool> {
        Binding(get: { v.wrappedValue.contains(s) }, set: { on in if on { _ = v.wrappedValue.insert(s) } else { _ = v.wrappedValue.remove(s) } })
    }
}

/// Something they know: tap to change it, the cross to have it forgotten.
private struct MemoryRow: View {
    let memory: Remembered
    let day: String
    let change: (String) -> Void
    let forget: () -> Void
    @State private var text = ""
    @FocusState private var typing: Bool

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            TextField("What to remember", text: $text, axis: .vertical)
                .foregroundStyle(Theme.Palette.text).submitLabel(.done).focused($typing)
                .onSubmit { typing = false }
            Text(day).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1).fixedSize()
            Button(action: forget) {
                Image(systemName: "xmark").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.Palette.textSecondary)
                    .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .accessibilityLabel("Forget \(memory.text)")
        }
        .font(Theme.Typography.body)
        .padding(.leading, RowSpace.side).padding(.trailing, Theme.Space.xs)
        .frame(minHeight: RowSpace.height)
        .onChange(of: memory.text, initial: true) { _, t in if !typing { text = t } }
        .onChange(of: text) { _, t in
            // Return in a field of several lines types one: here it means done
            if t.contains("\n") { text = t.replacingOccurrences(of: "\n", with: ""); typing = false }
        }
        .onChange(of: typing) { _, on in
            guard !on else { return }
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { text = memory.text } else if t != memory.text { change(t) }
        }
    }
}

/// Asked once, before explicit talk can be turned on. Only whether it's 18 or more is kept.
struct AgeSheet: View {
    let confirmed: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var born = Date()
    @State private var refused = !CompanionStore.shared.mayAskAge

    var body: some View {
        VStack(spacing: Theme.Space.l) {
            Text("Your date of birth").font(Theme.Typography.title).foregroundStyle(Theme.Palette.text).accessibilityAddTraits(.isHeader)
            DatePicker("Your date of birth", selection: $born, in: ...Date(), displayedComponents: .date).datePickerStyle(.wheel).labelsHidden().disabled(refused)
            if refused { ErrorNotice(text: "18 and over only") }
            Button("Confirm") {
                if CompanionStore.shared.confirm(born: Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: born)) { confirmed(); dismiss() }
                else { withAnimation(Theme.Motion.quick) { refused = true } }
            }
            .buttonStyle(.wideMain)
            .disabled(refused)
        }
        .padding(Theme.Space.page)
        .frame(maxHeight: .infinity)
        .background(Theme.Palette.elevated.ignoresSafeArea())
        .presentationDetents([.height(430)])
        .presentationDragIndicator(.visible)
    }
}
