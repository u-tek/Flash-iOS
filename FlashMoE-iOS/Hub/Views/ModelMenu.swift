/*
 * ModelMenu.swift — the model's name at the top of a chat, an answer or a talk, and the models that
 * open out of it, by where they run. "All models" goes on to the Models page (ModelsPage.swift), which
 * has the rest about each. What's done with the chat is in ChatMenu.swift.
 */

import SwiftUI
import HubKit

/// Where a model runs and its name, in a glass pill that fills up while the phone loads one.
struct ModelPill: View {
    let ref: ModelRef?
    /// the app picks one for every question
    var isAuto = false
    /// marks a model that takes images (voice mode, where the camera depends on it)
    var images = false
    let action: () -> Void
    @Environment(ProviderStore.self) private var providers

    var body: some View {
        let label = isAuto ? "Auto" : providers.label(ref)
        let place = isAuto ? nil : PCLink.shared.now(ref).map { ModelPlace($0, providers) }
        Button(action: action) {
            HStack(spacing: Theme.Space.s) {
                if isAuto {
                    Image(systemName: "bolt").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.Palette.textSecondary).frame(width: 20)
                } else { place?.mark }
                Text(ModelTitle.short(label)).font(Theme.Typography.line.weight(.medium)).foregroundStyle(Theme.Palette.text)
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: 200)
                if images { ImagesMark() }
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.Palette.textSecondary)
            }
            .padding(.horizontal, Theme.Space.l)
            .frame(minHeight: Theme.Size.iconButton)
            .background { LoadingFill() }
            .glassEffect(.regular.interactive(), in: Pill())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("Model: \(label)")
        .accessibilityValue([place?.name, images ? "Takes images" : nil].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint("Changes the model")
    }
}

/// As much of the pill as has been loaded, or a band going across while that isn't known.
private struct LoadingFill: View {
    private let activity = ModelActivity.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let on = activity.phase == .loading
        GeometryReader { g in
            if on, let share = activity.progress {
                Rectangle().fill(Theme.Palette.selected).frame(width: g.size.width * CGFloat(share))
                    .animation(.smooth(duration: 0.4), value: share)
            } else if on, reduceMotion {
                Rectangle().fill(Theme.Palette.selected.opacity(0.6))
            } else if on { Band(width: g.size.width) }
        }
        .clipShape(Pill())
        .animation(Theme.Motion.page, value: on)
        .allowsHitTesting(false)
    }

    private struct Band: View {
        let width: CGFloat
        @State private var across = false
        var body: some View {
            LinearGradient(colors: [.clear, Theme.Palette.selected, .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: width * 0.7)
                .offset(x: across ? width : -width * 0.7)
                .onAppear { withAnimation(.easeInOut(duration: 1.3).repeatForever(autoreverses: false)) { across = true } }
        }
    }
}

/// The name, and the menu out of it.
struct ModelName: View {
    @Binding var selection: ModelRef?
    /// whether the app picks the model (nil: it can't here)
    var auto: Binding<Bool>? = nil
    /// the chat whose question can go to two models
    var chat: UUID? = nil
    /// the whole list
    let onAll: () -> Void
    @Environment(ProviderStore.self) private var providers
    @Environment(\.isSealed) private var isSealed
    @Environment(\.isAfterDark) private var isAfterDark
    @State private var isOpen = false

    var body: some View {
        ModelPill(ref: isSealed ? selection : selection ?? providers.resolvedDefault(), isAuto: auto?.wrappedValue == true) { isOpen = true }
            .popover(isPresented: $isOpen) {
                ModelMenu(selection: $selection, auto: auto, chat: chat, onAll: onAll)
                    .environment(\.isSealed, isSealed).environment(\.isAfterDark, isAfterDark)
                    .presentationCompactAdaptation(.popover)
            }
    }
}

struct ModelMenu: View {
    @Binding var selection: ModelRef?
    var auto: Binding<Bool>? = nil
    var chat: UUID? = nil
    let onAll: () -> Void
    @Environment(ProviderStore.self) private var providers
    @Environment(ConversationStore.self) private var store
    @Environment(ChatRunner.self) private var runner
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isSealed) private var isSealed
    @Environment(\.isAfterDark) private var isAfterDark
    private let pc = PCLink.shared
    private let stage = AskStage.shared

    var body: some View {
        let all = models
        MenuPane {
            if let auto {
                PickRow(title: "Auto", isOn: auto.wrappedValue) { auto.wrappedValue = true; dismiss() }
                MenuLine()
            }
            group(.phone, "This iPhone", HeatWatch.shared.heat.word, all)
            group(.pc, pc.pc?.name ?? "PC", pc.isOn ? nil : "Off", all)
            group(.cloud, "Cloud", nil, all)
            MenuRow(title: "All models", more: true) { dismiss.andThen(onAll) }
            if let chat, !isAfterDark { compare(chat) }
        }
        .task { if providers.localModels.isEmpty { await providers.refreshLocalModels() } }
    }

    private var models: [ModelRef] {
        var all = WhereItGoes.models(selection ?? providers.resolvedDefault(), providers)
        if let r = pc.ref, pc.use, !all.contains(where: pc.runs) { all.insert(r, at: 0) }
        if isSealed { all.removeAll { !Sealing.may(true, .model(Seal.place(of: $0))) } }
        if isAfterDark { all.removeAll { !DarkDesk.can($0) } }
        return all
    }

    /// The models of one place, with a line under them.
    @ViewBuilder private func group(_ place: ModelPlace, _ name: String, _ state: String?, _ all: [ModelRef]) -> some View {
        let here = all.filter { ModelPlace($0, providers) == place }
        if !here.isEmpty {
            HStack(spacing: Theme.Space.s) {
                place.mark
                Text(name)
                Spacer(minLength: Theme.Space.s)
                if let state {
                    if place == .phone { Image(systemName: "thermometer.medium") }
                    Text(state)
                }
            }
            .font(Theme.Typography.meta.weight(.medium)).foregroundStyle(Theme.Palette.textSecondary)
            .lineLimit(1)
            .padding(.horizontal, MenuRow.side).padding(.vertical, Theme.Space.xs)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(name)
            .accessibilityValue(state ?? "")
            .accessibilityAddTraits(.isHeader)
            ForEach(here, id: \.self) { row($0, isCloud: place == .cloud) }
            MenuLine()
        }
    }

    private func row(_ ref: ModelRef, isCloud: Bool) -> some View {
        let goes = WhereItGoes.answer(ref, mode: .chat, focus: .web, tools: true, providers)
        return PickRow(title: goes.name, detail: isCloud ? goes.price?.lowercased() : nil, isOn: isTicked(ref)) {
            auto?.wrappedValue = false
            selection = ref
            dismiss()
        }
    }

    /// The one that answers now: the phone's stands in for the PC's while that's away.
    private func isTicked(_ ref: ModelRef) -> Bool {
        let picked = isSealed ? selection : selection ?? providers.resolvedDefault()
        guard auto?.wrappedValue != true, let now = pc.use ? picked : pc.now(picked) else { return false }
        return now == ref || pc.runs(now) && pc.runs(ref)
    }

    private func compare(_ chat: UUID) -> some View {
        let isOff = runner.isRunning || store.conversation(chat)?.messages.isEmpty != false && stage.model(for: .chat(chat)).isEmpty
        return MenuRow(title: "Compare models", more: true) { dismiss.andThen { stage.takeCursorOut(); router.push(.compare(chat)) } }
            .disabled(isOff).opacity(isOff ? 0.4 : 1)
    }
}

/// The top bar of a chat and of an answer: the model's name on the left and "…" on the right, both over the
/// words and not over what stands beside them.
struct ModelBar<Name: View, More: View>: ToolbarContent {
    /// how much of the page's width that takes
    let column: CGFloat
    @ViewBuilder let name: () -> Name
    /// told whether it's in the bar's own glass
    @ViewBuilder let more: (Bool) -> More

    var body: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            HStack(spacing: Theme.Space.m) {
                name()
                if column > 0 {
                    Spacer(minLength: 0)
                    more(false).glassEffect(.regular.interactive(), in: Circle())
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, column)
        }
        .sharedBackgroundVisibility(.hidden)   // the pill has its own glass
        if column == 0 { ToolbarItem(placement: .topBarTrailing) { more(true) } }
    }
}
