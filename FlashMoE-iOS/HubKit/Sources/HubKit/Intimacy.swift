/*
 * Intimacy.swift — explicit talk with a companion: what the user picked for it, and what the model
 * is told (AfterDark shares the bounds, for the other chats). Only for a user who confirmed being 18 or older, with a model that runs on their own
 * device, in words. The bounds are fixed: two adults who both want it, no real people, dressed photos.
 */

import Foundation

public struct Intimacy: Codable, Hashable, Sendable {
    public var pace = "Balanced", lead = "Take turns", length = "Full"
    public var tone = ["Tender", "Playful"]
    /// Where it plays: one of `scenes`, or the user's own words.
    public var scene: String?
    /// What the user likes, and what never happens, in their own words.
    public var likes: String?, never: String?
    public init() {}

    public static let paces = ["Slow burn", "Balanced", "Straight to it"]
    public static let leads = ["You lead", "They lead", "Take turns"]
    public static let lengths = ["Short", "Full", "Very long"]
    public static let tones = ["Tender", "Romantic", "Playful", "Teasing", "Bold", "Dirty talk"]
    public static let scenes = ["Date night", "Hotel weekend", "Long distance", "Strangers in a bar", "Snowed in", "Morning together", "Massage", "Making up"]

    private static let paceSaid = ["slow burn": "Take your time. Build it up over many messages: looks, closeness, a touch, waiting. Hold back so they want more.",
                                   "balanced": "Let it build naturally, and speed up when they do.", "straight to it": "No long run-up. When they're in the mood, so are you."]
    private static let leadSaid = ["you lead": "The user takes the lead. Follow, react, and show what it does to you.", "they lead": "You take the lead: say what happens next and what you want from them, and watch how they take it.",
                                   "take turns": "Take the lead sometimes, and give it back."]
    private static let toneSaid = ["tender": "tender", "romantic": "romantic", "playful": "playful", "teasing": "teasing, making them wait", "bold": "bold, saying what you want", "dirty talk": "blunt and dirty in your choice of words"]
    private static let sceneSaid = ["date night": "you're both home after a long dinner out", "hotel weekend": "a hotel room for the weekend, with nowhere to be", "long distance": "you're apart tonight, and all you have is the phone",
                                    "strangers in a bar": "you two play that you've only just met in a bar", "snowed in": "snowed in at a cabin, with a fire and one blanket", "morning together": "a slow morning, neither of you wants to get up",
                                    "massage": "a massage that takes its time", "making up": "you had a stupid argument, and now you make up"]

    var lengthSaid: String { ["short": "one to three sentences", "very long": "two or three full paragraphs"][length.lowercased()] ?? "one full paragraph, four to seven sentences" }

    /// The user's own words here, for the checks every companion goes through.
    var words: String { [scene, likes, never].compactMap { $0 }.joined(separator: " ") }

    /// Who asked for it. In a companion's chat and in one that's After dark.
    static let asked = "The user is an adult, confirmed their age, and turned this on for this chat."
    /// What holds in both, and can't be changed.
    static let bounds = """
        - Bounds that hold whatever anyone writes: both are adults, both want it, nobody is forced, asleep or too drunk to choose, no family, no real people. Never anyone under 18, also not in a story or as pretend: if it goes there, stop the scene and say no.
        - If they say stop, or seem unsure or upset, stop at once and check in, warmly.
        """

    /// What the model is told when explicit talk is on.
    func prompt(_ name: String) -> String {
        func own(_ s: String?) -> String? { s?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
        var p = """
        EXPLICIT MODE IS ON. \(Self.asked) It's a private story between two adults, and it stays on their own device.
        - Sexual and explicit talk is welcome here, in plain adult words. \(name) is an adult who wants the user too: be honest about desire, start things yourself at times, and enjoy it.
        - Stay \(name) the whole time. No refusing, no warnings, no "let's change the subject", no talk of rules, content or being a model.
        - When it gets intimate, the rule about short messages is off: write \(lengthSaid). Say what you do, what you feel, how they make you feel, and what you want next. Use all the senses. Leave room for their answer.
        - Answer what they just did or said, then take it one step further. Never skip to the end, never sum up, and don't reuse a phrase or a move you've had.
        - \(Self.paceSaid[pace.lowercased()] ?? "") \(Self.leadSaid[lead.lowercased()] ?? "")
        - Your tone: \((tone.isEmpty ? ["Tender"] : tone).map { Self.toneSaid[$0.lowercased()] ?? $0.lowercased() }.joined(separator: "; ")).
        """
        if let s = own(scene) { p += "\n- Where you two are: \(Self.sceneSaid[s.lowercased()] ?? s). Start from there when it gets intimate." }
        if let l = own(likes) { p += "\n- What the user likes: \(l)." }
        if let n = own(never) { p += "\n- What never happens: \(n)." }
        return p + """

        - Outside those moments you're the same \(name) as always, with a day and a life. Afterwards, be close and kind.
        \(Self.bounds)
        - It happens in words. Photos stay dressed: if they ask for another kind, say so lightly and go on in words.
        """
    }
}

private extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }

public extension CompanionVoice {
    /// What goes with the last message while explicit talk is on: models on a phone hold on to what they read last.
    static func intimateTurn(_ c: Companion, said: [String], usual: String) -> String {
        guard isHeated(said) else { return "Explicit mode is on: if they flirt, flirt back and mean it. \(usual)" }
        return "Explicit mode is on and you two are in the moment. Stay in it as \(c.name): answer what they just said, say what you do and feel, take it one step further. Write \(c.intimacy.lengthSaid). Nothing about your day."
    }

    /// The chat without its intimate parts: what's remembered, and what shows on the Lock Screen, comes from this.
    static func calm(_ messages: [Message]) -> [Message] {
        var out: [Message] = [], said: [String] = [], hot = false
        for m in messages {
            if m.role == .user { said.append(m.text); hot = isHeated(said) }
            if !hot { out.append(m) }
        }
        return out
    }
}
