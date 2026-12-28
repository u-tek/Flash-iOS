/*
 * MeaningModel.swift — turns a passage into numbers that say what it's about, with the small
 * language model iOS has for that. It runs on the phone and nothing is sent anywhere. Until iOS
 * has its files, Apple's older sentence vectors do it; without those, words alone find things.
 */

import Foundation
import HubKit
import NaturalLanguage

actor MeaningModel {
    static let shared = MeaningModel()

    /// Vectors of different kinds can't be compared.
    struct Kind: Equatable, Sendable {
        var id: String
        var dimension: Int
        /// Apple's older one, for as long as there's nothing better
        var isOlder = false
    }
    private enum Made { case passages(NLContextualEmbedding), sentences(NLEmbedding) }

    private var made: Made?
    private var kind: Kind?
    private var used = Date()
    /// when iOS was asked for the files, and whether it had none
    private var asked: Date?
    private var refused = false

    // MARK: getting it

    private static func passageModel() -> NLContextualEmbedding? { NLContextualEmbedding(language: own) ?? NLContextualEmbedding(script: .latin) }

    /// iOS could still get the files.
    var isMissing: Bool { asked == nil && Self.passageModel()?.hasAvailableAssets == false }

    /// Asks iOS for them. It keeps them for every app.
    func fetch() {
        guard isMissing, let m = Self.passageModel() else { return }
        asked = Date()
        made = nil
        kind = nil
        m.requestAssets { result, _ in
            let came = result == .available
            Task { await MeaningModel.shared.answered(came) }
        }
    }

    private func answered(_ came: Bool) {
        refused = !came
        guard came else { return }
        made = nil
        kind = nil
    }

    /// Loads it. nil: there's none now, or no room beside the chat's model.
    func open() -> Kind? {
        used = Date()
        if let kind { return kind }
        guard MemoryRoom.free > 400_000_000 else { return nil }
        if let m = Self.passageModel() {
            if m.hasAvailableAssets {
                if (try? m.load()) != nil { return keep(.passages(m), Kind(id: "\(m.modelIdentifier) \(m.revision)", dimension: m.dimension)) }
            } else if let a = asked, !refused, a.timeIntervalSinceNow > -600 {
                return nil   // on their way
            }
        }
        for l in [Self.own, NLLanguage.english] {
            guard let m = NLEmbedding.sentenceEmbedding(for: l) else { continue }
            return keep(.sentences(m), Kind(id: "sentences \(l.rawValue) \(m.revision)", dimension: m.dimension, isOlder: true))
        }
        return nil
    }
    var isOpen: Bool { made != nil }

    private func keep(_ m: Made, _ k: Kind) -> Kind { made = m; kind = k; return k }

    /// Out of memory again, once nobody has used it for a while.
    func rest(after seconds: Double = 45) {
        guard let m = made, -used.timeIntervalSinceNow >= seconds else { return }
        if case .passages(let p) = m { p.unload() }
        made = nil
        kind = nil
    }

    // MARK: using it

    /// What a search means; nil: only its words count.
    func sense(_ query: String) -> (kind: Kind, vector: [Float])? {
        guard query.count > 2, let k = open(), let v = vector(query) else { return nil }
        return (k, v)
    }

    /// One passage, as the middle of what its words mean there. nil: it's in a language the model doesn't know.
    func vector(_ text: String) -> [Float]? {
        used = Date()
        let t = Finding.plain(text)
        guard !t.isEmpty else { return nil }
        switch made {
        case nil: return nil
        case .sentences(let m)?: return m.vector(for: t).map { v in v.map { Float($0) } }
        // too long for it: what fits
        case .passages(let m)?: return pooled(t, m) ?? pooled(String(t.prefix(t.count / 2)), m)
        }
    }

    private func pooled(_ text: String, _ m: NLContextualEmbedding) -> [Float]? {
        guard !text.isEmpty, let l = Self.language(of: text, in: m), let r = try? m.embeddingResult(for: text, language: l) else { return nil }
        var sum = [Float](repeating: 0, count: m.dimension), n: Float = 0
        r.enumerateTokenVectors(in: text.startIndex..<text.endIndex) { v, _ in
            for i in 0..<min(v.count, sum.count) { sum[i] += Float(v[i]) }
            n += 1
            return true
        }
        return n > 0 ? sum.map { $0 / n } : nil
    }

    // MARK: languages

    /// The phone's.
    private static var own: NLLanguage {
        let l = Locale(identifier: Locale.preferredLanguages.first ?? "en").language
        guard let code = l.languageCode?.identifier else { return .english }
        if code == "zh" { return l.script?.identifier == "Hant" ? .traditionalChinese : .simplifiedChinese }
        return NLLanguage(rawValue: code)
    }

    /// A few words can look like another language: then it's read as the phone's own, or English,
    /// unless they're in another script.
    private static func language(of text: String, in m: NLContextualEmbedding) -> NLLanguage? {
        let known = m.languages
        if let l = NLLanguageRecognizer.dominantLanguage(for: text), known.contains(l) { return l }
        let letters = text.unicodeScalars.filter { $0.properties.isAlphabetic }, latin = letters.filter { $0.value < 0x250 || (0x1E00..<0x1F00).contains($0.value) }
        guard latin.count * 2 > letters.count || letters.isEmpty else { return nil }
        if known.contains(.english) { return known.contains(own) ? own : .english }
        return nil
    }
}
