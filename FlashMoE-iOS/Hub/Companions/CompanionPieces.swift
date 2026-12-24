/*
 * CompanionPieces.swift — what the companion pages share: their face, pills and swatches to
 * pick from, rows, and the line that gets the picture model.
 */

import SwiftUI
import UserNotifications
import HubKit

/// Their portrait, filling whatever it's given; a letter until there is one.
struct CompanionFace: View {
    let companion: Companion
    var file: String? = nil
    /// About how large it's shown.
    let side: CGFloat
    @State private var image: UIImage?

    private var name: String? { file ?? companion.face }

    var body: some View {
        Theme.Palette.surface
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
                else if name == nil, let l = companion.name.first {
                    Text(String(l)).font(.system(size: side * 0.36, weight: .light)).foregroundStyle(Theme.Palette.textSecondary)
                }
            }
            .task(id: name) {
                guard let name else { image = nil; return }
                let path = CompanionStore.file(face: name).path, px = side * 3
                image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                    guard let full = UIImage(contentsOfFile: path) else { return nil }
                    let k = px / max(1, min(full.size.width, full.size.height))
                    return k >= 1 ? full : full.preparingThumbnail(of: CGSize(width: full.size.width * k, height: full.size.height * k))
                }.value
            }
            .accessibilityHidden(true)
    }
}

/// Puts its views side by side and starts a new line when one is full.
struct Wrap: Layout {
    var gap: CGFloat = Theme.Space.s + 2

    private func places(_ width: CGFloat, _ views: Subviews) -> (CGSize, [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, at: [CGPoint] = []
        for v in views {
            let s = v.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + s.width > width { x = 0; y += line + gap; line = 0 }
            at.append(CGPoint(x: x, y: y))
            x += s.width + gap
            line = max(line, s.height)
        }
        return (CGSize(width: width, height: y + line), at)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { places(proposal.width ?? 320, subviews).0 }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, p) in zip(subviews, places(bounds.width, subviews).1) {
            v.place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}

/// Words to pick from. `ticks`: with a round tick each (the photo checklist).
struct Pills: View {
    var title: String? = nil
    let all: [String]
    var ticks = false
    let isOn: (String) -> Bool
    let tap: (String) -> Void
    /// The ones the user added, which can be taken out again.
    var own: [String] = []
    var remove: (String) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            if let title { Text(title).font(Theme.Typography.heading).foregroundStyle(Theme.Palette.textSecondary).accessibilityAddTraits(.isHeader) }
            Wrap {
                ForEach(all, id: \.self) { p in
                    let on = isOn(p)
                    Button { withAnimation(Theme.Motion.quick) { tap(p) } } label: {
                        HStack(spacing: Theme.Space.s + 2) {
                            if ticks {
                                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 21, weight: on ? .semibold : .light))
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(on ? Theme.Palette.onProminent : Theme.Palette.textTertiary, on ? Theme.Palette.prominent : Theme.Palette.textTertiary)
                            }
                            Text(p).font(Theme.Typography.line.weight(.medium)).lineLimit(1)
                        }
                        .foregroundStyle(on && !ticks ? Theme.Palette.onProminent : Theme.Palette.text)
                        .padding(.leading, ticks ? Theme.Space.m : Theme.Space.xl).padding(.trailing, Theme.Space.xl)
                        .frame(height: Theme.Size.iconButton)
                        .background(!on ? Theme.Palette.surface : ticks ? Theme.Palette.selected : Theme.Palette.prominent, in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.press)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .contextMenu { if own.contains(p) { Button("Remove", systemImage: "trash", role: .destructive) { remove(p) } } }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A box for something that isn't among the pills. It counts while it's typed; Return makes it a pill.
struct CustomPick: View {
    @Binding var picks: [String]
    var many = false
    /// Nil: there's no list to add it to, and it stays in the box.
    var keep: ((String) -> Void)? = nil
    var all: [String] = []
    @State private var text = ""
    /// What the box put among the picks.
    @State private var mine: String?
    @State private var before: [String] = []

    private var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isFine: Bool { CompanionPhoto.allows(words) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            TextField("Custom", text: $text)
                .font(Theme.Typography.line)
                .textInputAutocapitalization(.never)
                .submitLabel(.done)
                .onSubmit(commit)
                .frame(minHeight: 26)
                .fieldStyle()
            if !isFine { ErrorNotice(text: "Photos are of adults, and dressed.") }
        }
        .onChange(of: text) { typed() }
        .onChange(of: picks) { if let m = mine, !picks.contains(m) { mine = nil; text = "" } }
        .onAppear {
            if keep == nil, !many, text.isEmpty, let v = picks.first, !v.isEmpty, !all.contains(where: { $0.lowercased() == v.lowercased() }) {
                before = all.first.map { [$0.lowercased()] } ?? []; mine = v; text = v
            }
        }
        .onDisappear { if mine != nil, isFine { keep?(words) } }
    }

    private func typed() {
        let w = words
        guard w != mine else { return }
        if w.isEmpty || !isFine {
            guard let m = mine else { return }
            mine = nil
            picks = many ? picks.filter { $0 != m } : before
        } else if many {
            let others = picks.filter { $0 != mine }
            mine = others.contains(w) ? nil : w
            picks = others.contains(w) ? others : others + [w]
        } else {
            if mine == nil { before = picks }
            mine = w
            picks = [w]
        }
    }

    private func commit() {
        guard let keep, mine != nil, isFine else { return }
        keep(words)
        mine = nil
        text = ""
    }
}

/// One group of a photo: the pills, the user's own among them, and the box for another.
struct PhotoPicks: View {
    let id: UUID
    let title: String
    let group: PhotoStyle.Group
    let all: [String]
    @Binding var picks: [String]
    var many = false
    var ticks = false

    var body: some View {
        let own = CompanionStore.shared.companion(id)?.photos.added(group) ?? []
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Pills(title: title, all: all + own, ticks: ticks, isOn: isOn, tap: { p in
                let v = own.contains(p) ? p : p.lowercased()
                if !many { picks = [v] }
                else if isOn(p) { picks.removeAll { $0.lowercased() == p.lowercased() } }
                else { picks.append(v) }
            }, own: own, remove: { p in CompanionStore.shared.update(id) { $0.photos.remove(p, from: group) } })
            CustomPick(picks: $picks, many: many, keep: { w in CompanionStore.shared.update(id) { $0.photos.add(w, to: group) } })
        }
    }

    private func isOn(_ p: String) -> Bool { picks.contains { $0.lowercased() == p.lowercased() } }
}

extension Binding where Value == String {
    /// As a list of one, for `PhotoPicks` and `CustomPick`.
    var alone: Binding<[String]> { Binding<[String]>(get: { [wrappedValue] }, set: { wrappedValue = $0.first ?? wrappedValue }) }
}

extension Pills {
    /// Exactly one of them.
    init(_ title: String? = nil, _ all: [String], one: Binding<String>, ticks: Bool = false) {
        self.init(title: title, all: all, ticks: ticks, isOn: { one.wrappedValue.lowercased() == $0.lowercased() }, tap: { one.wrappedValue = $0 })
    }

    /// Any number of them, kept in the order they're shown.
    init(_ title: String? = nil, _ all: [String], many: Binding<[String]>, ticks: Bool = false) {
        self.init(title: title, all: all, ticks: ticks, isOn: { p in many.wrappedValue.contains { $0.lowercased() == p.lowercased() } }, tap: { p in
            var on = many.wrappedValue
            if let i = on.firstIndex(where: { $0.lowercased() == p.lowercased() }) { on.remove(at: i) } else { on.append(p) }
            many.wrappedValue = all.filter { a in on.contains { $0.lowercased() == a.lowercased() } }
        })
    }
}

extension Binding where Value == String {
    /// Picks are kept in small letters.
    var small: Binding<String> { Binding(get: { wrappedValue }, set: { wrappedValue = $0.lowercased() }) }
}

extension Binding where Value == [String] {
    var small: Binding<[String]> { Binding(get: { wrappedValue }, set: { wrappedValue = $0.map { $0.lowercased() } }) }
}

/// Colours to pick from.
struct Swatches: View {
    let all: [CompanionChoices.Colour]
    @Binding var pick: String

    var body: some View {
        Wrap(gap: 0) {
            ForEach(all, id: \.self) { c in
                let on = pick.lowercased() == c.name.lowercased()
                Button { withAnimation(Theme.Motion.quick) { pick = c.name.lowercased() } } label: {
                    Circle().fill(Color(hex: c.hex)).overlay(Circle().strokeBorder(Theme.Palette.hairlineStrong, lineWidth: 1))
                        .frame(width: 32, height: 32)
                        .overlay(Circle().strokeBorder(Theme.Palette.text, lineWidth: on ? 2 : 0).padding(-4))
                        .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .accessibilityLabel(c.name)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.leading, -Theme.Space.s)   // the first circle lines up with the text
    }
}

/// A name on the left and what it's set to on the right, on the page.
struct FieldRow<Value: View>: View {
    let title: String
    var last = false
    @ViewBuilder let value: Value

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.Space.l) {
                Text(title).foregroundStyle(Theme.Palette.text).layoutPriority(1)
                Spacer(minLength: 0)
                value.foregroundStyle(Theme.Palette.textSecondary)
            }
            .font(Theme.Typography.body)
            .frame(minHeight: 54)
            if !last { Hairline() }
        }
    }
}

struct VoiceMenu: View {
    @Binding var voice: String?
    static func name(_ id: String?) -> String {
        let n = (PhononVoice.voices + KokoroVoice.voices).first { $0.id == id }?.name ?? PhononVoice.voices[0].name
        return n.components(separatedBy: " (")[0]
    }

    var body: some View {
        Menu {
            Picker("Voice", selection: $voice) { ForEach(PhononVoice.voices) { Text($0.name).tag(Optional($0.id)) } }
        } label: {
            Text(Self.name(voice)).foregroundStyle(Theme.Palette.textSecondary).frame(minHeight: Theme.Size.iconButton).contentShape(Rectangle())
        }
        .accessibilityLabel("Voice, \(Self.name(voice))")
    }
}

/// Gets MOSS-Image, which draws the portraits and the photos.
struct GetPainter: View {
    @State private var problem: String?

    var body: some View {
        if let p = ComfyPacks.moss {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                HStack(spacing: Theme.Space.m) {
                    Text(p.name).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                    Spacer(minLength: 0)
                    Text(p.sizeText).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                    if ComfyPacks.isInstalled(p) {
                        ProgressView().frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)   // its add-on is on the way
                    } else {
                        DownloadBadge(id: p.id, name: p.name, isHere: false, problem: $problem) { try await DiffusionCatalog.download(p.model) }
                    }
                }
                DownloadLine(id: p.id, problem: $problem)
                if let problem { ErrorNotice(text: problem) }
            }
            .padding(.leading, Theme.Space.l).padding(.trailing, Theme.Space.s).padding(.vertical, Theme.Space.xs)
            .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .onAppear { if ComfyPacks.isInstalled(p) { DownloadManager.shared.fetchAdditions() } }
        }
    }
}

/// The image model their pictures are made with. One that isn't here yet can be downloaded.
struct PainterPick: View {
    let id: UUID
    let photos: Bool
    @State private var getting: String?
    @State private var problem: String?

    var body: some View {
        if let c = CompanionStore.shared.companion(id) {
            let all = CompanionPictures.painters(photos: photos), now = CompanionPictures.painter(for: c, photos: photos)
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                Pills(title: "Image model", all: all.map(\.name), ticks: photos, isOn: { n in all.first { $0.name == n }?.id == now }, tap: { n in
                    guard let p = all.first(where: { $0.name == n }) else { return }
                    CompanionStore.shared.update(id) { $0.photos.by = p.id }
                    getting = p.isHere ? nil : p.id
                })
                if let p = getting.flatMap(ComfyPacks.pack), !ComfyPacks.isInstalled(p) {
                    HStack(spacing: Theme.Space.m) {
                        Text(p.name).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                        Spacer(minLength: 0)
                        Text(p.sizeText).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                        DownloadBadge(id: p.id, name: p.name, isHere: false, problem: $problem) { try await DiffusionCatalog.download(p.model) }
                    }
                    .padding(.leading, Theme.Space.l).padding(.trailing, Theme.Space.s).padding(.vertical, Theme.Space.xs)
                    .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    DownloadLine(id: p.id, problem: $problem)
                }
                if let problem { ErrorNotice(text: problem) }
            }
        }
    }
}

extension View {
    /// Words over a picture: a dark fade under them.
    func pictureFade(_ part: CGFloat = 0.5) -> some View {
        overlay(alignment: .bottom) {
            GeometryReader { g in
                LinearGradient(colors: [Color(hex: 0x0B0B10).opacity(0), Color(hex: 0x0B0B10).opacity(0.84)], startPoint: .top, endPoint: .bottom)
                    .frame(height: g.size.height * part).frame(maxHeight: .infinity, alignment: .bottom)
            }
            .allowsHitTesting(false)
        }
    }

    /// A small glass button over a picture.
    func overPicture() -> some View {
        font(Theme.Typography.line.weight(.medium)).foregroundStyle(.white)
            .padding(.horizontal, Theme.Space.xl).frame(height: Theme.Size.iconButton)
            .glassEffect(.regular.tint(.black.opacity(0.35)).interactive(), in: Capsule())
            .contentShape(Capsule())
    }
}

/// Shown only when iOS won't let them write.
struct NotificationsOff: View {
    @Environment(\.scenePhase) private var phase
    @State private var off = false
    var body: some View {
        Group {
            if off {
                Button { if let u = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(u) } } label: { PageRow(title: "Notifications are off", value: "Settings", more: true) }
                    .buttonStyle(.press)
            }
        }
        .task(id: phase) { off = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied }
    }
}
