/*
 * CompanionAboutView.swift — who they are, what they remember about you, their photos, and
 * everything about them that can be changed.
 */

import SwiftUI
import HubKit

struct CompanionAboutView: View {
    let id: UUID
    @Environment(ConversationStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(\.isCover) private var cover
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var companions = CompanionStore.shared
    @State private var show: PictureShow?
    @Namespace private var space
    @State private var askingAge = false
    @State private var deleting = false

    var body: some View {
        ScrollView {
            if let c = companions.companion(id) {
                VStack(alignment: .leading, spacing: Theme.Space.xxl) {
                    hero(c)
                    if !c.memories.isEmpty { remembers(c) }
                    let all = photos
                    if !all.isEmpty { strip(all) }
                    rows(c)
                }
                .padding(.horizontal, sizeClass == .regular ? Theme.Space.xxxl : Theme.Space.page).padding(.vertical, Theme.Space.m)
                .readableWidth()
            }
        }
        .softTop()
        .screenBackground()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .pictureViewer($show, from: space)
        .sheet(isPresented: $askingAge) { AgeSheet { companions.update(id) { $0.explicit = true } } }
        .confirmationDialog("Delete \(companions.companion(id)?.name ?? "")?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { router.open(.companions); companions.remove(id) }
        } message: { Text("Your chat, their photos and what they remember go too.") }
        .onAppear { if UIDemo.scene == "companion-age" { askingAge = true } }
    }

    private func hero(_ c: Companion) -> some View {
        CompanionFace(companion: c, side: 360)
            .frame(height: cover || sizeClass == .regular ? 250 : 300).frame(maxWidth: .infinity)
            .pictureFade()
            .overlay(alignment: .bottom) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
                    Text(c.name).foregroundStyle(.white)
                    Text("\(c.age)").foregroundStyle(.white.opacity(0.7))
                    Spacer(minLength: 0)
                    Button { router.push(.companionPortrait(id)) } label: { Text("Portrait").overPicture() }.buttonStyle(.press)
                }
                .font(.system(size: 26, weight: .semibold)).lineLimit(1)
                .padding(Theme.Space.xl)
            }
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private func remembers(_ c: Companion) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text("Remembers").font(Theme.Typography.heading).foregroundStyle(Theme.Palette.textSecondary).accessibilityAddTraits(.isHeader)
            ForEach(c.memories.sorted { $0.learned > $1.learned }) { m in
                HStack(spacing: Theme.Space.m) {
                    Text(m.text).foregroundStyle(Theme.Palette.text).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    if let d = Self.day(m) { Text(d).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary) }
                    Button { withAnimation(Theme.Motion.quick) { companions.update(id) { $0.memories.removeAll { $0.id == m.id } } } } label: {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.Palette.textSecondary)
                            .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel("Forget \(m.text)")
                }
                .font(Theme.Typography.body)
                .padding(.trailing, -Theme.Space.l)
            }
        }
    }

    /// "2027-01-08" and "05-14" as people write them.
    private static func day(_ m: Remembered) -> String? {
        guard let p = m.day?.split(separator: "-").compactMap({ Int($0) }), p.count >= 2 else { return nil }
        var d = DateComponents()
        d.year = p.count == 3 ? p[0] : 2028; d.month = p[p.count - 2]; d.day = p[p.count - 1]
        return Calendar.current.date(from: d)?.formatted(.dateTime.day().month(.abbreviated))
    }

    private var photos: [Attachment] { (store.chat(with: id)?.messages ?? []).filter { $0.role == .assistant }.flatMap(\.attachments).filter { $0.kind == .image }.reversed() }

    private func strip(_ all: [Attachment]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Text("Photos").font(Theme.Typography.heading).foregroundStyle(Theme.Palette.textSecondary).accessibilityAddTraits(.isHeader)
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
        }
    }

    /// "14:10", "tomorrow 9:20", "Sat 11:00"
    private static func when(_ d: Date) -> String {
        let time = d.formatted(date: .omitted, time: .shortened), cal = Calendar.current
        return cal.isDateInToday(d) ? time : cal.isDateInTomorrow(d) ? "tomorrow \(time)" : "\(d.formatted(.dateTime.weekday(.abbreviated))) \(time)"
    }

    private func rows(_ c: Companion) -> some View {
        let next = CompanionLife.shared.next(id)
        let writes = [HowOften.never: "Never", .seldom: "Now and then", .daily: "Daily", .often: "Often"][c.writes] ?? ""
        return VStack(spacing: 0) {
            row("Personality", c.traits.prefix(2).joined(separator: ", "), .like)
            row("Life", c.work ?? c.city, .life)
            row("Photos", nil, .photos)
            row("Skills", "\(c.skills.count)", .skills)
            row("Writes first", [writes, next.map { Self.when($0) }].compactMap { $0 }.joined(separator: " · "), .first)
            if c.textsFirst, c.writes != .never { NotificationsOff() }
            row("Prompts", nil, .prompts)
            row("Voice", VoiceMenu.name(c.voice), .who)
            Hairline()
            Toggle("Explicit", isOn: Binding(get: { c.explicit && companions.isAdult }, set: { on in
                if on, !companions.isAdult { askingAge = true } else { companions.update(id) { $0.explicit = on } }
            }))
            .toggleStyle(InkSwitch()).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).frame(minHeight: 54)
            if c.explicit, companions.isAdult, let block = c.explicitBlock(adult: true, onPhone: onPhone) {
                Text(block).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.needsYou).frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, Theme.Space.l)
            }
            if c.explicit, companions.isAdult { row("Intimacy", c.intimacy.scene ?? c.intimacy.pace, .intimate) }
            Hairline()
            Button { deleting = true } label: {
                Text("Delete \(c.name)").font(Theme.Typography.body).foregroundStyle(Theme.Palette.danger)
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.press)
        }
    }

    /// Whether what they answer with runs here or on the user's own computer.
    private var onPhone: Bool {
        let hub = HubServices.shared
        guard let ref = hub.store.chat(with: id)?.model ?? hub.providers.resolvedDefault() else { return true }
        return hub.providers.provider(ref.providerId)?.kind == .onDevice || PCLink.shared.runs(ref)
    }

    private func row(_ title: String, _ value: String?, _ step: CompanionStep) -> some View {
        Button { router.push(.companionSetup(id, step: step.rawValue)) } label: { PageRow(title: title, value: value, more: true) }.buttonStyle(.press)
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
