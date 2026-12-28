/*
 * AddSheet.swift — the one sheet for everything you add: an account, a server, a computer, your
 * PC, a shortcut, old chats. You paste or type one thing, it finds out what that is, and there's
 * one button. What was added can be taken back for a few seconds.
 *
 *   someView.adds($adding) { reload() }
 */

import SwiftUI
import HubKit

enum AddKind: String, Identifiable {
    case account, server, pictures, shortcut, computer, pair, chats
    var id: Self { self }

    var title: String {
        switch self {
        case .account: "Account"
        case .server: "MCP server"
        case .pictures: "Picture server"
        case .shortcut: "Shortcut"
        case .computer: "Computer"
        case .pair: "Pair with your PC"
        case .chats: "Import chats"
        }
    }
}

/// What came in, and how it goes out again.
struct Added {
    let name: String
    /// its row in Settings
    var row: String? = nil
    var words: String? = nil
    let undo: @MainActor () -> Void
}

/// Why something can't be added.
struct CantAdd: LocalizedError {
    let words: String
    /// It answered, and wants a key.
    var wantsKey = false
    init(_ words: String, wantsKey: Bool = false) { self.words = words; self.wantsKey = wantsKey }
    var errorDescription: String? { words }
}

extension View {
    /// The sheet that adds something. `changed`: it's there now, or gone again.
    func adds(_ kind: Binding<AddKind?>, changed: @escaping @MainActor () -> Void = {}) -> some View {
        sheet(item: kind) { AddSheet(kind: $0, changed: changed) }
    }
}

struct AddSheet: View {
    let kind: AddKind
    let changed: @MainActor () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var height: CGFloat = 200

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                HStack {
                    Text(kind.title).font(Theme.Typography.title).foregroundStyle(Theme.Palette.text).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: Theme.Space.m)
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 17)).foregroundStyle(Theme.Palette.text)
                            .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Circle())
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel("Close")
                }
                .padding(.leading, Theme.Space.xs).padding(.trailing, -Theme.Space.s)
                switch kind {
                case .account: AddAccount(done: done)
                case .server: AddServer(done: done)
                case .pictures: AddPictureServer(done: done)
                case .shortcut: AddShortcut(done: done)
                case .computer: AddComputer(done: done)
                case .pair: AddPC { changed(); dismiss() }
                case .chats: AddChats(done: done)
                }
            }
            .padding(Theme.Space.xl)
            .frame(idealWidth: 440, maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in withAnimation(Theme.Motion.page) { height = h } }
        }
        .scrollBounceBehavior(.basedOnSize)
        .ignoresSafeArea(.container, edges: .horizontal)   // the cover's clock column is above the sheet
        .presentationDetents([.height(height)])
        .presentationSizing(.fitted)
    }

    private func done(_ a: Added) {
        let changed = changed
        changed()
        dismiss()
        Feel.done()
        if let r = a.row { SettingsDesk.shared.light(r, after: 0.3) }
        AskStage.shared.say(a.words ?? "\(a.name) added") { a.undo(); changed() }
    }
}

// MARK: - one field that finds out by itself

/// You paste or type; a moment later it's known what that is. `again`: something else that
/// changes what's looked for. `find` throws CantAdd with the words to show.
struct FindsOut<Found, Shown: View>: View {
    let prompt: String
    var keyPrompt = "Key"
    /// the keyboard comes by itself
    var starts = true
    var again: String? = nil
    var onTyping: (String) -> Void = { _ in }
    let find: @MainActor (_ said: String, _ key: String?) async throws -> Found
    let add: @MainActor (Found) -> Void
    @ViewBuilder let shown: (Binding<Found>) -> Shown

    @State private var text = ""
    @State private var key = ""
    @State private var found: Found?
    @State private var wrong: String?
    @State private var isLooking = false
    @State private var wantsKey = false
    /// it was pasted: there's nothing to wait for
    @State private var isPasted = false
    @State private var shakes = 0
    @FocusState private var focus: Box?

    private enum Box { case said, key }
    private struct Look: Hashable { let said, key: String; let again: String? }

    private var said: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            AddBox(isWrong: wrong != nil && !wantsKey, shakes: shakes, isFocused: focus == .said) {
                TextField(prompt, text: $text)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL).submitLabel(.go)
                    .focused($focus, equals: .said)
                    .onSubmit { focus = nil }
            } end: {
                AddEnd(isLooking: isLooking && !wantsKey, isFound: found != nil || wantsKey) { t in
                    isPasted = true
                    withAnimation(Theme.Motion.quick) { text = t }
                    focus = nil
                }
            }
            if wantsKey {
                AddBox(isWrong: wrong != nil, shakes: shakes, isFocused: focus == .key) {
                    SecureField(keyPrompt, text: $key)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.go)
                        .focused($focus, equals: .key)
                } end: {
                    AddEnd(isLooking: isLooking, isFound: found != nil) { isPasted = true; key = $0; focus = nil }
                }
                .transition(TroubleLine.comes)
            }
            if let wrong { ErrorNotice(text: wrong).padding(.horizontal, Theme.Space.s).transition(TroubleLine.comes) }
            if let f = found {
                // while it goes out, it still shows what it was
                shown(Binding(get: { found ?? f }, set: { if found != nil { found = $0 } })).transition(TroubleLine.comes)
                Button("Done") { add(found ?? f) }.buttonStyle(.wideMain).transition(TroubleLine.comes)
            }
        }
        .onAppear { if starts, said.isEmpty { focus = .said } }
        .onChange(of: text) { _, t in
            onTyping(t.trimmingCharacters(in: .whitespacesAndNewlines))
            if wantsKey { withAnimation(Theme.Motion.page) { wantsKey = false; key = "" } }
        }
        .task(id: Look(said: said, key: key.trimmingCharacters(in: .whitespacesAndNewlines), again: again)) { await look() }
    }

    private func look() async {
        let said = said, key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if found != nil || wrong != nil { withAnimation(Theme.Motion.page) { found = nil; wrong = nil } }
        guard said.count > 3, !wantsKey || !key.isEmpty else { isLooking = false; return }
        withAnimation(Theme.Motion.quick) { isLooking = true }
        if isPasted { isPasted = false } else { try? await Task.sleep(for: .seconds(0.9)) }
        guard !Task.isCancelled else { return }
        do {
            let f = try await find(said, key.isEmpty ? nil : key)
            guard !Task.isCancelled else { return }
            focus = nil
            Feel.tick()
            withAnimation(Theme.Motion.page) { found = f; isLooking = false }
        } catch {
            guard !Task.isCancelled else { return }
            if (error as? CantAdd)?.wantsKey == true, !wantsKey {
                withAnimation(Theme.Motion.page) { wantsKey = true; isLooking = false }
                focus = .key
                return
            }
            shakes += 1
            withAnimation(Theme.Motion.page) { wrong = error.localizedDescription; isLooking = false }
        }
    }
}

/// The box of that field: tall, with something at its end. It shakes when it was wrong.
struct AddBox<Field: View, End: View>: View {
    var isWrong = false
    var shakes = 0
    var isFocused = false
    @ViewBuilder let field: Field
    @ViewBuilder let end: End
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous), still = still
        HStack(spacing: Theme.Space.m) {
            field.font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
            end
        }
        .padding(.leading, RowSpace.side).padding(.trailing, Theme.Space.s)
        .frame(minHeight: 56)
        .background(Theme.Palette.surface, in: shape)
        .overlay { shape.strokeBorder(isWrong ? Theme.Palette.danger : isFocused ? Theme.Palette.hairlineStrong : .clear, lineWidth: 1.5) }
        .animation(Theme.Motion.quick, value: isWrong)
        .keyframeAnimator(initialValue: CGFloat(0), trigger: shakes) { v, x in v.offset(x: still ? 0 : x) } keyframes: { _ in
            KeyframeTrack {
                CubicKeyframe(-9, duration: 0.09)
                CubicKeyframe(7, duration: 0.1)
                CubicKeyframe(-4, duration: 0.09)
                CubicKeyframe(0, duration: 0.1)
            }
        }
    }
}

extension AddBox where End == EmptyView {
    init(isFocused: Bool = false, @ViewBuilder field: () -> Field) {
        self.init(isWrong: false, shakes: 0, isFocused: isFocused, field: field) { EmptyView() }
    }
}

/// Paste, then a spinner, then a tick.
struct AddEnd: View {
    let isLooking: Bool
    let isFound: Bool
    let paste: (String) -> Void

    var body: some View {
        ZStack {
            if isLooking {
                ProgressView().frame(width: Theme.Size.iconButton).transition(.opacity)
            } else if isFound {
                AddTick().padding(.trailing, Theme.Space.s).transition(.scale(scale: 0.2).combined(with: .opacity))
            } else {
                PastePill(take: paste).transition(.opacity)
            }
        }
        .frame(minHeight: 40)
        .animation(Theme.Motion.pop, value: isFound)
        .animation(Theme.Motion.quick, value: isLooking)
    }
}

struct AddTick: View {
    var body: some View {
        Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.Palette.onProminent)
            .frame(width: 26, height: 26).background(Theme.Palette.prominent, in: Circle())
            .accessibilityLabel("Found")
    }
}

/// iOS's own Paste button: what's on the clipboard comes without a question.
struct PastePill: View {
    let take: (String) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Control(take: take).fixedSize().id(scheme)   // its colours are set once
    }

    private struct Control: UIViewRepresentable {
        let take: (String) -> Void

        func makeUIView(context: Context) -> UIPasteControl {
            func ink(_ c: Color) -> UIColor { UIColor(cgColor: c.resolve(in: context.environment).cgColor) }
            let look = UIPasteControl.Configuration()
            look.displayMode = .labelOnly
            look.cornerStyle = .capsule
            look.baseForegroundColor = ink(Theme.Palette.onProminent)
            look.baseBackgroundColor = ink(Theme.Palette.prominent)
            let v = UIPasteControl(configuration: look)
            v.target = context.coordinator
            return v
        }

        func updateUIView(_ v: UIPasteControl, context: Context) { context.coordinator.take = take }
        func makeCoordinator() -> Taker { Taker(take) }

        func sizeThatFits(_ p: ProposedViewSize, uiView: UIPasteControl, context: Context) -> CGSize? {
            CGSize(width: max(76, uiView.intrinsicContentSize.width), height: 38)
        }
    }

    final class Taker: UIResponder {
        var take: (String) -> Void
        init(_ take: @escaping (String) -> Void) {
            self.take = take
            super.init()
            pasteConfiguration = UIPasteConfiguration(forAccepting: NSString.self)
        }
        override func paste(itemProviders: [NSItemProvider]) {
            guard let p = itemProviders.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return }
            _ = p.loadObject(ofClass: NSString.self) { [weak self] said, _ in
                guard let said = said as? String else { return }
                DispatchQueue.main.async { self?.take(said.trimmingCharacters(in: .whitespacesAndNewlines)) }
            }
        }
    }
}

// MARK: - what was found

/// The rows under the field.
struct AddCard<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.vertical, Theme.Space.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))
    }
}

/// Its name, and how many there are, counting up.
struct AddHead: View {
    let name: String
    var count: Int? = nil
    var unit = ""
    var value: String? = nil

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            Text(name).font(.body.weight(.semibold)).foregroundStyle(Theme.Palette.text).lineLimit(1)
            Spacer(minLength: Theme.Space.m)
            Group {
                if let count {
                    WhenSeen(value: count, from: 0) { n in Text("\(n) \(unit)\(count == 1 ? "" : "s")").rolling(n) }
                } else if let value { Text(value) }
            }
            .font(Theme.Typography.body).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1)
        }
        .padding(.horizontal, RowSpace.side).frame(minHeight: 48)
        .accessibilityElement(children: .combine)
    }
}

/// Something small that's on or off.
struct AddChip: View {
    let title: String
    let isOn: Bool
    let act: () -> Void

    var body: some View {
        Button { Feel.tick(); withAnimation(Theme.Motion.quick) { act() } } label: {
            Text(title).font(Theme.Typography.line.weight(.medium)).lineLimit(1)
                .foregroundStyle(isOn ? Theme.Palette.onProminent : Theme.Palette.text)
                .padding(.horizontal, Theme.Space.l).frame(height: 38)
                .background(isOn ? Theme.Palette.prominent : Theme.Palette.surfaceStrong, in: Pill())
                .contentShape(Pill())
        }
        .buttonStyle(.press)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Chips on as many lines as they need. A long list unfolds.
struct AddChips: View {
    let all: [String]
    var few = 18
    var name: (String) -> String = { $0 }
    let isOn: (String) -> Bool
    let tap: (String) -> Void
    @State private var isWhole = false

    var body: some View {
        let shown = isWhole || all.count <= few + 2 ? all : Array(all.prefix(few))
        Wrap(gap: Theme.Space.s) {
            ForEach(shown, id: \.self) { x in AddChip(title: name(x), isOn: isOn(x)) { tap(x) } }
            if shown.count < all.count { AddChip(title: "All \(all.count)", isOn: false) { isWhole = true } }
        }
        .padding(.horizontal, RowSpace.side).padding(.top, Theme.Space.xs).padding(.bottom, Theme.Space.m)
    }
}

// MARK: - looking on the network

enum Reach {
    /// Gives up after a while.
    static func within<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { g in
            g.addTask { try await work() }
            g.addTask { try await Task.sleep(for: .seconds(seconds)); throw URLError(.timedOut) }
            defer { g.cancelAll() }
            guard let first = try await g.next() else { throw URLError(.timedOut) }
            return first
        }
    }

    /// The first of these addresses that answers like a model server, in their order.
    static func models(at places: [String], key: String?, name: String) async throws -> ProviderConfig {
        let all = await withTaskGroup(of: (Int, Result<ProviderConfig, Error>).self) { g in
            for (i, place) in places.enumerated() {
                g.addTask {
                    do {
                        let c = try await within(6) {
                            var c = ProviderConfig(kind: .openAICompatible, name: serverName(place, on: name), baseURL: place, needsKey: false)
                            try await ModelLister.refresh(&c, apiKey: key)
                            guard !c.models.isEmpty else { throw CantAdd("There are no models on this server") }
                            return c
                        }
                        return (i, .success(c))
                    } catch { return (i, .failure(error)) }
                }
            }
            var out: [(Int, Result<ProviderConfig, Error>)] = []
            for await r in g { out.append(r) }
            return out.sorted { $0.0 < $1.0 }.map(\.1)
        }
        for case .success(let c) in all { return c }
        for case .failure(let e) in all {
            if isRefusal(e) { throw CantAdd(key == nil ? "It wants a key" : "It doesn't accept this key", wantsKey: key == nil) }
        }
        for case .failure(let e) in all { if let c = e as? CantAdd { throw c } }
        throw CantAdd("No answer from this address")
    }

    static func isRefusal(_ e: Error) -> Bool { [401, 403].contains((e as? ProviderError)?.status) }

    /// "Studio, Ollama", or just "Ollama".
    static func serverName(_ place: String, on computer: String) -> String {
        let kind: String? = switch URL(string: place)?.port { case 1234: "LM Studio"; case 11434: "Ollama"; default: nil }
        let parts = [computer, kind ?? ""].filter { !$0.isEmpty }
        return parts.isEmpty ? URL(string: place)?.host() ?? "Server" : parts.joined(separator: ", ")
    }

    /// What makes pictures there, if anything.
    static func pictures(at base: String, name: String) async -> ImageServer? {
        for (kind, path) in [(ImageServer.Kind.comfy, "/system_stats"), (.webui, "/sdapi/v1/sd-models")] {
            guard let url = URL(string: base + path) else { continue }
            let code = try? await within(5) { try await (URLSession.shared.data(from: url).1 as? HTTPURLResponse)?.statusCode }
            guard code == 200 else { continue }
            return ImageServer(name: [name, kind == .comfy ? "ComfyUI" : "Stable Diffusion"].filter { !$0.isEmpty }.joined(separator: ", "), kind: kind, baseURL: base)
        }
        return nil
    }
}
