/*
 * ToolWords.swift — which tools a model with a small context sees: the ones every chat has, and
 * those the user's own words bring along. Words are compared whole: "photosynthesis" isn't a
 * photo, "information" no form to fill in, "how coffee cools" no way to the café.
 */

import Foundation

public enum ToolWords {
    /// A word counts with its plural, one that ends in "*" with everything that starts like it,
    /// one that starts with "." wherever it stands (the end of a file's name).
    private static let groups: [(prefixes: [String], words: [String])] = [
        (["browser_"], ["browser", "website", "web site", "web page", "webpage", "click*", "log in", "log into", "login", "sign in", "fill in", "fill out", "form", "scroll*", "screenshot"]),
        (["github_"], ["github", "repo", "repository", "pull request", "pr", "issue", "commit*", "push", "pushed", "clone", "cloned", "branch"]),
        (["ssh_"], ["computer", "pc", "server", "mac", "macbook", "ssh", "terminal", "command", "laptop", "desktop", "windows"]),
        (["pc_agent_"], ["claude code", "codex", "gemini cli", "aider", "coding agent", "agent", "pc", "computer", "laptop", "repo", "repository"]),
        (["calendar_"], ["calendar", "meeting", "event", "schedule*", "scheduling", "appointment", "agenda", "today", "tomorrow", "this week", "brief", "briefing", "busy", "free time"]),
        (["reminders_"], ["remind*", "todo", "to do", "task", "due", "brief", "briefing", "errand"]),
        (["list_files", "read_file", "write_file", "edit_file", "delete_file"], ["file", "workspace", "folder", "document", "save", "saved", "saving", ".md", ".txt", ".py", ".csv", ".json", "write it", "edit", "edited", "editing"]),
        (["run_javascript"], ["javascript", "js", "node"]),
        (["alarm_", "timer_"], ["alarm", "timer", "wake me", "wake up", "countdown", "count down", "snooze*"]),
        (["scan_"], ["scan", "scanned", "scanning", "paper", "letter", "receipt", "document", "invoice", "bill", "camera"]),
        (["translate_"], ["translat*", "language", "in english", "into english", "what does this say"]),
        (["search_photos"], ["photo", "photograph", "screenshot", "picture", "receipt", "ticket", "password", "code", "find"]),
        (["find"], ["find", "search my", "earlier", "last time", "recording", "my notes", "my files", "my chats", "which chat", "other chat", "we talked", "we said", "i said", "i wrote", "you said", "you told"]),
        (["forget"], ["forget*", "forgot", "remember*", "memory", "no longer"]),
        (["quiz_"], ["quiz", "quizzes", "test me", "flash card", "flashcard"]),
        (["app_"], ["the app", "this app", "setting", "turn on", "turn off", "switch on", "switch off", "dark mode", "light mode", "rename*", "archive*", "delete this chat", "undo", "go to", "take me to", "open my", "open the"]),
        (["profile_"], ["profile", "the app", "this app", "home page", "make it look", "look like", "theme", "redesign*", "add a page", "add a button", "colours", "colors"]),
        (["widget_"], ["widget", "home screen", "lock screen"]),
        (["make_song"], ["song", "music", "sing", "sings", "singing", "tune", "melody", "jingle", "lullaby", "lyrics", "ballad", "anthem"]),
        (["generate_image"], ["image", "picture", "photo", "photograph", "draw", "drawn", "drawing", "painting", "logo", "illustrat*", "poster", "wallpaper", "icon"]),
        (["run_shortcut"], ["shortcut", "light", "lamp", "music", "play", "message", "text", "home", "thermostat", "focus"]),
        (["weather"], ["weather", "rain", "rainy", "raining", "snow", "snowy", "snowing", "forecast", "temperature", "umbrella", "sunny", "windy", "how hot", "how cold", "how warm", "sunrise", "sunset", "outside", "brief", "briefing"]),
        (["places_", "directions"], ["near", "nearby", "nearest", "directions", "route", "map", "how far", "how long to", "get to", "get there", "get from", "drive", "driving", "walk", "walking", "transit", "bus", "train",
                                     "restaurant", "cafe", "café", "coffee shop", "coffee place", "coffee house", "get coffee", "get a coffee", "grab a coffee", "for coffee", "for a coffee", "good coffee", "best coffee",
                                     "hotel", "pharmacy", "supermarket", "gas station", "petrol", "parking", "address", "place to", "places"]),
        (["contacts_", "message_", "email_"], ["contact*", "phone number", "s number", "email*", "e mail", "mail", "message*", "text", "sms", "write to", "reply to", "send", "sent"]),
    ]

    /// The names of `tools` that fit what the user said so far. More words only ever add some:
    /// a model on the phone reads its tools before the whole chat, so they should hardly change.
    public static func fitting(_ tools: [String], said: [String]) -> Set<String> {
        let raw = said.joined(separator: "\n").lowercased()
        let words = said.map { $0.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init) }
        let line = " " + words.map { $0.joined(separator: " ") }.joined(separator: " | ") + " ", all = Set(words.joined())
        func says(_ word: String) -> Bool {
            if word.hasPrefix(".") { return raw.contains(word) }
            if word.hasSuffix("*") { let start = word.dropLast(); return all.contains { $0.hasPrefix(start) } }
            let forms = [word, word + "s", word + "es"] + (word.hasSuffix("y") ? [word.dropLast() + "ies"] : [])
            return word.contains(" ") ? forms.contains { line.contains(" " + $0 + " ") } : forms.contains { all.contains($0) }
        }
        var known: [Int: Bool] = [:]
        return Set(tools.filter { name in
            guard let g = groups.firstIndex(where: { $0.prefixes.contains(where: name.hasPrefix) }) else { return true }
            if let k = known[g] { return k }
            let fits = groups[g].words.contains(where: says)
            known[g] = fits
            return fits
        })
    }
}
