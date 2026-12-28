/*
 * Sealing.swift — where a chat may go. Everything that sends something, or hands a chat's words
 * on, asks the one function here.
 *
 * A sealed chat stays between the user, this phone and their own PC. It's the user's switch: the
 * app and its models can close it, never open it (AppGuard).
 */

import Foundation

public enum Sealing {
    /// What's about to happen with a chat's words.
    public enum Act: Equatable, Sendable {
        /// A model reads them, there.
        case model(SentPlace)
        /// A picture is drawn from them, there.
        case picture(SentPlace)
        /// They're said aloud by a voice from there.
        case voice(SentPlace)
        /// A request goes out with them.
        case send(SentPlace)
        /// Its model is given this tool.
        case tool(String)
        /// Something of it is remembered. `open`: a cloud model can be told.
        case remember(open: Bool)
        /// The app hands them, or the chat's name, to another chat, a script or a routine by itself.
        case share
    }

    public static func may(_ sealed: Bool, _ act: Act) -> Bool {
        guard sealed else { return true }
        switch act {
        case .model(let p), .picture(let p), .voice(let p), .send(let p): return stays(p)
        case .tool(let name): return tools.contains(name)
        case .remember(let open): return !open
        case .share: return false
        }
    }

    /// The same for any chat. `dark`: it has been off Reserved (AfterDark). That one is sealed whatever its
    /// switch says, and nothing of it is drawn, remembered or told anywhere else, not even for private models.
    public static func may(_ sealed: Bool, dark: Bool, _ act: Act) -> Bool {
        guard dark else { return may(sealed, act) }
        switch act {
        case .model, .voice, .send: return may(true, act)
        case .tool(let name): return darkTools.contains(name)
        case .picture, .remember, .share: return false
        }
    }

    /// A page a sealed chat's model wrote, so that nothing in it can be fetched or sent.
    public static func closed(_ html: String) -> String {
        let rule = #"<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval'; style-src 'unsafe-inline'; img-src data: blob:; media-src data: blob:; font-src data:; form-action 'none'; frame-src 'none'; connect-src 'none'">"#
        if let h = html.range(of: #"<head(\s[^>]*)?>"#, options: [.regularExpression, .caseInsensitive]) { return String(html[..<h.upperBound]) + rule + String(html[h.upperBound...]) }
        if let h = html.range(of: #"<html(\s[^>]*)?>"#, options: [.regularExpression, .caseInsensitive]) { return String(html[..<h.upperBound]) + "<head>\(rule)</head>" + String(html[h.upperBound...]) }
        return "<!doctype html><html><head>\(rule)</head><body>\(html)</body></html>"
    }

    /// Said by whatever a sealed chat turned down.
    public static let word = "This chat is sealed."

    /// Another machine on the user's network isn't one of them: nothing says whose it is.
    private static func stays(_ p: SentPlace) -> Bool {
        switch p {
        case .phone, .pc: return true
        case .near, .cloud: return false
        }
    }

    /// The tools a sealed chat has: what the phone does by itself, and what leaves nothing behind
    /// that another chat would read. It's a list of what may, so something new doesn't until it has
    /// been thought about. Python and JavaScript could reach the internet from inside their page;
    /// calendars, reminders and drafts go to a service; a file in the workspace is read by any chat.
    /// (generate_image is asked for as `.picture`, by where pictures are made.)
    static let tools: Set<String> = [
        "list_files", "read_file", "delete_file",
        "calendar_events", "reminders_list", "contacts_search", "search_photos", "offline_lookup", "translate_text",
        "timer_start", "alarm_set", "alarm_list", "alarm_cancel",
        "app_find", "app_open", "app_set", "app_chat", "app_undo", "remember", "forget",
        // looks through what's on the phone, and never in another sealed chat (FindTool)
        "find",
        // what's learned from a private model is only ever read by one (SkillStore)
        "skill_save", "skill_read",
    ]

    /// The tools of a chat that's After dark: they look something up, and can't take its words along. None draws,
    /// films, builds, shares or keeps anything, and an alarm's name would be on the Lock Screen.
    static let darkTools: Set<String> = ["calendar_events", "reminders_list", "offline_lookup", "find", "app_find", "app_open"]
}
