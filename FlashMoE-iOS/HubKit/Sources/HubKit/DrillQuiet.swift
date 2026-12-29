/*
 * DrillQuiet.swift — "I can't talk right now": what the learner can't do in this visit, from the way they put it. What
 * needs it isn't offered until the visit ends or they say that they can again, and the teacher doesn't ask for it. English
 * only, as the other wishes are: in another language the model passes it on.
 */

import Foundation

extension LanguageWish {
    /// What can't be done, what can be done again, and what else was said. Nil: it isn't about that.
    /// `t`: small letters, only words and single spaces.
    static func quiet(_ t: String) -> (cannot: Set<LanguageNeed>, can: Set<LanguageNeed>, rest: String)? {
        // asking how to say it isn't saying it
        guard !matches(t, "^(how|what|what's|why|who|when|where)\\b|\\b(translate|mean|means|how do (i|you)|what (do|should|can|would) (i|you) say|say in)\\b") else { return nil }
        var rest = t.replacingOccurrences(of: "can not", with: "can't").replacingOccurrences(of: "\\b(cannot|cant)\\b", with: "can't", options: .regularExpression)
            .replacingOccurrences(of: "\\b(i'm|im|i am)\\b", with: "i'm", options: .regularExpression)
        var cannot = Set<LanguageNeed>(), can = Set<LanguageNeed>()
        let isTale = matches(rest, "\\b(story|scene|about)\\b")
        // where they'll be tomorrow says nothing about now
        let isOtherTime = matches(rest, "\\b(tomorrow|yesterday|later|will be|was|were|(?:next|last) (?:week|weekend|month|year|summer|winter|time|monday|tuesday|wednesday|thursday|friday|saturday|sunday))\\b")
        for w in phrases where matches(rest, w.text) {
            if w.isScene && isTale || w.isPlace && isOtherTime { continue }
            if w.isBack { can.formUnion(w.needs) } else { cannot.formUnion(w.needs) }
            if w.isDone { rest = rest.replacingOccurrences(of: "\\b(?:\(w.text))\\b" , with: " ", options: .regularExpression) }
        }
        cannot.subtract(can)
        guard !cannot.isEmpty || !can.isEmpty else { return nil }
        rest = rest.replacingOccurrences(of: "\\b(right now|at the moment|for now)\\b", with: " ", options: .regularExpression).split(separator: " ").joined(separator: " ")
        // only small words are left: nothing else was wished for
        if rest.split(separator: " ").allSatisfy({ small.contains(String($0)) }) { rest = "" }
        return (cannot, can, rest)
    }

    private static func matches(_ t: String, _ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
    private static let small: Set<String> = ["i", "i'm", "so", "and", "but", "now", "here", "please", "sorry", "today", "just", "because", "the", "a", "ok", "okay", "hey", "hi", "again", "it", "let's", "me", "my", "we", "is", "too", "at", "all", "really", "currently", "still"]

    private struct Phrase { let text: String, needs: Set<LanguageNeed>; var isBack = false, isDone = true, isScene = false, isPlace = false }
    /// `isDone`: it's taken out, so "talk" in "can't talk" isn't read as the talk that's asked for.
    private static let phrases: [Phrase] = {
        let voice: Set<LanguageNeed> = [.microphone], ear: Set<LanguageNeed> = [.voice], both: Set<LanguageNeed> = [.microphone, .voice], hand: Set<LanguageNeed> = [.finger]
        let not = "(?<!\\b(?:he|she|they|you|it|who|dog|cat|parrot) )(?:can't|couldn't|(?:not|un)(?: really)? (?:able|allowed) to|unable to|shouldn't|mustn't|won't|rather not|better not|not going to)(?: really)?"
        // "can't speak Chinese" is something else
        let end = "(?=$| (?:right now|now|here|today|out loud|aloud|loud|loudly|at the moment|at work|because|and|so|but|for|in the|in a|in public|on the|just|yet|please|sorry|this time|i'm|only|or|there|while|atm|something|anything|let's|lets|let|can|could|give|what|i|we|also|maybe|until|till|if|after|before|tonight|this (?:morning|afternoon|evening|week)|\\d+ min\\w*)\\b)"
        let place = "(?:the |a |my |an )?(?:\\w+ )?"
        // where they are, not where a story is
        let am = "(?:\\b(?:i'm|we're)(?: \\w+)?|\\b(?:sitting|stuck|standing)) "
        return [
            Phrase(text: "\\b(?:can|able to) (?:talk|speak|say things|say it) (?:again|now)|\\btalking is (?:fine|ok|okay)(?: again| now)?|\\b(?:i'm|we're) (?:alone|home|back home|at home)(?: again| now)|\\b(?:off|left) the (?:train|bus|metro|subway|plane)|\\bgot off(?: the \\w+)?", needs: both, isBack: true),
            Phrase(text: "\\b(?:can|able to) (?:listen|hear) (?:again|now)|\\bsound is (?:on|back)(?: again| now)?|\\b(?:got|have|found) my (?:headphones|earphones|earbuds|airpods)", needs: ear, isBack: true),
            Phrase(text: "\\b(?:can|able to) (?:write|draw) (?:again|now)|\\bboth hands(?: again| now)?|\\bhands are free(?: again| now)?", needs: hand, isBack: true),
            Phrase(text: "\\b\(not) (?:talk|speak|say (?:anything|things|it|words)|use (?:my|the) (?:voice|mic|microphone)|be loud|make (?:any )?(?:noise|sound))(?: (?:out loud|aloud|loudly))?\(end)", needs: voice),
            Phrase(text: "\\b(?:don't|dont|do not) want to (?:talk|speak)(?: out loud| aloud)?\(end)|\\bno (?:talking|speaking|speech|voice|mic|microphone)\\b|\\bwithout (?:talking|speaking|my voice|a mic|a microphone|the microphone)\\b", needs: voice, isDone: false),
            Phrase(text: "\\blet's not (?:talk|speak)\(end)|\\b(?:not|skip|skip the) (?:talking|speaking)\(end)", needs: voice, isDone: false),
            Phrase(text: "\\bcan't do (?:any |the )?(?:speaking|talking)(?: \\w+)?\(end)|\\b(?:don't|dont|do not|not)(?: really)? (?:feel like (?:talking|speaking)|in the mood (?:for talking|for speaking|to talk|to speak))\(end)|\\b(?:don't|dont|do not|stop|quit|no) (?:make|making|ask|asking) me (?:to )?(?:talk|speak|say (?:it|things|anything|words))(?: (?:out loud|aloud))?\(end)", needs: voice),
            Phrase(text: "\\b(?:not|nothing) (?:out loud|aloud|loud)\\b|\\b(?:there are |there's |too many )?people (?:are )?(?:around|listening(?! to)|watching me|can hear me)\\b|\\bmy voice (?:is|has) gone\\b", needs: voice),
            Phrase(text: "^(?:please )?(?:be quiet|quiet|silence|sh+|hush)(?: please| now)*$", needs: both),
            Phrase(text: "\\b(?:have to|need to|must|gotta|got to|should|supposed to) (?:be|stay|keep) (?:quiet|silent)|\\b(?:quiet|silent|hush) mode|\\bin silence|\\b(?:silently|quietly)", needs: voice),
            Phrase(text: "\(am)(?:on|in|at) \(place)(?:train|bus|metro|subway|underground|tube|tram|plane|office|queue|line|waiting room|cafe|café|restaurant|work|public)\\b|^(?:on|in) \(place)(?:train|bus|metro|subway|underground|tube|tram|plane)\\b|^(?:at work|in public)\\b|\\bpeople next to me", needs: voice, isPlace: true),
            Phrase(text: "\(am)(?:in|at) \(place)(?:library|meeting|class(?! \\d)|lecture|cinema|church|hospital|theatre|theater|concert)\\b|^(?:in|at) \(place)(?:library|meeting|class(?! \\d)|lecture)\\b", needs: both, isPlace: true),
            Phrase(text: "\\b(?:baby|kids|wife|husband|girlfriend|boyfriend|partner|roommate|everyone|everybody|someone|people|child|children|family|he|she|they)(?:'s| is| are)(?: already| all| still)? (?:asleep|sleeping)|\\bnext to me (?:is|are) (?:asleep|sleeping)", needs: both, isScene: true),
            Phrase(text: "\\blost my voice|\\bhave no voice|\\b(?:sore throat|my throat hurts)|\\b(?:mic|microphone)(?: is|'s)? (?:off|broken|not working|doesn't work)", needs: voice),
            Phrase(text: "\\b(?:text|typing) only|\\bonly (?:text|typing|type)|\\bjust (?:text|typing|type)|\\blet's type|\\b(?:i'll|i can only|can only) type|\\bby text", needs: voice),
            Phrase(text: "\\b\(not) (?:listen|hear(?: anything| you| sound| it)?|play (?:any )?(?:sound|audio)|use (?:any )?(?:sound|audio)|(?:have|turn) (?:the |my )?(?:sound|volume) on)\(end)", needs: ear),
            Phrase(text: "\\bno (?:sound|audio|listening|headphones|earphones|earbuds|airpods)\\b|\\bwithout (?:sound|audio|listening|headphones|earphones)\\b", needs: ear, isDone: false),
            Phrase(text: "\\b(?:sound|volume)(?: is|'s)? off|\\bon mute|\\bi'm muted|\\b(?:forgot|left|don't have|dont have|haven't got|lost) my (?:headphones|earphones|earbuds|airpods)", needs: ear),
            Phrase(text: "\\b\(not) (?:write|draw)(?: (?:by hand|with my finger))?\(end)|\\b(?:only )?(?:one|1) hand(?:ed)?(?: free| only)?|\\bhands? (?:is|are) (?:full|busy)|\\bhands full|\\bcan't use my (?:fingers?|hands?)|(?:\\bi'm |^)holding (?:the|a|my) \\w+", needs: hand),
            Phrase(text: "\\b(?:no|without) (?:writing|drawing|handwriting)\\b", needs: hand, isDone: false),
        ]
    }()

    /// For the model, while it holds.
    var told: String? {
        let words = [(LanguageNeed.microphone, "speak"), (.voice, "listen"), (.finger, "write by hand")].filter { cannot.contains($0.0) }.map(\.1)
        guard !words.isEmpty else { return nil }
        return "They can't \(words.joined(separator: " or ")) in this visit: offer nothing that needs it, don't ask them to\(cannot.contains(.microphone) ? " say anything aloud" : ""), and don't come back to it."
    }

    /// What a tool or the small text form calls it.
    static func needs(named s: String) -> Set<LanguageNeed> {
        switch s.lowercased().trimmingCharacters(in: .whitespaces) {
        case "talk", "speak", "say", "voice", "microphone": return [.microphone]
        case "listen", "hear", "sound", "audio": return [.voice]
        case "write", "draw", "handwriting": return [.finger]
        default: return []
        }
    }
}

public extension LanguageWish {
    /// In a few words, that it was understood. Empty: it wasn't about what they can or can't do just now.
    var taken: String {
        if cannot.contains(.microphone) { return cannot.contains(.voice) ? "Quietly, then." : "No talking, then." }
        if cannot.contains(.voice) { return "No sound, then." }
        if cannot.contains(.finger) { return "No writing, then." }
        return can.isEmpty ? "" : "Good."
    }
    /// It was about that and nothing else.
    var isOnlyQuiet: Bool { var w = self; w.cannot = []; w.can = []; return w.isEmpty && !(cannot.isEmpty && can.isEmpty) }
}
