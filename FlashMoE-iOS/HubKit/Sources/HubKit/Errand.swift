import Foundation

/// Messages that ask the app to make or do something ("make a website", "wake me at 7",
/// "draw a fox"). The web has no answer to those, so from Search they go to the model with
/// its tools instead.
public enum Errand {
    public static func isAsked(_ message: String) -> Bool {
        if Building.isAsked(message) || Teaching(message) != nil { return true }
        let said = message.replacingOccurrences(of: "’", with: "'")
        return said.split(whereSeparator: { ".!?\n;".contains($0) }).prefix(4).contains { asks(String($0)) }
    }

    private static func asks(_ sentence: String) -> Bool {
        let own = sentence.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "-" || $0 == "'") }).map(String.init)
        var w = own.map { $0.lowercased() }, k = 0
        // "hey, can you please ..."
        while k < w.count {
            if let p = polite.first(where: { w[k...].starts(with: $0) }) { k += p.count } else { break }
        }
        if w[k...].starts(with: ["i", "want"]) || w[k...].starts(with: ["i", "need"]) { k += 1 }
        let names = Array(own.dropFirst(k))
        w = Array(w.dropFirst(k))
        guard let verb = w.first else { return false }
        let rest = w.dropFirst(), near = Set(rest.prefix(9))
        func has(_ s: Set<String>) -> Bool { !near.isDisjoint(with: s) }

        if k == 0 || !["what", "how"].contains(verb), questions.contains(verb), !(verb == "what's" || verb == "what" || verb == "do" || verb == "when" || verb == "am" || verb == "show") { return false }
        switch verb {
        case "remind", "wake", "draw", "sketch", "doodle", "plot", "paint", "illustrate", "visualize", "visualise", "rewrite", "rephrase", "reword", "proofread", "translate", "calculate", "scan":
            return !rest.isEmpty
        case "write", "draft", "compose":
            return !rest.isEmpty
        case "summarise", "summarize", "shorten", "fix", "improve":
            return has(["this", "these", "my"])
        case "set", "start", "cancel", "stop", "snooze", "change", "delete", "turn":
            return has(clock) || has(["widget"]) || (verb == "turn" && has(["on", "off", "up", "down"]))
        case "add", "put", "schedule", "book", "create", "make", "new", "generate", "design", "give", "want", "need", "show", "find", "check", "read", "open", "edit", "do", "what", "what's", "when", "am":
            if has(["my"]) && has(mine) { return true }
            if ["add", "put", "schedule", "create", "make", "new"].contains(verb), has(["calendar", "reminder", "reminders", "alarm", "timer", "appointment"]) { return true }
            guard ["create", "make", "generate", "design", "give", "want", "need"].contains(verb) else { return false }
            // "make a logo", but not "make a picture frame"
            for (i, x) in w.enumerated().dropFirst().prefix(8) {
                if ["for", "about", "with", "from", "that", "to"].contains(x) { return false }
                if songs.contains(x), ["create", "make", "generate"].contains(verb) { return !(i + 1 < w.count && ["list", "title", "name", "book"].contains(w[i + 1])) }
                if pictures.contains(x) { return !(i + 1 < w.count && ["frame", "book", "size", "format", "file", "editor"].contains(w[i + 1])) }
            }
            return false
        case "send", "text", "message", "email", "e-mail", "call":
            guard let next = rest.first else { return false }
            if verb == "send" { return true }
            return people.contains(next) || (names.count > 1 && names[1].first?.isUppercase == true && names[1].dropFirst().contains { $0.isLowercase } && names.count > 2)
        case "quiz", "test":
            return rest.first == "me"
        case "remember", "forget":
            return ["that", "my", "i", "i'm", "to"].contains(rest.first ?? "")
        case "run", "code", "program", "debug":
            return has(["this", "a", "my", "the", "some"]) && has(["code", "script", "program", "function", "python", "javascript", "shortcut"])
        default:
            return false
        }
    }

    static let polite: [[String]] = [
        ["can", "you"], ["could", "you"], ["would", "you"], ["will", "you"], ["can", "u"], ["i", "want", "you", "to"], ["i", "need", "you", "to"],
        ["i'd", "like", "you", "to"], ["go", "ahead", "and"], ["help", "me"], ["let's"], ["lets"],
        ["hey"], ["hi"], ["hello"], ["ok"], ["okay"], ["so"], ["now"], ["then"], ["and"], ["also"], ["please"], ["just"], ["quickly"], ["yo"], ["cool"], ["thanks"], ["great"],
    ]
    private static let questions: Set<String> = ["what", "what's", "how", "why", "who", "who's", "where", "where's", "when", "which", "is", "are", "does", "did", "do", "should", "was", "am", "show"]
    private static let clock: Set<String> = ["alarm", "alarms", "timer", "timers", "reminder", "reminders", "countdown"]
    private static let mine: Set<String> = ["calendar", "schedule", "agenda", "reminders", "reminder", "alarms", "alarm", "timer", "contacts", "photos", "files", "workspace", "widget",
                                            "computer", "pc", "to-do", "todo", "list", "meetings", "appointments", "repo", "repository"]
    private static let pictures: Set<String> = ["picture", "pictures", "image", "images", "photo", "drawing", "illustration", "logo", "poster", "wallpaper", "icon", "sticker", "avatar",
                                                "painting", "sketch", "portrait", "diagram", "flowchart", "chart",
                                                "svg", "graph", "drawings", "icons", "doodle", "diagrams", "charts", "graphs", "infographic", "histogram", "animation", "pictogram", "mindmap"]
    private static let songs: Set<String> = ["song", "songs", "jingle", "lullaby", "melody"]
    private static let people: Set<String> = ["my", "mum", "mom", "dad", "him", "her", "them", "everyone", "the"]
}
