/*
 * StartView.swift — the first launch. Light gets in at the bottom edge (through the fold on
 * the unfolded Duo), fills the screen and settles; then a colour, a model and your things.
 * At the end the white button becomes the ask box's round button on Home, which has been
 * under this all along. Shown over the root by FirstLaunch.
 *
 * The places and sizes are in `Plan`, the opening's timing in `play()`.
 */

import SwiftUI
import UniformTypeIdentifiers
import HubKit

struct StartView: View {
    enum Step: Int { case opening, colour, model, bring, home }

    /// How far the light reaches.
    private enum Reach { case none, full, tall, low }

    @Environment(ProviderStore.self) private var providers
    @Environment(ConversationStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = FirstLaunch.shared
    @State private var stage = AskStage.shared
    @State private var look = Appearance.shared

    @State private var step = StartView.firstStep
    // the opening
    @State private var opening: Task<Void, Never>?
    @State private var reach = Reach.none
    @State private var lit = false
    @State private var edgeLength: CGFloat = 0.02
    @State private var edgeOn = false
    @State private var iconIn = false
    @State private var buttonIn = false
    // the end
    @State private var veil = 1.0
    @State private var boxOut = false
    // the model
    @State private var picked: String?
    @State private var busy = false
    @State private var problem: String?
    @State private var free: UInt64 = .max
    // your things
    @State private var choosingFile = false
    @State private var addingKey = false
    @State private var importing: String?
    @State private var brought: [String: Int] = UIDemo.isOn ? ["ChatGPT": 214] : [:]

    private var wide: Bool { sizeClass == .regular }

    var body: some View {
        GeometryReader { g in
            let p = Plan(size: g.size, insets: g.safeAreaInsets, origin: g.frame(in: .global).origin, wide: wide)
            ZStack(alignment: .topLeading) {
                backdrop(p)
                icon(p)
                pane(.colour, p, "Pick a", "colour.") { GlowSwatches(big: wide) }
                pane(.model, p, "Pick a", "model.") { models }
                pane(.bring, p, "Bring your", "things.") { things }
                box(p)
                mainButton(p)
                backButton(p)
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
        }
        .ignoresSafeArea(.keyboard)
        .modifier(UnfoldedScale(on: wide))
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .environment(\.colorScheme, .dark)
        .accessibilityAction(.escape) { back() }
        .onAppear { opening = Task { await play() } }
        .onDisappear { opening?.cancel() }
        .task {
            await providers.refreshLocalModels()
            free = DeviceProfile.current.freeDiskBytes
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.zip, .json]) { r in
            switch r {
            case .success(let url): Task { await importChats(url) }
            case .failure(let e): problem = e.localizedDescription
            }
        }
        .sheet(isPresented: $addingKey) {
            NavigationStack {
                AddProviderView().toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Close") { addingKey = false } }
                }
            }
        }
    }

    // MARK: - the light

    private func backdrop(_ p: Plan) -> some View {
        ZStack(alignment: wide ? .center : .bottom) {
            Theme.Palette.background
                .contentShape(Rectangle())
                .onTapGesture { skip() }
                .gesture(DragGesture(minimumDistance: 24).onEnded { g in
                    if g.translation.width > 70, abs(g.translation.height) < 80 { back() }
                })
            AskLight(state: .rest, rest: look.glowColour.glow)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .scaleEffect(scale, anchor: .bottom)
                .opacity(lit ? 1 : 0)
                .clipShape(Fold(open: wide && reach == .none ? 0 : 1))
                .allowsHitTesting(false)
            LinearGradient(colors: [.clear, .white, .clear], startPoint: wide ? .top : .leading, endPoint: wide ? .bottom : .trailing)
                .frame(width: wide ? 2 : nil, height: wide ? nil : 3)
                .scaleEffect(x: wide ? 1 : edgeLength, y: wide ? edgeLength : 1)
                .opacity(edgeOn ? 1 : 0)
                .allowsHitTesting(false)
        }
        .ignoresSafeArea()
        .opacity(veil)
        .accessibilityHidden(true)
    }

    private var scale: CGSize {
        switch reach {
        case .none: return wide ? CGSize(width: 1.3, height: 4.6) : CGSize(width: 1, height: 0.02)
        case .full: return wide ? CGSize(width: 1.3, height: 4.6) : CGSize(width: 1.35, height: 5.2)
        case .tall: return CGSize(width: 1.04, height: wide ? 1.6 : 1.75)
        case .low: return CGSize(width: 1, height: 0.86)
        }
    }

    /// The opening, about four seconds. A tap skips it.
    private func play() async {
        guard step == .opening, !reduceMotion else { settle(); return }
        func wait(_ s: Double) async -> Bool {
            try? await Task.sleep(for: .seconds(s))
            return !Task.isCancelled
        }
        withAnimation(.easeOut(duration: 0.42)) { edgeOn = true }
        withAnimation(.timingCurve(0.3, 0, 0.3, 1, duration: 1.14)) { edgeLength = 1 }
        guard await wait(0.68) else { return }
        withAnimation(.easeOut(duration: 0.5)) { lit = true }
        withAnimation(.timingCurve(0.4, 0, 0.2, 1, duration: 1.56)) { reach = .full }
        guard await wait(0.46) else { return }
        withAnimation(.easeOut(duration: 0.76)) { edgeOn = false }
        guard await wait(0.76) else { return }
        withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 1.1)) { iconIn = true }
        Feel.done()
        guard await wait(0.34) else { return }
        withAnimation(.timingCurve(0.5, 0, 0.15, 1, duration: 1.76)) { reach = .tall }
        guard await wait(0.46) else { return }
        withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.7)) { buttonIn = true }
    }

    /// Everything where the opening leaves it.
    private func settle() {
        edgeOn = false
        lit = true; iconIn = true; buttonIn = true
        reach = step.rawValue <= Step.colour.rawValue ? .tall : .low
    }

    private func skip() {
        guard step == .opening, !buttonIn else { return }
        opening?.cancel()
        withAnimation(.easeOut(duration: 0.45)) { settle() }
    }

    // MARK: - steps

    private func go(_ s: Step) {
        opening?.cancel()
        problem = nil
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : Theme.Motion.page) { step = s }
        withAnimation(reduceMotion ? nil : .timingCurve(0.3, 0.7, 0.2, 1, duration: 0.9)) { settle() }
    }

    private func back() {
        guard !busy, step != .home, let s = Step(rawValue: step.rawValue - 1) else { return }
        go(s)
    }

    private func next() {
        switch step {
        case .opening: go(.colour)
        case .colour:
            AppIcon.match(look.glowColour)
            go(.model)
        case .model: Task { await getModel() }
        case .bring: leave()
        case .home: break
        }
    }

    private var label: String {
        switch step {
        case .opening: return "Start"
        case .colour: return "Next"
        case .model:
            guard let o = option else { return "Next" }
            switch o.source {
            case .suggested, .pack: return "Download, \(o.size)"
            case .ready: return "Use this"
            case .later: return "Next"
            }
        case .bring, .home: return brought.isEmpty && !hasKey ? "Not now" : "Continue"
        }
    }

    /// The button flies to the ask box's round one, the box opens out of it, and this goes.
    private func leave() {
        start.seen()
        guard !reduceMotion else {
            withAnimation(.easeOut(duration: 0.25)) { start.phase = .done }
            return
        }
        stage.opening = true
        start.phase = .leaving
        withAnimation(Self.flight) { step = .home }
        withAnimation(Self.flight.delay(0.08)) { boxOut = true }
        withAnimation(.easeInOut(duration: 0.5).delay(0.08)) { veil = 0 }
        Task {
            try? await Task.sleep(for: .seconds(0.55))
            withAnimation(.easeOut(duration: 0.22)) { stage.opening = false }
            try? await Task.sleep(for: .seconds(0.24))
            withAnimation(.easeOut(duration: 0.15)) { start.phase = .done }
        }
    }

    private static let flight = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.62)

    // MARK: - pieces

    private func icon(_ p: Plan) -> some View {
        let here = step.rawValue <= Step.colour.rawValue
        return AppIconArt(glow: look.glowColour.glow, side: p.icon)
            .shadow(color: .black.opacity(0.45), radius: 30, y: 24)
            .scaleEffect(iconIn ? 1 : 0.94)
            .opacity(iconIn && here ? 1 : 0)
            .position(p.iconCentre(titled: step != .opening))
            .offset(x: here ? 0 : -26, y: iconIn ? 0 : 18)
            .allowsHitTesting(false)
    }

    /// A step: its few words and its choices, one under the other, or on either side of the
    /// fold.
    private func pane<C: View>(_ s: Step, _ p: Plan, _ a: String, _ b: String, @ViewBuilder _ choices: () -> C) -> some View {
        let title = Text(wide ? "\(a)\n\(b)" : "\(a) \(b)")
            .font(Theme.Typography.statement(wide ? 50 : 34)).tracking(wide ? -2 : -1.36)
            .foregroundStyle(Theme.Palette.text)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
        return ZStack(alignment: .bottomLeading) {
            Color.clear
            if wide {
                title.padding(.leading, p.margin).padding(.bottom, 48 - p.insets.bottom)
                choices().frame(width: p.button.width)
                    .padding(.leading, p.button.minX).padding(.bottom, p.aboveButton)
            } else {
                VStack(alignment: .leading, spacing: s == .colour ? 24 : 18) {
                    title
                    choices()
                }
                .padding(.horizontal, p.margin).padding(.bottom, p.aboveButton)
            }
        }
        .modifier(InTurn(at: s.rawValue, now: step.rawValue, still: reduceMotion))
    }

    private func mainButton(_ p: Plan) -> some View {
        let home = step == .home
        let r = home ? p.local(stage.goFrame) ?? p.button : p.button
        return Button(action: next) {
            ZStack {
                Text(label).font(.body.weight(.semibold)).monospacedDigit().lineLimit(1).fixedSize()
                    .contentTransition(.opacity)
                    .opacity(home || busy ? 0 : 1)
                if busy { ProgressView().tint(Theme.Palette.onProminent) }
                Image(systemName: "waveform").font(.system(size: 19, weight: .semibold)).opacity(home ? 1 : 0)
            }
            .foregroundStyle(Theme.Palette.onProminent)
            .frame(width: r.width, height: r.height)
            .background(Theme.Palette.prominent, in: Capsule())
            .clipShape(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.press)
        .position(x: r.midX, y: r.midY)
        .offset(y: buttonIn ? 0 : 14)
        .opacity(buttonIn ? 1 : 0)
        .allowsHitTesting(buttonIn && !busy && !home)
        .accessibilityLabel(busy ? "Getting the model" : label)
        .accessibilityHidden(!buttonIn || home)
    }

    /// Home's ask box, opening out of the button until the real one takes over.
    private func box(_ p: Plan) -> some View {
        let r = p.local(boxOut ? stage.boxFrame : stage.goFrame) ?? p.button
        return RoundedRectangle(cornerRadius: Theme.Radius.askBox, style: .continuous)
            .fill(Theme.Palette.surfaceStrong)
            .frame(width: r.width, height: r.height)
            .position(x: r.midX, y: r.midY)
            .opacity(step == .home && stage.opening ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func backButton(_ p: Plan) -> some View {
        let on = step != .opening && step != .home
        return Button { back() } label: {
            Image(systemName: "chevron.backward").font(.system(size: 18, weight: .medium))
                .foregroundStyle(Theme.Palette.text)
                .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                .glassEffect(.regular.interactive(), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .position(p.back)
        .opacity(on ? 1 : 0)
        .allowsHitTesting(on)
        .accessibilityLabel("Back")
        .accessibilityHidden(!on)
    }

    // MARK: - a model

    private struct Option: Identifiable {
        enum Source {
            case suggested(SuggestedModel), pack(CatalogEntry), ready(ModelRef), later
        }
        let id: String
        let name: String
        var bytes: UInt64 = 0
        let source: Source

        /// "3 GB"
        var size: String { gigabytes(bytes) }
        var ref: ModelRef? { if case .ready(let r) = source { return r }; return nil }
    }

    /// One quick model, the big one, Apple's own, and the one in use if it's another.
    private var options: [Option] {
        let here = UIDemo.isOn ? [] : providers.localModels
        var out: [Option] = []
        if let s = SuggestedModels.all.first {
            if let m = here.first(where: { $0.repo == s.repo }) {
                out.append(Option(id: s.id, name: s.title, source: .ready(ModelRef(providerId: ProviderStore.onDeviceId, model: m.name))))
            } else {
                out.append(Option(id: s.id, name: s.title, bytes: s.weightBytes, source: .suggested(s)))
            }
        }
        if let e = ModelCatalog.models.first(where: { $0.repoId == ModelCatalog.qwen4RepoId }),
           UIDemo.isOn || ProcessInfo.processInfo.physicalMemory > 7_000_000_000 {
            if let m = here.first(where: { $0.key == e.id }) {
                out.append(Option(id: e.id, name: "Qwen4 35B", source: .ready(ModelRef(providerId: ProviderStore.onDeviceId, model: m.name))))
            } else {
                out.append(Option(id: e.id, name: "Qwen4 35B", bytes: e.totalSizeBytes, source: .pack(e)))
            }
        }
        if let a = providers.appleModel, UIDemo.isOn || AppleIntelligence.unavailableReason == nil {
            out.append(Option(id: "apple", name: "Apple Intelligence", source: .ready(a)))
        }
        if !UIDemo.isOn, let now = providers.resolvedDefault(), !out.contains(where: { $0.ref == now }) {
            out.insert(Option(id: "now", name: ModelTitle.short(providers.label(now)), source: .ready(now)), at: 0)
        }
        if !out.contains(where: { $0.ref != nil }) { out.append(Option(id: "later", name: "Later", source: .later)) }
        return out
    }

    private var option: Option? {
        let all = options
        if let picked, let o = all.first(where: { $0.id == picked }) { return o }
        let now = UIDemo.isOn ? nil : providers.resolvedDefault()
        return all.first { $0.ref != nil && $0.ref == now } ?? all.first { fits($0) }
    }

    private func fits(_ o: Option) -> Bool { o.bytes < free }

    private var models: some View {
        let chosen = option?.id
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(options) { o in
                Button { picked = o.id; problem = nil } label: {
                    StartRow(name: o.name) {
                        Image(systemName: o.id == chosen ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 23, weight: .light))
                            .foregroundStyle(o.id == chosen ? Theme.Palette.text : Theme.Palette.textTertiary)
                    } trailing: {
                        if o.bytes > 0 {
                            Text(fits(o) ? o.size : "\(o.size), \(gigabytes(free)) free")
                                .font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
                        }
                    }
                }
                .buttonStyle(.press)
                .disabled(!fits(o) || busy)
                .accessibilityAddTraits(o.id == chosen ? .isSelected : [])
            }
            if step == .model, let problem { ErrorNotice(text: problem).padding(.top, Theme.Space.m) }
        }
        .sensoryFeedback(.selection, trigger: chosen)
    }

    private func getModel() async {
        guard let o = option else { go(.bring); return }
        switch o.source {
        case .later: go(.bring)
        case .ready(let ref):
            providers.defaultModel = ref
            go(.bring)
        case .pack(let e): download(e)
        case .suggested(let s):
            busy = true
            defer { busy = false }
            do {
                let found = try await HuggingFace.options(s.repo)
                guard let v = found.variants.first(where: { $0.entry.engine == s.runtime }) ?? found.variants.first else {
                    problem = found.problem ?? "Couldn’t find \(s.title)"
                    return
                }
                CustomModels.add(v.entry)
                download(v.entry)
            } catch { problem = error.localizedDescription }
        }
    }

    /// Starts the download and goes on; Home shows how far it is.
    private func download(_ e: CatalogEntry) {
        let d = DownloadManager.shared
        d.startDownload(entry: e)
        if let why = d.error { problem = why; return }
        providers.defaultModel = ModelRef(providerId: ProviderStore.onDeviceId, model: ModelArrival.localName(e))
        ModelArrival.shared.look(providers)
        go(.bring)
    }

    // MARK: - your things

    private var hasKey: Bool { !UIDemo.isOn && !providers.cloudProviders.isEmpty }

    private var things: some View {
        VStack(alignment: .leading, spacing: 0) {
            chats("ChatGPT", from: "https://chatgpt.com/#settings/DataControls")
            chats("Claude", from: "https://claude.ai/settings/data-privacy-controls")
            Button { addingKey = true } label: {
                StartRow(name: "API key") { EmptyView() } trailing: { Tag(todo: "Add", done: hasKey ? "Added" : nil) }
            }
            .buttonStyle(.press)
            if step == .bring, let problem { ErrorNotice(text: problem).padding(.top, Theme.Space.m) }
        }
    }

    /// Chats come from the file each service sends on request.
    private func chats(_ who: String, from page: String) -> some View {
        Menu {
            Button("Choose the file", systemImage: "folder") { importing = who; choosingFile = true }
            if let url = URL(string: page) { Link(destination: url) { Label("Get it from \(who)", systemImage: "arrow.up.right") } }
        } label: {
            StartRow(name: "\(who) chats") { EmptyView() } trailing: {
                if importing == who, busy { ProgressView().frame(height: 36) }
                else { Tag(todo: "Import", done: brought[who].map { $0 == 1 ? "1 chat" : "\($0) chats" }) }
            }
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    private func importChats(_ url: URL) async {
        busy = true
        problem = nil
        defer { busy = false }
        do {
            let o = try await ChatImport.run(url, into: store)
            guard o.added + o.skipped > 0 else { problem = "No chats in that file"; return }
            withAnimation(Theme.Motion.quick) { brought[o.source, default: 0] += o.added + o.skipped }
        } catch { problem = error.localizedDescription }
    }

    // MARK: -

    /// Screenshot mode can open on a later step.
    private static var firstStep: Step {
        switch UIDemo.scene {
        case "start-colour": return .colour
        case "start-model": return .model
        case "start-bring": return .bring
        default: return .opening
        }
    }
}

private func gigabytes(_ b: UInt64) -> String { "\(Int((Double(b) / 1e9).rounded())) GB" }

/// Where things are, in the view's own coordinates (inside the safe area).
@MainActor private struct Plan {
    let size: CGSize
    let insets: EdgeInsets
    let origin: CGPoint
    let wide: Bool

    /// the Duo folded: the clock and the buttons are in a column on the right
    private var cover: Bool { insets.trailing > 40 && size.height > size.width }
    private var screenHeight: CGFloat { size.height + insets.top + insets.bottom }

    var margin: CGFloat { wide ? 56 : Theme.Space.page }

    /// The white button: level with Home's ask box, or on the right of the fold.
    var button: CGRect {
        let h: CGFloat = wide ? 58 : 54
        let y = size.height - AskBar.gap(under: insets.bottom) - (wide ? 18 : 0) - h
        guard wide else { return CGRect(x: Theme.Space.askBox, y: y, width: size.width - Theme.Space.askBox * 2, height: h) }
        let x = size.width / 2 + 40
        return CGRect(x: x, y: y, width: size.width - x - margin, height: h)
    }

    /// bottom padding that clears it
    var aboveButton: CGFloat { size.height - button.minY + 28 }

    var icon: CGFloat { wide ? 188 : cover ? 128 : 148 }

    /// The icon: high in the middle, or bottom left, where it makes room for the words.
    func iconCentre(titled: Bool) -> CGPoint {
        if wide {
            return CGPoint(x: margin + icon / 2, y: size.height + insets.bottom - 48 - icon / 2 - (titled ? 148 : 0))
        }
        return CGPoint(x: size.width / 2, y: screenHeight * (cover ? 0.165 : 0.27) - insets.top + icon / 2)
    }

    /// Where every other page has its back button.
    var back: CGPoint {
        if cover { return CGPoint(x: size.width + insets.trailing / 2 - 7, y: 200 - insets.top) }
        return CGPoint(x: Theme.Space.xl + Theme.Size.iconButton / 2, y: (wide ? 26 : 0) + Theme.Size.iconButton / 2)
    }

    func local(_ global: CGRect) -> CGRect? {
        global.isNull || global.isEmpty ? nil : global.offsetBy(dx: -origin.x, dy: -origin.y)
    }
}

/// A step comes in from the right and leaves to the left.
private struct InTurn: ViewModifier {
    let at: Int
    let now: Int
    let still: Bool

    func body(content: Content) -> some View {
        content
            .offset(x: at == now || still ? 0 : at > now ? 26 : -26)
            .opacity(at == now ? 1 : 0)
            .allowsHitTesting(at == now)
            .accessibilityHidden(at != now)
    }
}

/// The light coming through the fold: a slit in the middle that opens to both sides.
private struct Fold: Shape {
    var open: CGFloat
    var animatableData: CGFloat { get { open } set { open = newValue } }
    func path(in r: CGRect) -> Path {
        let w = r.width * open
        return Path(CGRect(x: r.midX - w / 2, y: r.minY, width: w, height: r.height))
    }
}

/// A choice: a name between a hairline above and something at either end.
private struct StartRow<Leading: View, Trailing: View>: View {
    let name: String
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        HStack(spacing: Theme.Space.l) {
            leading
            Text(name).font(.body.weight(.semibold)).foregroundStyle(Theme.Palette.text).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: Theme.Space.m)
            trailing.layoutPriority(1)
        }
        .frame(minHeight: sizeClass == .regular ? 78 : 64)
        .overlay(alignment: .top) { Hairline() }
        .contentShape(Rectangle())
    }
}

/// The word at the end of a row: something to do, or done.
private struct Tag: View {
    let todo: String
    let done: String?

    var body: some View {
        if let done {
            Label(done, systemImage: "checkmark").font(Theme.Typography.line.weight(.medium)).monospacedDigit()
                .foregroundStyle(Theme.Palette.fitGood).frame(minHeight: 36)
        } else {
            Text(todo).font(Theme.Typography.line.weight(.medium)).foregroundStyle(Theme.Palette.text)
                .padding(.horizontal, Theme.Space.xl).frame(minHeight: 36)
                .background(Theme.Palette.selected, in: Capsule())
        }
    }
}
