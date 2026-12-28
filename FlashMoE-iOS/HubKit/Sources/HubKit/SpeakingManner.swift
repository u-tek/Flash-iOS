/*
 * SpeakingManner.swift: how the lively voice says a sentence. The voice has measured controls for chatty,
 * hesitant, lively, happy and calm; this sets them from what the person just said and from the
 * sentence itself. It moves a step at a time, so a voice doesn't jump from sad to cheerful.
 */

import Foundation

public struct SpeakingManner: Sendable, Hashable {
    /// Doses by the voice's own names. All stay well inside what its makers measured as safe.
    public var controls: [String: Double]

    public init(_ controls: [String: Double] = [:]) { self.controls = controls.filter { $0.value != 0 } }

    static let chatty = "delivery.conversational", hesitant = "disfluency.disfluent", lively = "expressive.expressive"
    static let pace = "delivery.tempo", whisper = "delivery.whisper"
    static let happy = "emotions.happy", sad = "emotions.sad", calm = "emotions.serene"

    /// Reading a text aloud: natural, without a mood.
    public static let reading = SpeakingManner([chatty: 1, lively: 2])

    public enum Mood: String, Sendable { case even, glad, low, tense, quiet }

    /// What the words of someone talking sound like. Only what's plain to hear; else `even`.
    public static func mood(of said: String) -> Mood {
        let t = " " + said.lowercased().replacingOccurrences(of: "’", with: "'").map { $0.isLetter || $0.isNumber || $0 == "'" ? String($0) : " " }.joined()
            .split(separator: " ").joined(separator: " ") + " "
        func has(_ list: [String]) -> Bool { list.contains { t.contains(" " + $0 + " ") } }
        // "I'm not sad", "never been so happy": the word before turns it round or doesn't
        func says(_ list: [String]) -> Bool {
            list.contains { w in
                guard let r = t.range(of: " " + w + " ") else { return false }
                let before = t[..<r.lowerBound].split(separator: " ").suffix(2)
                return !before.contains { ["not", "isn't", "aren't", "wasn't", "don't", "didn't", "no", "without"].contains($0) }
            }
        }
        if has(["whisper", "speak quietly", "talk quietly", "keep your voice down", "keep it down", "be quiet", "is asleep", "are asleep", "is sleeping", "are sleeping"]) { return .quiet }
        if says(["died", "passed away", "funeral", "heartbroken", "broke up", "dumped me", "i'm sad", "so sad", "feel sad", "feeling sad", "crying", "cried", "lonely", "miss him",
                 "miss her", "depressed", "exhausted", "i'm tired", "so tired", "worn out", "feel awful", "feel terrible", "feel bad", "bad day", "rough day", "hard day", "got fired",
                 "lost my job", "i failed", "didn't get the job", "hopeless", "i give up", "hurts"]) { return .low }
        if says(["stressed", "anxious", "nervous", "worried", "panicking", "panic", "scared", "afraid", "overwhelmed", "freaking out", "can't sleep", "angry", "furious", "annoyed", "frustrated"]) { return .tense }
        if says(["amazing", "awesome", "so happy", "i'm happy", "excited", "can't wait", "i won", "we won", "i passed", "got the job", "guess what", "best day", "love it", "love this",
                 "haha", "hahaha", "that's hilarious", "so funny", "so good", "fantastic", "incredible", "yay", "yes yes", "it worked", "it works", "finally did it", "i did it", "we did it"]) { return .glad }
        return .even
    }

    /// How to say `sentence`, after the person said `said`. `last`: how the sentence before it was said.
    public static func talking(_ sentence: String, after said: String, last: SpeakingManner? = nil) -> SpeakingManner {
        var c: [String: Double]
        switch mood(of: said) {
        case .even: c = [chatty: 2.5, lively: 3]
        case .glad: c = [chatty: 2.5, lively: 5, happy: 2.5, pace: 0.3]
        case .low: c = [chatty: 2, lively: 0.5, calm: 2.5, sad: 1, pace: -0.35]
        case .tense: c = [chatty: 2, lively: 1, calm: 3, pace: -0.25]
        case .quiet: c = [chatty: 2, calm: 2, whisper: 0.8, pace: -0.2]
        }
        let words = sentence.lowercased().split { !($0.isLetter || $0 == "'" || $0 == "’") }.map(String.init)
        let first = words.first ?? ""
        // thinking out loud
        if ["hmm", "hm", "well", "um", "uh", "er"].contains(first) || sentence.contains("…") || sentence.contains("...") { c[hesitant] = 3 } else { c[hesitant] = 1 }
        let isLow = c[calm] != nil
        if !isLow {
            if sentence.contains("!") { c[lively, default: 0] += 2; c[happy] = max(c[happy] ?? 0, 1.5) }
            if ["ha", "haha", "wow", "yay", "ooh", "congratulations", "congrats", "nice"].contains(first) { c[happy] = max(c[happy] ?? 0, 2.5) }
            if ["sorry", "unfortunately"].contains(first) || sentence.lowercased().contains("i'm sorry") { c[happy] = nil; c[calm] = 1.5; c[lively] = 1.5 }
        }
        guard let last else { return SpeakingManner(c) }
        // two thirds of the way from how the last one was said
        var out: [String: Double] = [:]
        for k in Set(c.keys).union(last.controls.keys) {
            let a = last.controls[k] ?? 0, b = c[k] ?? 0, v = ((a + (b - a) * 2 / 3) * 100).rounded() / 100
            if abs(v) >= 0.05 { out[k] = v }
        }
        return SpeakingManner(out)
    }

    /// Joins sentences too short to say well on their own ("Oh!") with the one after them. A piece has
    /// at least `least` words, but the last one may be shorter: nothing comes after it.
    public static func joined(_ next: [String], least: Int = 5) -> (piece: String, taken: Int)? {
        guard var piece = next.first else { return nil }
        var taken = 1
        while piece.split(separator: " ").count < least, taken < next.count {
            piece += " " + next[taken]
            taken += 1
        }
        return (piece, taken)
    }

    /// A piece this short waits for the next one while there's more to come.
    public static func isShort(_ piece: String, least: Int = 5) -> Bool { piece.split(separator: " ").count < least }
}
