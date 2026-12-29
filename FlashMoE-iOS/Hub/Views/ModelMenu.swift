/*
 * ModelMenu.swift — the model's name at the top of a chat or an answer, and what opens out of
 * it: the models in use with their speed or price, how much it thinks, how long a chat it
 * holds, and what can be done with the chat. "All models" goes on to the Models page (ModelsPage.swift).
 */

import SwiftUI
import HubKit

/// The name, with a dot in the colour of what the model is doing.
struct ModelName: View {
    @Binding var selection: ModelRef?
    let color: Color
    var actions: () -> [ComposerAction] = { [] }
    /// whether the app picks the model, and why it picked this one (nil: it can't here)
    var auto: Binding<Bool>? = nil
    var why: String? = nil
    /// the whole list
    let onAll: () -> Void
    @Environment(ProviderStore.self) private var providers
    @Environment(\.isSealed) private var isSealed
    @Environment(\.isAfterDark) private var isAfterDark
    @State private var isOpen = false

    var body: some View {
        ModelTitle(label: providers.label(isSealed ? selection : selection ?? providers.resolvedDefault()), color: color, loads: true) { isOpen = true }
            .popover(isPresented: $isOpen) {
                ModelMenu(selection: $selection, actions: actions(), auto: auto, why: why, onAll: onAll)
                    .environment(\.isSealed, isSealed).environment(\.isAfterDark, isAfterDark)
                    .presentationCompactAdaptation(.popover)
            }
    }
}

struct ModelMenu: View {
    @Binding var selection: ModelRef?
    let actions: [ComposerAction]
    var auto: Binding<Bool>? = nil
    var why: String? = nil
    let onAll: () -> Void
    @Environment(ProviderStore.self) private var providers
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isSealed) private var isSealed
    @Environment(\.isAfterDark) private var isAfterDark
    @State private var thinking = Thinking.now
    /// Of the model that answers now, when it has loops.
    @State private var loops = 0
    @State private var height: CGFloat = 300
    private let pc = PCLink.shared

    /// The one that answers now: the phone's stands in for the PC's while that's away.
    private var ticked: ModelRef? {
        let picked = isSealed ? selection : selection ?? providers.resolvedDefault()
        return pc.use ? picked : pc.now(picked)
    }
    private var onPhone: LocalModel? {
        guard let t = ticked, providers.provider(t.providerId)?.kind == .onDevice else { return nil }
        return providers.localModels.first { $0.name == t.model }
    }
    private var count: Int { providers.providers.filter { $0.enabled && !(isSealed && $0.isCloud && !pc.isPC($0.id)) }.reduce(0) { $0 + providers.models(for: $1).count } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let auto { autoRow(auto) }
                ForEach(Array(models.enumerated()), id: \.element) { i, ref in
                    row(ref).modifier(Arrives(after: i))
                }
                PaneRow(title: "All models", symbol: "square.grid.2x2", value: "\(count)", more: true) { leave(onAll) }
                    .modifier(Arrives(after: models.count))
                VStack(spacing: 0) {
                    HStack(spacing: Theme.Space.m) {
                        name("Thinking")
                        Seg(all: Thinking.allCases.map { (value: $0, name: $0.name) }, picked: thinking) { thinking = $0; Thinking.now = $0 }
                    }
                    .frame(minHeight: Theme.Size.choiceRow)
                    if let m = onPhone, m.loops != nil {
                        HStack(spacing: Theme.Space.m) {
                            name("Effort")
                            EffortSlider(model: m, loops: $loops)
                            Text("\(loops)").font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary).rolling(loops)
                        }
                        .frame(minHeight: Theme.Size.choiceRow)
                        .onAppear { loops = m.loops ?? 1 }
                    }
                    if let m = onPhone {
                        HStack(spacing: Theme.Space.m) {
                            name("Context")
                            Spacer(minLength: 0)
                            ContextPicker(model: m) { Text("Context") }.labelsHidden().id("\(m.path) \(loops)")
                        }
                        .frame(minHeight: Theme.Size.paneRow)
                    }
                    ForEach(switches) { a in
                        if case .toggle(let on) = a.kind {
                            Toggle(isOn: on) { name(a.title) }.toggleStyle(InkSwitch()).frame(minHeight: Theme.Size.paneRow)
                        }
                    }
                }
                .padding(.horizontal, Theme.Space.m + 2)
                .modifier(Arrives(after: models.count + 1))
                if !buttons.isEmpty {
                    Hairline().padding(.horizontal, Theme.Space.m).padding(.vertical, Theme.Space.xs)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: min(4, buttons.count)), spacing: 0) {
                        ForEach(buttons) { tile($0) }
                    }
                    .modifier(Arrives(after: models.count + 2))
                }
            }
            .padding(Theme.Space.s + 2)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: 330)
        .frame(idealHeight: height, maxHeight: height)
        .task { if providers.localModels.isEmpty { await providers.refreshLocalModels() } }
    }

    private var models: [ModelRef] {
        var all = WhereItGoes.models(selection ?? providers.resolvedDefault(), providers)
        if let r = pc.ref, pc.use, !all.contains(where: pc.runs) { all.insert(r, at: 0) }
        if isSealed { all.removeAll { !Sealing.may(true, .model(Seal.place(of: $0))) } }
        if isAfterDark { all.removeAll { !DarkDesk.can($0) } }
        return all
    }
    private var switches: [ComposerAction] { actions.filter { if case .toggle = $0.kind { true } else { false } } }
    private var buttons: [ComposerAction] { actions.filter { if case .toggle = $0.kind { false } else { true } } }

    private func name(_ t: String) -> some View {
        Text(t).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).fixedSize()
    }

    /// The app picks for every question, and says why it took the one it did.
    private func autoRow(_ auto: Binding<Bool>) -> some View {
        let on = auto.wrappedValue
        return Button { Feel.tick(); auto.wrappedValue = true; dismiss() } label: {
            HStack(spacing: Theme.Space.m) {
                Image(systemName: "sparkle").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.Palette.textSecondary).frame(width: 7)
                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                    Text("Auto").font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                    if on, let why {
                        Text(why).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Space.m + 2).padding(.vertical, Theme.Space.s)
            .frame(minHeight: Theme.Size.paneRow)
            .background(on ? Theme.Palette.selected : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func row(_ ref: ModelRef) -> some View {
        let on = auto?.wrappedValue != true && ticked.map { $0 == ref || pc.runs($0) && pc.runs(ref) } == true
        let goes = WhereItGoes.answer(ref, mode: .chat, focus: .web, tools: true, providers)
        return Button {
            Feel.tick()
            auto?.wrappedValue = false
            selection = ref
            dismiss()
        } label: {
            HStack(spacing: Theme.Space.m) {
                Circle().fill(goes.leaves && !pc.runs(ref) ? Theme.Palette.cloudDot : Theme.Palette.phoneDot).frame(width: 7, height: 7)
                    .accessibilityLabel(goes.leaves ? providers.provider(ref.providerId)?.name ?? "Cloud" : "On this phone")
                Text(goes.name).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                Spacer(minLength: Theme.Space.s)
                if let d = detail(ref, goes) { Text(d).font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary).fixedSize() }
            }
            .lineLimit(1)
            .padding(.horizontal, Theme.Space.m + 2)
            .frame(minHeight: Theme.Size.paneRow)
            .background(on ? Theme.Palette.selected : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    /// "11 tok/s", "Your PC", "About 2¢".
    private func detail(_ ref: ModelRef, _ goes: WhereItGoes.Choice) -> String? {
        if pc.runs(ref) { return pc.isOn ? "Your PC" : "PC is off" }
        if goes.leaves { return goes.price }
        guard let fit = providers.localModels.first(where: { $0.name == ref.model })?.fit, let t = fit.tokensPerSecond else { return nil }
        return "\(ModelFit.formatSpeed(t)) tok/s"
    }

    @ViewBuilder private func tile(_ a: ComposerAction) -> some View {
        switch a.kind {
        case .button(let run):
            Button { leave(run) } label: { face(a) }.buttonStyle(.press).disabled(a.disabled).opacity(a.disabled ? 0.4 : 1)
        case .share(let text):
            ShareLink(item: text) { face(a) }.buttonStyle(.press)
        case .toggle: EmptyView()
        }
    }

    private func face(_ a: ComposerAction) -> some View {
        VStack(spacing: Theme.Space.s) {
            Image(systemName: a.symbol).font(.system(size: 18)).frame(height: 22)
            Text(a.title).font(Theme.Typography.meta.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
        }
        .foregroundStyle(Theme.Palette.text)
        .frame(maxWidth: .infinity, minHeight: 62)
        .contentShape(Rectangle())
    }

    /// Closed first: what comes next may open a sheet of its own.
    private func leave(_ then: @escaping () -> Void) {
        dismiss()
        Task { try? await Task.sleep(for: .milliseconds(420)); then() }
    }
}
