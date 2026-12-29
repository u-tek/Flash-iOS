/*
 * LearnSign.swift — a photo of something written, on the Learn page: a menu, a sign. The phone reads it itself, the words
 * they know are underlined, and any word can be tapped and kept. The photo stays with the language, on the phone.
 */

import HubKit
import ImageIO
import Observation
import SwiftUI
import Vision

@MainActor @Observable
final class LearnSign: LearnExercise {
    /// A word where it stands: 0 to 1 from the upper left of the picture.
    struct Word: Identifiable, Sendable {
        let id: Int
        let entry: LanguageWord
        let box: CGRect
        /// The line it's in.
        let line: String
    }
    @ObservationIgnored private unowned let desk: LearnDesk
    let round = LearnRound(LanguageStep("read"))
    private(set) var image: UIImage?
    private(set) var words: [Word] = []
    private(set) var picked: Int?
    /// The words that were known when it was read.
    private(set) var known: Set<LanguageItem> = []
    @ObservationIgnored private var lines: [String] = []
    @ObservationIgnored private let id: UUID
    @ObservationIgnored private let at: Date
    @ObservationIgnored private let file: String
    @ObservationIgnored private let isOld: Bool
    /// The picture as it came, until it's written down.
    @ObservationIgnored private var data: Data?
    @ObservationIgnored private var work: Task<Void, Never>?

    init?(_ desk: LearnDesk, photo: Data) {
        guard desk.study != nil else { return nil }
        self.desk = desk; data = photo; isOld = false; at = Date()
        let id = UUID()
        self.id = id; file = "photo-\(id.uuidString).jpg"
    }
    init?(_ desk: LearnDesk, _ e: LearnEvent) {
        guard desk.study != nil, !e.file.isEmpty else { return nil }
        self.desk = desk; isOld = true; id = e.id; at = e.at; file = e.file
    }

    private var url: URL { LearnStore.shared.folder.appendingPathComponent(file) }
    var screen: LanguageScreen { LanguageScreen(text: String(lines.joined(separator: "\n").prefix(1500)), focus: word?.entry.text ?? "", isOutside: true) }
    var word: Word? { picked.flatMap { p in words.first { $0.id == p } } }
    var goesOn: Bool { false }
    func goOn() {}

    func begin() {
        guard let s = desk.study, image == nil else { return }
        let given = data, url = url, short = s.pack.short
        desk.thinks(true)
        desk.say([LearnPart("Let me see.")])
        work = Task {
            let (seen, found) = await Task.detached(priority: .userInitiated) { () -> (UIImage?, [Line]) in
                guard let d = given ?? (try? Data(contentsOf: url)), let c = Self.upright(d) else { return (nil, []) }
                let i = UIImage(cgImage: c)
                if given != nil { try? i.jpegData(compressionQuality: 0.85)?.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
                return (i, Self.read(c, short))
            }.value
            guard !Task.isCancelled else { return }
            desk.thinks(false)
            data = nil
            lines = found.map(\.text)
            var out: [Word] = []
            for l in found {
                for p in s.seen(l.text) where p.word != nil && p.text.contains(where: s.pack.way.has) {
                    let r = p.piece.range
                    guard r.upperBound <= l.boxes.count, r.lowerBound < r.upperBound else { continue }
                    let box = l.boxes[r].reduce(CGRect.null) { $0.union($1) }
                    if let w = p.word, !box.isNull, box.width > 0 { out.append(Word(id: out.count, entry: w, box: box, line: l.text)) }
                }
            }
            known = Set(out.map(\.entry.item).filter { s.known($0).isKnown })
            withAnimation(Theme.Motion.page) { image = seen; words = out }
            if !isOld { desk.note(self) }
            guard !out.isEmpty else { desk.say([LearnPart("There’s nothing on it I can read in \(s.pack.name).")]); return }
            let n = known.count
            desk.say([LearnPart("You know \(n == 0 ? "none" : n == Set(out.map(\.entry.item)).count ? "all" : LearnCount.words(n)) of these.")])
        }
    }

    // MARK: reading it

    private struct Line: Sendable { var text: String, boxes: [CGRect] }

    /// The right way up and no larger than it has to be.
    nonisolated private static func upright(_ d: Data) -> CGImage? {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2400] as CFDictionary)
    }

    /// The lines on it, with a place for every letter. On the phone.
    nonisolated private static func read(_ c: CGImage, _ short: String) -> [Line] {
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = .accurate
        r.usesLanguageCorrection = true
        let own = ((try? r.supportedRecognitionLanguages()) ?? []).filter { $0.hasPrefix(short) }
        if own.isEmpty { r.automaticallyDetectsLanguage = true } else { r.recognitionLanguages = own }
        try? VNImageRequestHandler(cgImage: c).perform([r])
        return (r.results ?? []).compactMap { o in
            guard let t = o.topCandidates(1).first else { return nil }
            let s = t.string
            let boxes = s.indices.map { i -> CGRect in
                let b = (try? t.boundingBox(for: i..<s.index(after: i)))?.boundingBox ?? o.boundingBox
                return CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)
            }
            return Line(text: s, boxes: boxes)
        }
    }

    // MARK: tapping

    func tap(_ w: Word) { picked = w.id; desk.points(at: w.entry) }
    func tap(_ act: String) {
        guard act == "keep", let w = word else { return }
        desk.keeps(w.entry, WordsMet(.sign, of: id.uuidString, sentence: w.line, isPrivate: false))
    }

    var event: LearnEvent? {
        guard !words.isEmpty else { return nil }
        let title = lines.first { l in words.contains { $0.line == l } } ?? words[0].entry.text
        return LearnEvent(id: id, .photo, String(title.prefix(24)), text: lines.joined(separator: "\n"), file: file, at: at)
    }
    func hush() { LearnVoice.stop() }
    func rest() {
        hush()
        if image == nil { work?.cancel(); desk.thinks(false) }
        // nothing on it: nothing is kept of it
        if !isOld, words.isEmpty { let u = url; Task.detached { try? FileManager.default.removeItem(at: u) } }
    }
    func wake() { if image == nil { begin() } }

    func left() -> AnyView? {
        guard let w = word?.entry else { return nil }
        return AnyView(VStack(spacing: Theme.Space.m) {
            LearnGlyphs(text: w.text, most: 190)
            LearnMeaning(reading: w.reading, meaning: w.meanings.prefix(3).joined(separator: ", "))
        }.id(w.text).transition(.opacity))
    }
    func board(_ place: LearnPlace) -> AnyView { AnyView(LearnSignBoard(it: self)) }
}

private struct LearnSignBoard: View {
    let it: LearnSign
    private var desk: LearnDesk { .shared }

    var body: some View {
        GeometryReader { g in
            if let i = it.image, i.size.width > 0, i.size.height > 0 {
                let f = min((g.size.width - 32) / i.size.width, (g.size.height - 12) / i.size.height), w = i.size.width * f, h = i.size.height * f
                Image(uiImage: i).resizable()
                    .frame(width: w, height: h)
                    .overlay(alignment: .topLeading) {
                        ForEach(it.words) { place($0, w, h) }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    .frame(width: g.size.width, height: g.size.height)
                    .transition(.opacity)
            }
        }
    }

    /// A word where it stands on a picture this large; the ones they know have her line under them.
    private func place(_ word: LearnSign.Word, _ w: CGFloat, _ h: CGFloat) -> some View {
        let b = word.box, wide: CGFloat = max(18, b.width * w), tall: CGFloat = max(18, b.height * h), isKnown = it.known.contains(word.entry.item) || desk.has(word.entry)
        return Color.clear
            .overlay(alignment: .bottom) { if isKnown { Capsule().fill(LearnLook.hers(desk.pack)).frame(height: 3).offset(y: 3) } }
            .frame(width: wide, height: tall)
            .modifier(MaybeSpot(id: word.id == it.picked ? "picked" : nil))
            .contentShape(Rectangle())
            .onTapGesture { it.tap(word) }
            .accessibilityElement().accessibilityLabel(word.entry.text).accessibilityAddTraits(.isButton)
            .offset(x: b.minX * w, y: b.minY * h)
    }
}
