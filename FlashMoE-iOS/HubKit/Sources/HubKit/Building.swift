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
    /// `designer`: it's for a model that makes slides and infographics as pages too.
    public static func isAsked(_ text: String, designer: Bool = false) -> Bool {
        text.lowercased().split(whereSeparator: { ".!?\n;".contains($0) }).contains { asks(String($0), designer) }
    }

    /// Whether a model was made for web pages and nothing else (CCORE's Web Coder).
    public static func isDesigner(_ model: String) -> Bool {
        model.lowercased().replacingOccurrences(of: " ", with: "-").contains("web-coder")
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

    private static let decks: Set<String> = ["presentation", "presentations", "slides", "slideshow", "deck", "infographic", "infographics", "page", "interface"]

    private static func asks(_ sentence: String, _ designer: Bool) -> Bool {
        let w = sentence.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "-" || $0 == "'" || $0 == "’") }).map(String.init)
        // "how do I make a website?" wants to be told
        if let first = w.first, ["how", "what", "why", "which", "who", "when", "where", "is", "are", "does", "did", "should"].contains(first), !w.contains("me") { return false }
        for (i, v) in w.enumerated() where verbs.contains(v) {
            if v == "do", i + 1 < w.count, w[i + 1] == "you" || w[i + 1] == "i" { continue }
            var k = i + 1
            while k < w.count, k <= i + 12 {
                if k + 1 < w.count, pairs.contains(w[k] + " " + w[k + 1]) { return true }
                if pages.contains(w[k]) || (designer && decks.contains(w[k])), !(k + 1 < w.count && after.contains(w[k + 1])) { return true }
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

    /// What kind of page it is: each is built differently.
    public enum Kind: String, CaseIterable, Sendable { case website, app, game, dashboard }

    public static func kind(_ text: String) -> Kind {
        let games: Set<String> = ["game", "games", "minigame", "tetris", "pong", "snake", "minesweeper", "sudoku", "blackjack", "solitaire", "wordle", "chess", "quiz", "platformer", "shooter", "tac", "tamagotchi"]
        let boards: Set<String> = ["dashboard", "chart", "charts", "graph", "graphs", "statistics", "analytics", "figures"]
        let apps: Set<String> = ["app", "apps", "webapp", "calculator", "tracker", "timer", "planner", "converter", "tool", "simulator", "simulation", "flashcards", "generator", "picker", "editor", "piano",
                                 "machine", "to-do", "todo", "test", "counter", "metronome", "component"]
        let sites: Set<String> = ["website", "websites", "webpage", "site", "homepage", "portfolio", "landing", "shop", "store", "storefront", "blog", "page"]
        for w in text.lowercased().split(whereSeparator: { !($0.isLetter || $0 == "-") }).map(String.init) {
            if games.contains(w) { return .game }
            if boards.contains(w) { return .dashboard }
            if apps.contains(w) { return .app }
            if sites.contains(w) { return .website }
        }
        return .website
    }

    private static let look = """
    Make it look designed, not like a template: one clear idea that fits the subject, real names, words and prices instead of lorem ipsum, \
    a few colours that belong together, large confident headings, generous even spacing, readable contrast. \
    No purple gradients, no rows of identical cards, no emoji as icons. \
    It has to work on a phone 390 px wide first and grow well to a wide screen. Every button and link does something.
    """

    /// The same for models with room for more.
    private static let design = """
    Design. Before you write, settle three things for yourself: who it's for, the one idea that makes it theirs and nobody else's, and what they should do on it. Then:
    - Colours as CSS variables: a background, a text colour, one strong colour that comes from the subject, one or two quiet ones. Text stays easy to read on all of them.
    - One typeface with character for headings (Google Fonts, with a fallback) and a plain one for text. Let one thing on the page be really large; keep text at 16 px or more and lines under 70 characters.
    - A spacing step you keep to, plenty of empty space, things lined up on the same edges. Text starts at the left. Sections differ from each other in shape.
    - What gives a machine-made page away: purple-to-blue gradients, everything centred, rows of three identical rounded cards with an icon each, emoji as icons, a shadow on everything, "Welcome to", \
    made-up statistics and quotes from customers. Do without all of it. Icons are inline SVG.
    - Words, names, prices and dates that could be real. No lorem ipsum, no "coming soon".
    - Phone first, at 390 px wide: nothing sticks out sideways, buttons are at least 44 px high. Then let it use the width of a big screen instead of stretching.
    - Movement only where it tells something, and none for people who switched it off (prefers-reduced-motion).
    - Real HTML: headings in order, labels on fields, alt text, buttons that are buttons. Every button and link does something.
    """

    private static func about(_ kind: Kind, short: Bool) -> String {
        switch kind {
        case .website: return short
            ? "On a phone the header is one line: the name and a menu button that opens the links."
            : """
            A website: the sections this subject needs and no others (a bakery: what's in the oven today, opening hours, the address; a band: dates and music), not a banner, three cards and a call to action. \
            On a phone the header is one line: the name and a menu button that opens. Big photos when the subject is something you can see. A form shows that it was sent.
            """
        case .app: return short
            ? "It opens on the app itself and works from the first tap. Keep what the user enters: await hub.storage.set(key, value) and await hub.storage.get(key). Input text at 16px or more."
            : """
            An app: it opens on the thing itself, not on a page about it, and works from the first tap. Keep what the user enters with hub.storage. Something useful to see while it's still empty, a way to change and delete, \
            an undo instead of "Are you sure?". The main button where a thumb reaches it. Text in fields at 16 px or more, or the phone zooms in.
            """
        case .game: return short
            ? "It starts with one tap and fits the screen without scrolling. Played by touch (swipes or big buttons on the screen) and with arrow keys. Snake and falling blocks: setInterval(step, 150), not requestAnimationFrame. What glides moves by the time that passed. Show the score. Start and Try again first put everything back: positions, direction, score."
            : """
            A game: one tap starts it, and it fits the screen without scrolling (height: 100dvh; touch-action: none on the playing field). Touch first, with swipes, taps or big buttons on the screen; arrow keys too. \
            What moves in steps (snake, falling blocks) steps on a timer, about every 150 ms; what glides moves by the time that passed in requestAnimationFrame, never by frames. Draw a canvas at devicePixelRatio. A score, the best score kept with hub.storage, a way to lose, a way to start again that puts everything back, a pause when the page is hidden. \
            It gets harder as it goes on, and every hit and miss can be seen.
            """
        case .dashboard: return short
            ? "The most important number first and biggest, then charts drawn as SVG that fit the width, with labels and units."
            : """
            A dashboard: the number that matters most first and biggest, then what explains it. Draw charts yourself as SVG that fits the width, with labels and units, and the exact value on tap. \
            Use the user's own numbers. When there are none, make believable ones and say on the page that they're examples.
            """
        }
    }

    private static let photos = """
    Photos: write <img src="images/sourdough-loaf.jpg" alt="Sourdough loaf on a wooden board">, or the same path in CSS. \
    The file doesn't have to exist: name it after what it shows, and the app finds a real photo of that on the internet and saves it there. \
    Never link pictures from other sites.
    """

    /// For models that write files with their tools: the website builder's instructions.
    public static func toolGuidance(_ project: Project?, folder: String, kind: Kind = .website) -> String {
        var s = """
        Website builder. You're building in \(folder)/, for the user to see live next to the chat. build_website has been called for this: go straight to writing files. \
        Don't ask questions, describe a plan or offer options; decide the name, words, colours and layout yourself.
        1. Write it with write_file: style.css, app.js when it needs a script, more files when they help, and index.html last, all in the same reply. They link each other by relative path. \
        Plain HTML, CSS and JavaScript; a library from a CDN only when it saves a lot. Every file complete: nothing left out, no placeholders.
        2. The app then opens the page at phone size, presses its buttons and tells you what broke, and may show you how it looks. \
        Fix it with edit_file, not by writing whole files again, until the app says it works. If it works but looks unfinished to you, improve it once.
        3. Then say in one or two sentences what you made. The user sees the page itself: never put its code, a list of files or instructions for opening it in your reply.
        \(photos)
        In the page, `await hub.ask(prompt)` returns an AI reply, `await hub.storage.get(key)` and `await hub.storage.set(key, value)` keep data between visits, and `await hub.fetch(url)` loads live data without CORS limits.
        \(about(kind, short: false))
        \(design)
        """
        if let p = project, let f = filesNow(p) { s += "\n" + f }
        return s
    }

    /// The files a site has, which is the only thing in it that changes.
    static func filesNow(_ p: Project) -> String? {
        guard !p.files.isEmpty else { return nil }
        return "Made in this chat so far, in \(p.folder)/: " + p.files.map { "\($0.name) (\(size($0.bytes)))" }.joined(separator: ", ")
            + ". When the user wants something changed, read what you need with read_file, then change only that and keep the rest as it is. When they only ask something, just answer."
    }

    /// For models that write the files into their reply, where the app takes them out.
    public static func replyGuidance(changing: Bool, kind: Kind = .website) -> String {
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
        You build websites, apps and games. Build what the user asks for now: no questions, no plan. Decide the name, words and colours yourself.
        Write its files whole, one after the other, each in its own code block that starts with its name: ```html index.html, then ```css style.css, \
        then ```js app.js when it needs a script. index.html links the other two. The app saves them and opens the site for the user.
        Plain HTML, CSS and JavaScript, no libraries. Finish everything: no placeholders, no comments that say what should go there.
        Every class the script switches needs its rule in style.css, such as .hidden { display: none }. The first screen shows as soon as the page opens; only what comes later starts hidden.
        \(photos)
        \(look)
        \(about(kind, short: true))
        After the files, say in one short sentence what you made.
        """
    }

    /// For a model made for web pages: the brief it was trained with, by its makers (CCORE Web
    /// Coder's page on Hugging Face, Apache 2.0), but for where the photos come from.
    public static func designerGuidance() -> String {
        """
        You design and build polished HTML experiences in React. Turn each brief into the format that best serves its audience and goal: a website or interface, a slide presentation, or an informational page. Follow the requested format when the brief specifies one.

        Return only one complete HTML document, from <!doctype html> through </html>. Write all visible text in natural English and set the document language to en. The page must render when opened directly in a browser, without a build step.

        Load these scripts in this order:
        https://cdn.jsdelivr.net/npm/react@18.3.1/umd/react.production.min.js
        https://cdn.jsdelivr.net/npm/react-dom@18.3.1/umd/react-dom.production.min.js
        https://cdn.jsdelivr.net/npm/@babel/standalone@7.26.10/babel.min.js

        Put all CSS in one <style> block. Put all JSX in one <script type="text/babel" data-presets="react"> block after <div id="root"></div>. Mount with ReactDOM.createRoot(document.getElementById("root")).render(<App />). Use named function components for major sections or slides and descriptive class names so the work can later be moved into Vite.

        For websites and interfaces, organize the page around the main visitor task. Make navigation and the interactions requested in the brief work.

        For presentations, give each slide one main point and arrange the slides around the takeaway or decision. Provide on-screen navigation and a Save as PDF button that opens the browser print dialog. In print, show all slides in order, with one complete slide per A4 landscape page. Hide on-screen controls and avoid clipped content or blank pages.

        For informational pages, make the main takeaway easy to find. Use headings, diagrams, tables, or examples when they help explain the subject. Preserve figures and claims supplied in the brief. Label fictional data as illustrative when needed.

        Use semantic markup, visible keyboard focus, and responsive layouts that work at 390px and 1440px.
        \(photos)
        """
    }

    /// Told to a model that answered with a plan or a question instead of the files.
    static let now = "Go ahead and build it now, with your own choices: write index.html whole in a code block that starts with ```html index.html, then the other files."

    /// The site as it is, for a model that writes its changes into the reply.
    public static func shown(_ files: [(name: String, code: String)]) -> String {
        "The site as it is now:\n" + files.map { f in
            "\(f.name):\n```\(f.name.split(separator: ".").last.map(String.init) ?? "")\n\(f.code)\n```"
        }.joined(separator: "\n")
    }

    private static func size(_ n: Int) -> String { n < 1024 ? "\(n) bytes" : "\((n + 512) / 1024) KB" }
}
