/*
 * PCScreenPage.swift — the PC's screen, to look at and to steer: a tap clicks, twice
 * double-clicks, held it's the right button, held and moved it drags, a swipe up or down scrolls,
 * and two fingers bring it closer. What's typed in the ask box is a task for a model that looks at
 * the screen, or, with "Type there" on, words for the PC itself. On the Duo standing like a laptop
 * the screen is on the upper half and a trackpad with keys on the lower one (PCDeck).
 *
 * What it shows and does is in PCScreenDesk; which steps ask first is in HubKit's PCRisk.
 */

import HubKit
import SwiftUI
import UIKit

struct PCScreenPage: View {
    @State private var desk = PCScreenDesk.shared
    @State private var stage = AskStage.shared
    @Environment(ProviderStore.self) private var providers
    @Environment(\.scenePhase) private var phase
    @Environment(\.fold) private var fold
    /// It was on when the app was left: it comes back with it.
    @State private var comesBack = false

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .roomForAskBox()
            .screenBackground()
            .navigationTitle(SettingsDesk.name("model.pc.screen"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if isLaptop, let pc = PCLink.shared.pc { ToolbarItem(placement: .principal) { PCNamePill(name: pc.name, isOpen: desk.isOpen) } }
                if isLaptop, desk.isWorking { ToolbarItem(placement: .topBarTrailing) { Button("Stop") { desk.stop() } } }
                ToolbarItem(placement: .topBarTrailing) { PCScreenMenu(desk: desk) }
            }
            .task { if providers.localModels.isEmpty { await providers.refreshLocalModels() } }
            .onAppear {
                fillAskBox()
                desk.open()
                UIApplication.shared.isIdleTimerDisabled = true
            }
            .onDisappear {
                desk.close()
                UIApplication.shared.isIdleTimerDisabled = false
            }
            .onChange(of: hint) { stage.model(for: .pcScreen).placeholder = hint }
            .onChange(of: phase) { _, now in
                if now == .background {
                    comesBack = desk.isOpen
                    desk.close()
                } else if now == .active, comesBack {
                    comesBack = false
                    desk.open()
                }
            }
    }

    /// The phone stands on its lower half.
    private var isLaptop: Bool { fold.way == .laptop && desk.over == nil }

    @ViewBuilder private var content: some View {
        if let why = desk.over {
            VStack(spacing: Theme.Space.xl) {
                Text(why).font(Theme.Typography.body).foregroundStyle(Theme.Palette.textSecondary).multilineTextAlignment(.center)
                Button("Try again") { desk.open() }.buttonStyle(.pillQuiet)
            }
            .padding(.horizontal, Theme.Space.page)
            .readableWidth()
        } else {
            GeometryReader { g in
                let wide = g.size.width >= Theme.Size.wide, steps = !desk.rows.isEmpty
                let width: CGFloat = wide && steps ? g.size.width * 0.64 : g.size.width
                let height: CGFloat = !wide && steps ? min(g.size.width / desk.shape, g.size.height * 0.6) : g.size.height
                let flat = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                TwoSides(flat, laptop: true, at: .top) { way in
                    screen(arrow: way == .laptop ? desk.pointer : nil)
                        .frame(width: way == .none ? width : nil, height: way == .none ? height : nil)
                } second: { way in
                    if way == .laptop, !desk.isWorking { PCDeck(desk: desk).transition(.opacity) }
                    else if steps { PCSteps(desk: desk).transition(.opacity) }
                }
            }
        }
    }

    private func tapped(_ a: PCAct) {
        guard desk.clicksRight, a.do == .click else { desk.hand(a); return }
        desk.clicksRight = false
        desk.hand(PCAct(.right, x: a.x, y: a.y))
    }

    private func screen(arrow: PCPointer?) -> some View {
        ZStack {
            PCPad(picture: desk.picture, arrow: arrow, act: { tapped($0) }, near: { desk.near($0) })
            if let note = desk.note {
                Text(note).font(Theme.Typography.line).foregroundStyle(Theme.Palette.text).multilineTextAlignment(.center)
                    .padding(.horizontal, Theme.Space.xl).padding(.vertical, Theme.Space.l)
                    .glassPane(Theme.Radius.askBox)
                    .padding(.horizontal, Theme.Space.page)
                    .transition(.opacity)
            } else if desk.picture == nil {
                ProgressView()
            }
        }
        .animation(Theme.Motion.quick, value: desk.note)
    }

    // MARK: the ask box

    private var hint: String { desk.types ? "Type on the PC" : desk.asks ? "Answer" : "Tell it what to do there" }

    /// Keys a phone's keyboard doesn't have.
    private static let keys: [(title: String, keys: String)] = [
        ("Enter", "enter"), ("Tab", "tab"), ("Esc", "escape"), ("Delete back", "backspace"), ("Up", "up"), ("Down", "down"), ("Left", "left"), ("Right", "right"),
        ("Copy", "ctrl+c"), ("Paste", "ctrl+v"), ("Undo", "ctrl+z"), ("Windows", "win"),
    ]

    private func fillAskBox() {
        let desk = desk
        stage.model(for: .pcScreen).configure { a in
            a.mode = .chat
            a.modes = [.chat]
            a.placeholder = hint
            a.allowsAttachments = false
            a.isRunning = { desk.isWorking && !desk.asks && !desk.types }
            a.light = { desk.light }
            a.onStop = { desk.stop() }
            a.onSend = { [weak a] in
                guard let a else { return }
                let said = a.text
                guard !said.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                guard desk.canTake else { return }
                a.text = ""
                if !desk.types { AskStage.shared.takeCursorOut() }
                AskStage.shared.sent()
                desk.take(said)
            }
            a.chips = { _ in
                guard desk.card == nil else { return [] }
                var out: [AskChip] = []
                if desk.asks || desk.types && desk.isWorking { out.append(AskChip(title: "Stop", symbol: "stop.fill") { desk.stop() }) }
                out.append(AskChip(title: "Type there", symbol: "keyboard", isOn: desk.types) { desk.types.toggle() })
                out.append(AskChip(title: "Right click", symbol: "cursorarrow.click", isOn: desk.clicksRight) { desk.clicksRight.toggle() })
                if desk.types {
                    for k in Self.keys { out.append(AskChip(title: k.title, starts: k.keys == "enter") { desk.hand(PCAct(.key, keys: k.keys)) }) }
                }
                return out
            }
            a.over = { desk.card.map { AnyView(PCStepCard(card: $0, desk: desk).id($0.id)) } }
        }
    }
}

/// Which PC that is.
private struct PCNamePill: View {
    let name: String
    let isOpen: Bool

    var body: some View {
        HStack(spacing: Theme.Space.s + 2) {
            if isOpen { GlowDot(color: Theme.Glows.ready.a) }
            Text(verbatim: name).font(Theme.Typography.line.weight(.medium)).foregroundStyle(Theme.Palette.text).lineLimit(1)
        }
        .padding(.horizontal, Theme.Space.l).frame(height: 36)
        .glassEffect(.regular, in: Pill())
        .accessibilityElement(children: .combine)
        .accessibilityValue(isOpen ? "On" : "Off")
    }
}

// MARK: - the menu

/// Which model looks, and which of the PC's screens is shown.
private struct PCScreenMenu: View {
    let desk: PCScreenDesk
    @Environment(ProviderStore.self) private var providers

    var body: some View {
        let models = desk.models
        Menu {
            if models.isEmpty {
                Text("No model that takes images")
            } else {
                Picker("Model", selection: Binding(get: { desk.model }, set: { desk.model = $0 })) {
                    ForEach(models, id: \.self) { Text(ModelTitle.short(providers.label($0))).tag(Optional($0)) }
                }
                .pickerStyle(.inline)
            }
            if desk.displays.count > 1 {
                Picker("Screen", selection: Binding(get: { desk.display }, set: { desk.turn(to: $0) })) {
                    ForEach(desk.displays.indices, id: \.self) { Text("Screen \($0 + 1)").tag($0) }
                }
                .pickerStyle(.inline)
            }
        } label: { Image(systemName: "ellipsis") }
        .accessibilityLabel("Model and screen")
        .disabled(desk.isWorking)
    }
}

// MARK: - a yes

/// A step that waits, or the question before a model in the cloud sees the screen. Over the ask box.
private struct PCStepCard: View {
    let card: PCScreenDesk.Card
    let desk: PCScreenDesk

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text(verbatim: card.title).font(Theme.Typography.rowTitle.weight(.semibold)).foregroundStyle(Theme.Palette.text)
                .fixedSize(horizontal: false, vertical: true)
            if !card.note.isEmpty {
                Text(verbatim: card.note).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Theme.Space.s + 2) {
                Button(card.yes) { answer(true) }.buttonStyle(.wideMain)
                Button("Not now") { answer(false) }.buttonStyle(.pillQuiet)
            }
            .modifier(NotAtOnce())
            .padding(.top, Theme.Space.s)
        }
        .padding(Theme.Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPane(Theme.Radius.askBox)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .onAppear { Feel.notch() }
    }

    private func answer(_ yes: Bool) {
        guard desk.card?.id == card.id else { return }
        if yes { Feel.send() }
        desk.answer(yes)
    }
}

// MARK: - what was done

private struct PCSteps: View {
    let desk: PCScreenDesk

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Space.l) {
                    ForEach(desk.rows) { PCStepRow(row: $0).id($0.id).transition(.opacity.combined(with: .offset(y: Theme.Space.l))) }
                }
                .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.l)
                .readableWidth()
            }
            .scrollDismissesKeyboard(.immediately)
            .onChange(of: desk.rows.last) { down(reader) }
            .onAppear { down(reader) }
        }
    }

    private func down(_ reader: ScrollViewProxy) {
        guard let last = desk.rows.last else { return }
        withAnimation(Theme.Motion.page) { reader.scrollTo(last.id, anchor: .bottom) }
    }
}

private struct PCStepRow: View {
    let row: PCScreenDesk.Row

    var body: some View {
        if row.kind == .task {
            Text(verbatim: row.text).font(Theme.Typography.question).foregroundStyle(Theme.Palette.text).fixedSize(horizontal: false, vertical: true)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
                mark
                Text(verbatim: row.text).font(row.kind == .said ? Theme.Typography.body : Theme.Typography.line)
                    .foregroundStyle(row.kind == .said || row.kind == .going ? Theme.Palette.text : Theme.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var mark: some View {
        switch row.kind {
        case .task, .said: EmptyView()
        case .going: GlowDot(color: Theme.Glows.thinking.a)
        case .done: Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.Palette.textSecondary).accessibilityLabel("Done")
        case .failed: Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.Palette.danger).accessibilityLabel("Failed")
        }
    }
}

// MARK: - the screen under the finger

private struct PCPad: UIViewRepresentable {
    let picture: UIImage?
    /// Where the trackpad's arrow is.
    let arrow: PCPointer?
    let act: (PCAct) -> Void
    let near: (Bool) -> Void

    func makeUIView(context: Context) -> PCPadView { PCPadView() }

    func updateUIView(_ v: PCPadView, context: Context) {
        v.act = act
        v.near = near
        v.show(picture)
        v.point(arrow)
    }
}

private final class PCPadView: UIScrollView, UIScrollViewDelegate {
    var act: (PCAct) -> Void = { _ in }
    var near: (Bool) -> Void = { _ in }

    private let picture = UIImageView()
    /// Where the finger was, for a moment: what it did shows only once the PC has sent a new picture.
    private let spot = UIView(frame: CGRect(x: 0, y: 0, width: 34, height: 34))
    private let wheel = UIPanGestureRecognizer()
    private let arrow = UIImageView(image: UIImage(systemName: "cursorarrow", withConfiguration: UIImage.SymbolConfiguration(pointSize: 21, weight: .semibold)))
    private var at: PCPointer?
    private var laidOut = CGSize.zero
    private var shape: CGFloat = 0
    private var from: CGPoint?
    /// A notch of the wheel for every so many points.
    private static let notch: CGFloat = 26

    init() {
        super.init(frame: .zero)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 6
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        decelerationRate = .fast
        picture.contentMode = .scaleToFill
        addSubview(picture)
        spot.layer.cornerRadius = 17
        spot.layer.borderWidth = 3
        spot.isUserInteractionEnabled = false
        spot.alpha = 0
        addSubview(spot)
        arrow.tintColor = .white
        arrow.layer.shadowColor = UIColor.black.cgColor
        arrow.layer.shadowOpacity = 0.9
        arrow.layer.shadowRadius = 1.5
        arrow.layer.shadowOffset = .zero
        arrow.isHidden = true
        addSubview(arrow)

        let two = UITapGestureRecognizer(target: self, action: #selector(tappedTwice))
        two.numberOfTapsRequired = 2
        let one = UITapGestureRecognizer(target: self, action: #selector(tappedOnce))
        one.require(toFail: two)
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held))
        hold.minimumPressDuration = 0.4
        wheel.addTarget(self, action: #selector(rolled))
        wheel.maximumNumberOfTouches = 1
        for g in [two, one, hold, wheel] { addGestureRecognizer(g) }
        panGestureRecognizer.require(toFail: wheel)
        isAccessibilityElement = true
        accessibilityTraits = .image
        accessibilityLabel = "The PC's screen"
    }

    required init?(coder: NSCoder) { fatalError("not in a storyboard") }

    func show(_ image: UIImage?) {
        guard picture.image !== image else { return }
        picture.image = image
        guard let size = image?.size, size.height > 0 else { return }
        let new = size.width / size.height
        if abs(new - shape) > 0.02 { shape = new; laidOut = .zero; setNeedsLayout() }   // another screen
    }

    func point(_ p: PCPointer?) {
        guard p != at else { return }
        let moved = at != nil && p != nil
        at = p
        putArrow()
        // brought closer, the picture goes along with it
        if moved, zoomScale > 1.01 { scrollRectToVisible(arrow.frame.insetBy(dx: -40, dy: -40), animated: false) }
    }

    /// Its tip is at the place itself.
    private func putArrow() {
        arrow.isHidden = at == nil || picture.image == nil
        guard let at else { return }
        let f = picture.frame, size = arrow.image?.size ?? .zero
        arrow.frame = CGRect(x: f.minX + f.width * CGFloat(at.x) - size.width * 0.2, y: f.minY + f.height * CGFloat(at.y) - size.height * 0.1, width: size.width, height: size.height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard shape > 0, bounds.width > 0, bounds.height > 0, laidOut != bounds.size else { return }
        // the keyboard came up or the phone was turned: it stays as close, and where it was
        let zoom = laidOut == .zero ? 1 : zoomScale
        let old = contentSize, middle = CGPoint(x: old.width > 0 ? (contentOffset.x + laidOut.width / 2) / old.width : 0.5, y: old.height > 0 ? (contentOffset.y + laidOut.height / 2) / old.height : 0.5)
        laidOut = bounds.size
        zoomScale = 1
        let w = min(bounds.width, bounds.height * shape)
        picture.frame = CGRect(x: 0, y: 0, width: w, height: w / shape)
        contentSize = picture.frame.size
        zoomScale = zoom
        centre()
        if zoom > 1.01 {
            let x = middle.x * contentSize.width - bounds.width / 2, y = middle.y * contentSize.height - bounds.height / 2
            contentOffset = CGPoint(x: max(-contentInset.left, min(x, contentSize.width - bounds.width + contentInset.right)),
                                    y: max(-contentInset.top, min(y, contentSize.height - bounds.height + contentInset.bottom)))
        }
    }

    /// Keeps a picture smaller than its place in the middle of it.
    private func centre() {
        let x = max(0, (bounds.width - contentSize.width) / 2), y = max(0, (bounds.height - contentSize.height) / 2)
        let inset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        if contentInset != inset { contentInset = inset }
        putArrow()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { centre() }
    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) { near(scale > 1.3) }

    // MARK: the finger

    /// Which part of the screen that is, 0 to 1; nil beside it.
    private func place(_ g: UIGestureRecognizer) -> CGPoint? {
        guard picture.image != nil, picture.bounds.width > 0, picture.bounds.height > 0 else { return nil }
        let at = g.location(in: picture), p = CGPoint(x: at.x / picture.bounds.width, y: at.y / picture.bounds.height)
        return (0...1).contains(p.x) && (0...1).contains(p.y) ? p : nil
    }

    private func mark(_ g: UIGestureRecognizer) {
        spot.layer.borderColor = UIColor.white.withAlphaComponent(0.9).cgColor
        spot.backgroundColor = UIColor.black.withAlphaComponent(0.25)
        spot.center = g.location(in: self)
        bringSubviewToFront(spot)
        spot.alpha = 1
        spot.transform = .identity
        UIView.animate(withDuration: 0.45, delay: 0.05, options: [.curveEaseOut, .allowUserInteraction]) { [spot] in
            spot.alpha = 0
            spot.transform = CGAffineTransform(scaleX: 1.4, y: 1.4)
        }
    }

    @objc private func tappedOnce(_ g: UITapGestureRecognizer) {
        guard let p = place(g) else { return }
        mark(g)
        act(PCAct(.click, x: p.x, y: p.y))
    }

    @objc private func tappedTwice(_ g: UITapGestureRecognizer) {
        guard let p = place(g) else { return }
        mark(g)
        act(PCAct(.double, x: p.x, y: p.y))
    }

    /// Let go where it was held: the right button. Somewhere else: dragged there.
    @objc private func held(_ g: UILongPressGestureRecognizer) {
        switch g.state {
        case .began:
            from = place(g)
            if from != nil { mark(g); Feel.notch() }
        case .ended:
            guard let a = from else { return }
            from = nil
            guard let b = place(g) else { return }
            mark(g)
            let far = hypot((b.x - a.x) * picture.frame.width, (b.y - a.y) * picture.frame.height)
            act(far > 16 ? PCAct(.drag, x: a.x, y: a.y, x2: b.x, y2: b.y) : PCAct(.right, x: a.x, y: a.y))
        case .cancelled, .failed: from = nil
        default: break
        }
    }

    /// Up or down over the whole screen turns the wheel; brought closer, a finger moves the picture.
    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard g === wheel else { return super.gestureRecognizerShouldBegin(g) }
        let v = wheel.velocity(in: self)
        return zoomScale <= 1.01 && abs(v.y) > abs(v.x) && place(wheel) != nil
    }

    @objc private func rolled(_ g: UIPanGestureRecognizer) {
        guard g.state == .began || g.state == .changed, let p = place(g) else { return }
        let n = Int(-g.translation(in: self).y / Self.notch)   // the finger goes up, the page goes down
        guard n != 0 else { return }
        g.setTranslation(CGPoint(x: 0, y: g.translation(in: self).y + CGFloat(n) * Self.notch), in: self)
        act(PCAct(.scroll, x: p.x, y: p.y, by: n))
    }
}
