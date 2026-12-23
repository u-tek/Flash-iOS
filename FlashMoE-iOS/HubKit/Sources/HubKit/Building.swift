/*
 * Building.swift — making websites, apps and games in a chat: what was asked for, what the
 * model is told, and getting the page's code out of what it writes.
 *
 * Two ways of writing, one result. Cloud models write files with their tools. Models on the
 * phone write the page straight into their reply, as one complete HTML file, and change it
 * with SEARCH/REPLACE blocks: that needs no tool definitions in a small context, nothing to
 * escape, and works with models that can't call tools at all. The app takes the code out of
 * the reply, opens the page, tries it (PageReport) and tells the model what broke.
 */

import Foundation

public enum Building {
    // MARK: What was asked

    /// Whether a message asks for something that runs in a page: a website, an app, a game.
    public static func isAsked(_ text: String) -> Bool {
        text.lowercased().split(whereSeparator: { ".!?\n;".contains($0) }).contains { asks(String($0)) }
    }

    /// Whether it asks for one more, not for changes to the one there is ("make another website").
    public static func isAnother(_ text: String) -> Bool {
        isAsked(text) && text.range(of: #"\b(another|a new|a different|a second|a separate|one more)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static let verbs: Set<String> = ["make", "making", "build", "building", "create", "creating", "code", "coding", "design", "designing", "develop",
                                             "generate", "program", "prototype", "want", "need", "write", "vibecode", "clone", "recreate", "do"]
    /// Things that are always pages, and ones that are when they're what is being made.
    private static let pages: Set<String> = ["website", "websites", "webpage", "webpages", "webapp", "homepage", "site", "app", "apps", "game", "games",
                                             "dashboard", "portfolio", "calculator", "quiz", "simulator", "simulation", "prototype", "mockup", "minigame",
                                             "tetris", "pong", "snake", "minesweeper", "sudoku", "blackjack", "solitaire", "flashcards", "storefront"]
    private static let pairs: Set<String> = ["web page", "web pages", "web site", "web app", "landing page", "home page", "html page", "html file", "single page",
                                             "product page", "sign-up page", "signup page", "login page", "tic tac", "to-do list", "todo list", "drum machine",
                                             "drawing board", "online shop", "online store", "web shop", "web store", "interactive page", "interactive map",
                                             "interactive chart", "interactive demo", "interactive timeline", "react component", "habit tracker", "color picker",
                                             "colour picker", "typing test", "piano keyboard"]
    /// "a logo for my website" asks for a logo.
    private static let turns: Set<String> = ["for", "on", "at", "in", "into", "from", "about", "to", "using", "like", "that", "which", "than", "where"]
    private static let same: Set<String> = ["clone", "copy", "version", "replica", "kind", "sort", "type", "prototype", "mockup"]
    /// "an app icon" asks for an icon.
    private static let after: Set<String> = ["plan", "icon", "icons", "logo", "name", "names", "idea", "ideas", "review", "reviews", "description", "store", "recommendation",
                                             "recommendations", "night", "day", "show", "list", "theory", "pass", "widget"]

    private static func asks(_ sentence: String) -> Bool {
        let w = sentence.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "-" || $0 == "'" || $0 == "’") }).map(String.init)
        // "how do I make a website?" wants to be told
        if let first = w.first, ["how", "what", "why", "which", "who", "when", "where", "is", "are", "does", "did", "should"].contains(first), !w.contains("me") { return false }
        for (i, v) in w.enumerated() where verbs.contains(v) {
            if v == "do", i + 1 < w.count, w[i + 1] == "you" || w[i + 1] == "i" { continue }
            var k = i + 1
            while k < w.count, k <= i + 12 {
                if k + 1 < w.count, pairs.contains(w[k] + " " + w[k + 1]) { return true }
                if pages.contains(w[k]), !(k + 1 < w.count && after.contains(w[k + 1])) { return true }
                if w[k] == "of", !same.contains(w[k - 1]) { break }
                if turns.contains(w[k]) || (w[k] == "with" && ["want", "need"].contains(v)) { break }
                k += 1
            }
        }
        return false
    }

    /// A short folder name out of what was asked: "a website for my bakery" → "bakery".
    public static func slug(_ text: String) -> String {
        let small: Set<String> = ["a", "an", "the", "my", "our", "your", "me", "us", "i", "you", "can", "could", "please", "hey", "hi", "for", "of", "and", "with", "that", "to",
                                  "in", "on", "it", "is", "just", "some", "new", "simple", "nice", "cool", "really", "good", "website", "web", "site", "page", "webpage",
                                  "want", "need", "like", "would", "ok", "okay", "so", "about", "where", "which", "single", "html", "file", "one"]
        func clean(_ s: String) -> [String] {
            s.lowercased().folding(options: .diacriticInsensitive, locale: nil)
                .split(whereSeparator: { !($0.isASCII && ($0.isLetter || $0.isNumber)) }).map(String.init)
        }
        let all = clean(text)
        let told = all.filter { !small.contains($0) && !verbs.contains($0) }
        let name = (told.isEmpty ? all.filter { !verbs.contains($0) && $0.count > 2 } : told).prefix(3).joined(separator: "-")
        return String((name.isEmpty ? "page" : name).prefix(32))
    }

    // MARK: What the model is told

    /// Where a chat's page is and what's in it, for a model that goes on with it.
    public struct Project: Sendable, Equatable {
        /// Its folder in the workspace ("Sites/bakery").
        public var folder: String
        /// Its files, the page itself first: name and size in bytes.
        public var files: [(name: String, bytes: Int)]
        public init(folder: String, files: [(name: String, bytes: Int)]) { self.folder = folder; self.files = files }
        public static func == (a: Project, b: Project) -> Bool {
            a.folder == b.folder && a.files.elementsEqual(b.files) { $0.name == $1.name && $0.bytes == $1.bytes }
        }
    }

    private static let look = """
    Make it look designed, not like a template: one clear idea that fits the subject, real names, words and prices instead of lorem ipsum, \
    a few colours that belong together, large confident headings, generous even spacing, readable contrast. \
    It has to work on a phone 390 px wide first and grow well to a wide screen. Every button and link does something.
    """

    private static let photos = """
    Photos: write <img src="images/sourdough-loaf.jpg" alt="Sourdough loaf on a wooden board">, or the same path in CSS. \
    The file doesn't have to exist: name it after what it shows, and the app finds a real photo of that on the internet and saves it there. \
    Never link pictures from other sites.
    """

    /// For models that write files with their tools.
    public static func toolGuidance(_ project: Project?, folder: String) -> String {
        var s = """
        Building: when the user asks for a website, app, game, dashboard or anything else that runs in a page, build it straight away. \
        Don't ask questions, describe a plan or offer options first; decide the name, words, colours and layout yourself.
        Write it with write_file into \(folder)/: index.html, style.css and app.js, linked by relative path, and more files when it needs them. \
        Plain HTML, CSS and JavaScript; a library from a CDN only when it saves a lot. Every file complete: nothing left out, no placeholders.
        \(photos)
        After you write, the app opens the page at phone size, presses its buttons and tells you what broke. \
        Change it with edit_file, not by writing whole files again, and go on until the app says it works.
        The user sees the page itself, live, next to the chat: never put its code in your reply. When it works, say in one or two sentences what you made.
        \(look)
        In the page, `await hub.ask(prompt)` returns an AI reply, `hub.storage.get(key)` / `set(key, value)` keep data between visits and `await hub.fetch(url)` loads live data without CORS limits.
        """
        if let p = project, !p.files.isEmpty {
            s += "\nMade in this chat so far, in \(p.folder)/: " + p.files.map { "\($0.name) (\(size($0.bytes)))" }.joined(separator: ", ")
                + ". Read what you need with read_file before you change it."
        }
        return s
    }

    /// For models that write the files into their reply, where the app takes them out.
    public static func replyGuidance(changing: Bool) -> String {
        if changing {
            return """
            You're changing the site the user has open. For each change, write one block like this:
            <<<<<<< SEARCH
            the exact lines to replace, copied from the file
            =======
            the new lines
            >>>>>>> REPLACE
            Copy just enough lines to find the place, exactly as they are. The app finds the file by itself. \
            Only when a file changes nearly everywhere, write it again whole instead, in a block that starts with its name (```css style.css).
            \(photos)
            After the blocks, say in one short sentence what changed. If the user only asks something, just answer.
            """
        }
        return """
        When the user asks for a website, app or game, build it straight away: no questions, no plan. Decide the name, words and colours yourself.
        Write its files whole, one after the other, each in its own code block that starts with its name: ```html index.html, then ```css style.css, \
        then ```js app.js when it needs a script. index.html links the other two. The app saves them and opens the site for the user.
        Plain HTML, CSS and JavaScript, no libraries. Finish everything: no placeholders, no comments that say what should go there.
        \(photos)
        \(look)
        After the files, say in one short sentence what you made.
        """
    }

    /// The site as it is, for a model that writes its changes into the reply.
    public static func shown(_ files: [(name: String, code: String)]) -> String {
        "The site as it is now:\n" + files.map { f in
            "\(f.name):\n```\(f.name.split(separator: ".").last.map(String.init) ?? "")\n\(f.code)\n```"
        }.joined(separator: "\n")
    }

    private static func size(_ n: Int) -> String { n < 1024 ? "\(n) bytes" : "\((n + 512) / 1024) KB" }
}
