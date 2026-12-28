/*
 * BackPages.swift — what the back screen of the open iPhone Duo is for. BackPage: words for
 * somebody opposite, said or typed, a picture, or a code to scan. BackQuizPage: a quiz for a
 * friend, who sees the question and picks an answer on the back while you see the right one.
 *
 * Nothing gets to the back by itself: it shows what was picked on the page, and only once it's
 * switched on (BackDesk). A friend's answers count for nobody: the quiz stays as it was.
 */

import CoreImage
import PhotosUI
import SwiftUI
import UIKit
import HubKit

/// What there is to show, picked by hand.
@MainActor @Observable
final class BackShow {
    enum Kind { case talk, picture, code, words }

    var kind: Kind
    /// what was typed or said
    let said = AskModel()
    private(set) var picture: UIImage?
    private(set) var code: UIImage?
    var codeText: String { didSet { if codeText != oldValue { UserDefaults.standard.set(codeText, forKey: Self.codeKey); code = Self.draw(codeText) } } }

    private static let codeKey = "back.code"

    init(picture: UIImage? = nil) {
        self.picture = picture
        kind = picture == nil ? .talk : .picture
        let text = UserDefaults.standard.string(forKey: Self.codeKey) ?? ""
        codeText = text
        code = Self.draw(text)
    }

    /// While it's being said, as far as it was heard.
    var words: String {
        let ear = Dictation.shared
        return (ear.isOn(said) ? ear.words : said.text).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func take(_ data: Data) async {
        guard let image = UIImage(data: data) else { return }
        let k = min(1, 2048 / max(1, max(image.size.width, image.size.height)))
        let small = await image.byPreparingThumbnail(ofSize: CGSize(width: image.size.width * k, height: image.size.height * k))
        picture = small ?? image
    }

    /// A tap to speak, and one when it's said. New words take the place of the last ones, which
    /// stay when nothing was heard or the microphone isn't there.
    func talk() {
        let ear = Dictation.shared
        if ear.isOn(said) { Task { await ear.finish() }; return }
        ear.start(said, at: said.text.startIndex..<said.text.endIndex)
    }

    /// Something else is shown now: what was said so far stays.
    func saidIt() {
        let ear = Dictation.shared
        if ear.isOn(said) { Task { await ear.finish() } } else { ear.forget(said) }
    }

    /// The page is left: the microphone goes off, and doesn't come on a moment later either.
    func hush() { Dictation.shared.forget(said) }

    private static func draw(_ text: String) -> UIImage? {
        guard !text.isEmpty, let f = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        f.setValue(Data(text.utf8), forKey: "inputMessage")
        f.setValue("M", forKey: "inputCorrectionLevel")
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)), let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// Where things begin on a page as large as the screen: under the bar, and clear of the system's own.
private struct BackEdge: Equatable, Sendable {
    var top: CGFloat = 0, bottom: CGFloat = 0, leading: CGFloat = 0

    init() {}
    init(_ i: EdgeInsets) { top = i.top; bottom = i.bottom; leading = i.leading }

    /// how far the bar is under the clock's strip, and what's under the bar
    var bar: CGFloat { max(10, 26 - top) }
    var underBar: CGFloat { bar + Theme.Size.iconButton + 22 }
    /// from the screen's lower edge; the keyboard is made way for anyway
    var foot: CGFloat { max(12, min(bottom, 34)) }
}

// MARK: - the page

struct BackPage: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var show: BackShow
    @State private var dictation = Dictation.shared
    @State private var photos: [PhotosPickerItem] = []
    @State private var asking = false
    @State private var typed = ""
    /// how much of the screen's edges is the system's
    @State private var edge = BackEdge()

    init(picture: UIImage? = nil) { _show = State(initialValue: BackShow(picture: picture)) }

    private var wide: Bool { sizeClass == .regular }
    private var listening: Bool { dictation.isOn(show.said) }

    var body: some View {
        ZStack(alignment: .top) {
            Theme.Palette.background.ignoresSafeArea()
            if wide { sides.ignoresSafeArea(.container) } else if show.kind != .talk { column.padding(.top, edge.underBar) }
            if show.kind == .talk { talk.transition(.opacity) }
            BackBar {
                if show.kind == .talk { Button("Show") { go(.words) }.buttonStyle(.pillQuiet) }
            }
            .padding(.horizontal, Theme.Space.page).padding(.top, edge.bar)
        }
        .onGeometryChange(for: BackEdge.self) { BackEdge($0.safeAreaInsets) } action: { edge = $0 }
        .usesBackScreen()
        .onChange(of: photos) { _, new in
            guard let item = new.first else { return }
            photos = []
            Task { if let d = try? await item.loadTransferable(type: Data.self) { await show.take(d) } }
        }
        .onChange(of: dictation.phase) { BackDesk.shared.keepAwake() }
        .onDisappear { show.hush() }
        .alert("What the code says", isPresented: $asking) {
            TextField("Link or text", text: $typed)
            Button("Save") { show.codeText = String(typed.trimmingCharacters(in: .whitespacesAndNewlines).prefix(BackWords.mostInCode)) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private static let kinds: [BackShow.Kind] = [.picture, .code, .words]

    private func go(_ kind: BackShow.Kind) {
        show.saidIt()
        withAnimation(Theme.Motion.page) { show.kind = kind }
    }

    /// What's shown at the left and the camera beside it, up to the fold; talking, the camera is all of it.
    private var sides: some View {
        TwoSides(laptop: true, meets: true) { way in
            if show.kind != .talk {
                column
                    .padding(.top, edge.top + edge.underBar)
                    .padding(.bottom, edge.foot)
                    .padding(.leading, edge.leading)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if way != .none {
                Color.clear
            }
        } second: { _ in
            BackCameraView { [show] in BackShown(show: show) }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: something to show

    private var column: some View {
        VStack(spacing: Theme.Space.xl) {
            card
            SideSwitch(names: ["Picture", "Code", "Words"], selected: Binding(get: { Self.kinds.firstIndex(of: show.kind) ?? 2 }, set: { go(Self.kinds[$0]) }))
            foot
        }
        .padding(.horizontal, Theme.Space.page)
        .padding(.bottom, Theme.Space.m)
    }

    private var card: some View {
        Theme.Palette.card
            .overlay {
                switch show.kind {
                case .picture: if let p = show.picture { Image(uiImage: p).resizable().scaledToFit().accessibilityLabel("Picture") }
                case .code: if let c = show.code { CodeSquare(code: c).padding(Theme.Space.xxl) }
                case .words, .talk:
                    Text(show.words).font(.system(size: 44, weight: .bold)).minimumScaleFactor(0.3).foregroundStyle(Theme.Palette.text)
                        .padding(Theme.Space.xxl).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.canvas, style: .continuous))
    }

    @ViewBuilder private var foot: some View {
        switch show.kind {
        case .picture:
            PhotosPicker(selection: $photos, maxSelectionCount: 1, matching: .images) { Text(show.picture == nil ? "Choose a picture" : "Another picture") }
                .buttonStyle(.wideQuiet)
        case .code:
            Button(show.code == nil ? "What should it say?" : "Change what it says") { typed = show.codeText; asking = true }.buttonStyle(.wideQuiet)
        case .words, .talk: field
        }
    }

    private var field: some View {
        @Bindable var said = show.said
        return HStack(spacing: 0) {
            TextField("Words to show", text: $said.text)
                .font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).submitLabel(.done)
                .padding(.leading, Theme.Space.xl)
            Button { go(.talk); show.talk() } label: { RoundIcon.plain("mic") }.buttonStyle(.press).accessibilityLabel("Speak")
        }
        .padding(3)
        .background(Theme.Palette.surface, in: Pill())
    }

    // MARK: talking

    private var talk: some View {
        ZStack {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black.opacity(0.86), location: 0.55)], startPoint: .top, endPoint: .bottom)
                .frame(height: 320)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            VStack(spacing: Theme.Space.xxl) {
                Text(show.words).font(.system(size: 32, weight: .semibold)).minimumScaleFactor(0.5).lineLimit(5)
                    .multilineTextAlignment(.center).foregroundStyle(.white)
                    .animation(Theme.Motion.plain, value: show.words)
                Button { Feel.tick(); show.talk() } label: {
                    Image(systemName: "mic").font(.system(size: 30)).foregroundStyle(Theme.Palette.onProminent)
                        .frame(width: 76, height: 76)
                        .background(Theme.Palette.prominent, in: Circle())
                        .overlay { if listening { Circle().stroke(Theme.Glows.voice.a, lineWidth: 4).padding(-7) } }
                        .shadow(color: Theme.Glows.voice.b.opacity(listening ? 0.6 : 0), radius: 24)
                        .contentShape(Circle())
                }
                .buttonStyle(.press)
                .disabled(dictation.phase == .finishing)
                .accessibilityLabel(listening ? "Done" : "Speak")
            }
            .padding(.horizontal, Theme.Space.wideEdge)
            .padding(.top, edge.underBar).padding(.bottom, Theme.Space.l)
            .clearOfFold(at: .bottom)
            .animation(Theme.Motion.quick, value: listening)
        }
    }
}

/// Dark on white with a rim, which a phone needs to find it.
private struct CodeSquare: View {
    let code: UIImage
    var body: some View {
        Image(uiImage: code).interpolation(.none).resizable().scaledToFit()
            .padding(Theme.Space.xl)
            .background(.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .accessibilityLabel("Code")
    }
}

/// On the back: the same, as large as it goes.
private struct BackShown: View {
    let show: BackShow

    var body: some View {
        switch show.kind {
        case .talk, .words:
            let words = show.words
            BackSheet {
                Text(words).font(.system(size: show.kind == .talk ? 44 : BackWords.size(words), weight: .bold)).minimumScaleFactor(0.25)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        case .picture:
            GeometryReader { g in
                if let p = show.picture {
                    let fills = BackWords.fills(p.size, g.size)
                    Image(uiImage: p).resizable().aspectRatio(contentMode: fills ? .fill : .fit)
                        .frame(width: g.size.width, height: g.size.height).clipped()
                }
            }
            .background(Color.black)
            .ignoresSafeArea()
        case .code:
            BackSheet { if let c = show.code { CodeSquare(code: c) } }
        }
    }
}

// MARK: - a quiz for a friend

@MainActor @Observable
final class BackQuiz {
    private(set) var round: QuizRound
    init(_ questions: [QuizQuestion]) { round = QuizRound(questions) }

    /// The friend's tap on the back, or yours when they say it.
    func pick(_ choice: String) {
        guard !round.isAnswered else { return }
        withAnimation(Theme.Motion.pane) { round.pick(choice) }
        told()
    }
    func judge(_ right: Bool) {
        withAnimation(Theme.Motion.pane) { round.judge(right) }
        told()
    }
    func next() { withAnimation(Theme.Motion.page) { round.next() } }
    func again() { withAnimation(Theme.Motion.page) { round = QuizRound(round.questions) } }
    private func told() { if round.wasRight == true { Feel.done() } else { Feel.stop() } }
}

struct BackQuizPage: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var game: BackQuiz
    /// how much of the screen's edges is the system's
    @State private var edge = BackEdge()

    init(_ questions: [QuizQuestion]) { _game = State(initialValue: BackQuiz(questions)) }

    var body: some View {
        ZStack(alignment: .top) {
            Theme.Palette.background.ignoresSafeArea()
            if sizeClass == .regular { sides.ignoresSafeArea(.container) } else { column.padding(.top, edge.underBar) }
            BackBar { EmptyView() }.padding(.horizontal, Theme.Space.page).padding(.top, edge.bar)
        }
        .onGeometryChange(for: BackEdge.self) { BackEdge($0.safeAreaInsets) } action: { edge = $0 }
        .usesBackScreen()
    }

    private var sides: some View {
        TwoSides(laptop: true, meets: true) { _ in
            column
                .padding(.top, edge.top + edge.underBar)
                .padding(.bottom, edge.foot)
                .padding(.leading, edge.leading)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } second: { _ in
            BackCameraView { [game] in BackAsked(game: game) }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var column: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            if let q = game.round.question {
                ScrollView { asked(q).id(q.id).transition(.opacity) }.scrollBounceBehavior(.basedOnSize)
                foot
            } else {
                Text("\(game.round.rights) of \(game.round.questions.count)").font(Theme.Typography.heroSmall).monospacedDigit().foregroundStyle(Theme.Palette.text)
                    .accessibilityLabel("\(game.round.rights) of \(game.round.questions.count) right")
                Spacer(minLength: 0)
                HStack(spacing: Theme.Space.m) {
                    Button("Again") { game.again() }.buttonStyle(.wideQuiet)
                    Button("Done") { dismiss() }.buttonStyle(.wideMain)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, Theme.Space.page)
        .padding(.bottom, Theme.Space.m)
    }

    private func asked(_ q: QuizQuestion) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(game.round.place).font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
            Text(q.ask).font(Theme.Typography.pageTitle).foregroundStyle(Theme.Palette.text)
                .padding(.top, Theme.Space.s).padding(.bottom, Theme.Space.xl).accessibilityAddTraits(.isHeader)
            if game.round.choices.isEmpty { row(q.answer, isRight: true, isPick: false) }
            ForEach(game.round.choices, id: \.self) { c in
                Button { game.pick(c) } label: { row(c, isRight: c == q.answer, isPick: c == game.round.picked) }
                    .buttonStyle(.press)
                    .allowsHitTesting(!game.round.isAnswered)
            }
            Text(q.source).font(Theme.Typography.body).foregroundStyle(Theme.Palette.textSecondary).padding(.top, Theme.Space.xl)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ text: String, isRight: Bool, isPick: Bool) -> some View {
        VStack(spacing: 0) {
            Hairline()
            HStack(spacing: Theme.Space.m) {
                Text(text).font(Theme.Typography.body.weight(isRight || isPick ? .semibold : .regular)).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if isRight || isPick { Text(isRight ? "Right answer" : "Their pick").font(Theme.Typography.heading).lineLimit(1).layoutPriority(1) }
            }
            .foregroundStyle(isRight ? Theme.Palette.good : isPick ? Theme.Palette.danger : Theme.Palette.text)
            .padding(.vertical, Theme.Space.m)
            .frame(minHeight: 54)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private var foot: some View {
        if game.round.choices.isEmpty, !game.round.isAnswered {
            HStack(spacing: Theme.Space.m) {
                Button("Wrong") { game.judge(false) }.buttonStyle(.wideQuiet)
                Button("Right") { game.judge(true) }.buttonStyle(.wideMain)
            }
        } else {
            Button(game.round.at + 1 < game.round.questions.count ? "Next question" : "Done") { game.next() }
                .buttonStyle(.wideMain).disabled(!game.round.isAnswered)
        }
    }
}

/// On the back: the question and what there is to pick from. Which is right only once one was picked.
private struct BackAsked: View {
    let game: BackQuiz

    var body: some View {
        BackSheet {
            if let q = game.round.question {
                VStack(alignment: .leading, spacing: 14) {
                    Text(q.ask).font(.system(size: 38, weight: .bold)).minimumScaleFactor(0.4)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    ForEach(game.round.choices, id: \.self) { choice($0, of: q) }
                }
            } else {
                Text("\(game.round.rights) of \(game.round.questions.count)").font(.system(size: 72, weight: .bold)).monospacedDigit()
            }
        }
    }

    private func choice(_ c: String, of q: QuizQuestion) -> some View {
        let isOver = game.round.isAnswered, isRight = isOver && c == q.answer, isWrong = isOver && !isRight && c == game.round.picked
        return Button { game.pick(c) } label: {
            Text(c).font(.system(size: 30, weight: .semibold)).minimumScaleFactor(0.5).lineLimit(2).multilineTextAlignment(.leading)
                .foregroundStyle(isRight || isWrong ? Color.black : Color.white)
                .padding(.horizontal, 26)
                .frame(maxWidth: .infinity, minHeight: 86, maxHeight: 86, alignment: .leading)
                .background(isRight ? Theme.Palette.good : isWrong ? Theme.Palette.danger : Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 30, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .allowsHitTesting(!isOver)
        .accessibilityValue(isRight ? "Right" : isWrong ? "Wrong" : "")
    }
}
