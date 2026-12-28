/*
 * InReply.swift — what a model puts right into its reply for the user to see: a drawing (SVG), a
 * graph, a diagram (Mermaid), a small thing to play with (HTML). All the words it's told about
 * them are here, in one place, and so is which messages ask for one, when the website builder
 * is offered at all, what may be shown, and what a reply reads like where nothing can be shown.
 */

import Foundation

public enum InReply {
    // MARK: What the model is told

    /// All of it. Whoever tries other wordings changes them here.
    enum Told {
        static let short = """
        You can show things right in your reply. No tool is needed for that, just write the block: \
        a drawing, logo, icon or picture as one ```svg block (with a viewBox and a <title>); \
        a graph as ```chart {"kind":"line","title":"Rain","labels":["Mon","Tue"],"series":[{"name":"Berlin","values":[3,5]}],"unit":"mm"} (kind: line, area, bars, points or parts); \
        a diagram as ```mermaid; a small thing to play with as one ```html block with its style and script inside. \
        The user sees it, not the code: say nothing about code. Nothing sexual.
        """

        static let long = """
        What the user should see goes right into your reply, no tool needed: write one fenced block and the app shows the finished thing in its place.
        - ```svg for a drawing, logo, icon, poster, map or sketch: one complete <svg> with a viewBox and a <title>, its own background when it needs one, no scripts, no links, no pictures from an address. It may move (CSS or <animate>).
        - ```chart for a graph of figures you have: {"kind":"line","title":"Rain","labels":["Mon","Tue"],"series":[{"name":"Berlin","values":[3,5]},{"name":"Rome","values":[1,0]}],"unit":"mm"}. kind is line, area, bars, points (values are [x, y] pairs) or parts (shares of a whole, one series). Numbers only, no sums.
        - ```mermaid for a flowchart, sequence, timeline or mind map.
        - ```html for a small thing to play with, like a demo or an animation: one file with its style and script inside, nothing from the internet, made for a phone's width.
        Asked to change one, write it again whole. Say in a sentence what it shows; don't talk about the code. Nothing sexual.
        """

        /// At the start of the part about tools.
        static let onlyThese = "The tools listed are all there are: don't look for others."

        static let builder = "A website, app, game or dashboard, something that is a page of its own: call build_website first, at once, with no questions and no plan. It tells you how to build here, and the user sees the page live. The code of what you build never goes in your reply. A drawing, a graph or a diagram is not a website."
        static let builderShort = "Only for a whole website, app or game: call build_website at once, with no questions. Its code never goes in your reply."
        static let builderTool = """
        Start building a website, app, game or dashboard: something that is a page of its own. Or go on changing the one in this chat. \
        The app saves its files, finds real photos for it, tries it at phone size and shows it to the user live. \
        Call it as soon as the user wants something like that, however they put it. \
        Not for a drawing, an SVG, a logo, a graph, a diagram or a small demo (those go right in your reply), and not for a document, a text or a question.
        """

        static let picture = "A photo, a painting or another realistic picture: generate_image with a full description (what, where, light, style, framing). To change one that's in the chat, set edit_recent_image and describe only the change. It's shown to the user: don't describe it again."
        static let pictureShort = "Only for a photo or a painting: generate_image, with a full description."
        static let python = "Sums beyond the simplest, statistics, dates far apart and data files: run_python, not in your head. What it draws comes back as a picture; a plain graph of figures you have is better written into your reply."
        static let pythonShort = "Sums and data files: run_python. Not to draw: a graph goes in your reply."
    }

    /// For every chat where there's something to see, with tools or without.
    public static func guide(short: Bool) -> String { short ? Told.short : Told.long }

    // MARK: What was asked

    /// Whether a message clearly asks for something drawn: a picture in lines and shapes, a graph,
    /// a diagram. "make an SVG of a cat in space", "Zeichne mir ein Diagramm", not "how do I draw a cat?"
    public static func isAsked(_ message: String) -> Bool {
        if Building.isAsked(message) { return false }
        return message.replacingOccurrences(of: "’", with: "'").split(whereSeparator: { "!?\n;".contains($0) }).prefix(12)
            .flatMap { $0.components(separatedBy: ". ") }.contains { asks($0) }
    }

    private static let things: Set<String> = [
        "svg", "svgs", "drawing", "drawings", "sketch", "doodle", "diagram", "diagrams", "flowchart", "flowcharts", "chart", "charts", "graph", "graphs", "plot", "logo", "logos", "icon", "icons",
        "illustration", "illustrations", "infographic", "mindmap", "timeline", "histogram", "barchart", "piechart", "linechart", "animation", "schematic", "pictogram", "emoji", "mermaid", "visualisation", "visualization",
        // German
        "zeichnung", "zeichnungen", "skizze", "skizzen", "diagramm", "diagramme", "flussdiagramm", "ablaufdiagramm", "balkendiagramm", "kreisdiagramm", "tortendiagramm", "liniendiagramm", "säulendiagramm", "schaubild", "grafik",
        "graphik", "graph", "graphen", "graf", "kurve", "zeitstrahl", "zeitleiste", "mindmap", "logo", "symbol", "illustration", "infografik", "animation",
        // French, Spanish, Italian
        "dessin", "schéma", "diagramme", "graphique", "croquis", "dibujo", "diagrama", "gráfico", "gráfica", "boceto", "esquema", "disegno", "diagramma", "grafico", "schema", "icône", "icono", "icona",
    ]
    private static let pairs: Set<String> = ["mind map", "bar chart", "pie chart", "line chart", "flow chart", "line graph", "bar graph", "floor plan", "family tree", "org chart", "time line", "coat of"]
    private static let draws: Set<String> = [
        "draw", "sketch", "doodle", "illustrate", "plot", "graph", "chart", "diagram", "visualize", "visualise", "animate",
        "zeichne", "zeichnen", "zeichnest", "skizziere", "skizzieren", "male", "malen", "visualisiere", "visualisieren", "plotte", "plotten", "illustriere", "animiere",
        "dessine", "dessine-moi", "dessine-nous", "dessiner", "dessinez", "trace", "trace-moi", "dibuja", "dibujar", "dibújame", "disegna", "disegnami", "disegnare",
    ]
    private static let makes: Set<String> = [
        "make", "create", "generate", "design", "give", "show", "want", "need", "write", "build", "do", "render", "produce", "code", "get", "turn", "put", "add", "make me",
        "mach", "mache", "machen", "machst", "erstelle", "erstellen", "erstell", "zeig", "zeige", "zeigen", "gib", "brauche", "möchte", "will", "hätte", "bau", "baue", "bauen", "generiere", "generieren", "entwirf", "entwerfen", "gestalte", "schreib", "schreibe",
        "fais", "fais-moi", "faire", "crée", "crée-moi", "créer", "montre", "montre-moi", "haz", "hazme", "crea", "créame", "crear", "muestra", "muéstrame", "fai", "fammi", "creami", "mostra", "mostrami",
    ]
    /// Asking to be told, not to be shown.
    private static let questions: Set<String> = ["how", "what", "what's", "why", "which", "who", "when", "where", "is", "are", "does", "did", "should", "was", "were",
                                                 "wie", "was", "warum", "wieso", "welche", "welcher", "welches", "wer", "wann", "wo", "ist", "sind", "comment", "pourquoi", "quel", "quelle", "cómo", "qué", "por", "come", "cosa", "perché"]
    /// "draw conclusions", "draw up a contract", "draw a line under it"
    private static let notDrawn: Set<String> = ["conclusions", "conclusion", "inspiration", "attention", "up", "on", "upon", "comparisons", "comparison", "parallels", "breath", "blood", "lots", "inferences", "near", "closer", "strength", "water", "from", "back", "lessons", "criticism", "fire"]
    /// "a chart of accounts", "graph theory", "logo ideas"
    private static let afterThing: Set<String> = ["theory", "database", "databases", "music", "topper", "ideas", "names", "name", "library", "libraries", "editor", "tool", "tools", "software", "app", "ideen", "namen", "theorie", "paper", "neural", "algorithm", "algorithms"]

    private static func asks(_ sentence: String) -> Bool {
        var w = sentence.lowercased().split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "-" || $0 == "'") }).map(String.init)
        for (k, x) in w.enumerated() where x.hasPrefix("-") { w[k] = String(x.dropFirst()) }
        guard !w.isEmpty, w.count < 200 else { return false }
        // "hey, can you please …"
        var k = 0
        while k < w.count {
            if let p = (Errand.polite + polite).first(where: { w[k...].starts(with: $0) }) { k += p.count } else { break }
        }
        w = Array(w.dropFirst(k))
        guard let first = w.first else { return false }
        // "what does this graph show?", but "what about a graph of it"
        if k == 0 || !["was", "what", "is"].contains(first), questions.contains(first) { return false }
        if draws.contains(first), w.count > 1, !notDrawn.contains(w[1]), !(w.count > 2 && notDrawn.contains(w[2]) && ["some", "a", "any", "your", "the"].contains(w[1])) { return true }
        // "kannst du mir eine Katze im Weltall zeichnen"
        if let last = w.last, w.count > 1, ["zeichnen", "skizzieren", "malen", "visualisieren", "plotten"].contains(last), k > 0 || ["ich", "bitte"].contains(first) { return true }
        // "make a poster and draw a cat on it"
        for i in w.indices.dropFirst() where ["draw", "sketch", "zeichne", "skizziere", "plot"].contains(w[i]) && ["and", "then", "please", "just", "und", "dann", "bitte", "so"].contains(w[i - 1]) && i + 1 < w.count && !notDrawn.contains(w[i + 1]) { return true }

        guard let at = w.indices.first(where: { i in
            (things.contains(w[i]) || w[i].hasSuffix("diagramm") || (i + 1 < w.count && pairs.contains(w[i] + " " + w[i + 1]))) && !(i + 1 < w.count && afterThing.contains(w[i + 1]))
        }) else { return false }
        let small: Set<String> = ["a", "an", "the", "one", "some", "new", "simple", "small", "nice", "cute", "little", "quick", "another", "my", "me", "interactive", "animated", "detailed", "clean", "modern", "cool", "big", "ein", "eine", "einen", "kleine", "kleines", "einfaches", "einfache", "noch", "un", "une", "uno", "una"]
        // "SVG of a cat in space", "a flowchart for the login", "logo"
        let next = at + (!things.contains(w[at]) && at + 1 < w.count && pairs.contains(w[at] + " " + w[at + 1]) ? 2 : 1)
        if w[..<at].allSatisfy({ small.contains($0) || things.contains($0) }), next >= w.count || ["of", "for", "with", "showing", "about", "from", "that", "where", "to", "von", "für", "mit", "über", "zu", "aus", "einer", "eines", "der", "de", "du", "con", "di", "del"].contains(w[next]) { return true }
        // "make me a small logo", "gib mir das als Diagramm"
        guard let v = w[..<at].lastIndex(where: { makes.contains($0) }) ?? (makes.contains(w.last ?? "") ? 0 : nil) else {
            // "the same as a graph", "das Ganze als Diagramm"
            return at > 0 && (w[at - 1] == "as" || w[at - 1] == "als" || at > 1 && ["as", "als", "into", "en", "come"].contains(w[at - 2]) && small.contains(w[at - 1])) && w.count < 12
        }
        // "make the text next to the chart shorter": something else is made
        return !w[v..<at].contains { ["next", "without", "under", "above", "below", "neben", "ohne", "unter", "über"].contains($0) } && at - v < 12
    }

    private static let polite: [[String]] = [["kannst", "du"], ["könntest", "du"], ["können", "sie"], ["könnten", "sie"], ["würdest", "du"], ["bitte"], ["hallo"], ["hi"], ["mal"], ["mir"], ["uns"], ["jetzt"], ["nun"], ["und"], ["dann"], ["also"],
                                             ["ich", "möchte"], ["ich", "will"], ["ich", "brauche"], ["ich", "hätte", "gern"], ["ich", "hätte", "gerne"], ["how", "about"], ["what", "about"], ["wie", "wäre", "es", "mit"], ["wie", "wär", "es", "mit"], ["wie", "wär's", "mit"], ["peux-tu"], ["peux", "tu"], ["pouvez-vous"], ["puedes"], ["puoi"], ["par", "favor"], ["por", "favor"], ["show", "me"], ["me"]]

    /// Whether it's about something small to try out: "show me how a sine wave changes", "I want to play with gravity".
    public static func isToTry(_ message: String) -> Bool {
        guard message.count < 400, !Building.isAsked(message), !namesAPage(message) else { return false }
        return has(message, #"\bplay (around )?with\b|\b(let me|i want to|i'd like to) (try|see) (what|how)\b|\b(show me|let me see|see) how (?!to\b).{1,60}\b(changes?|moves?|swings?|bounces?|behaves?|depends?|varies|spins?|orbits?|oscillates?|cools?|grows?)\b|\binteractive (demo|graph|chart|diagram|simulation)\b|\ba (small|little|quick|simple) (demo|simulation)\b"#)
            || has(message, #"\b(herumspielen|ausprobieren)\b|\bzeig\w*\b.{1,60}\b(ändert|verändert|bewegt|schwingt|abhängt|wächst)\b"#)
    }

    /// The message names something that is a page of its own, in passing or not.
    private static func namesAPage(_ m: String) -> Bool {
        m.range(of: #"(?i)\b(web ?sites?|web ?pages?|webseite\w*|web ?apps?|home ?pages?|landing ?page|apps?|games?|dashboards?|html|spiele?|seite|sito|site|página|juego|jeu)\b|build_website"#, options: .regularExpression) != nil
    }

    /// Whether the website builder is among this turn's tools. A model that is asked for a drawing
    /// and sees it takes it. What was last clearly asked for counts until something else is, so
    /// the tools (which a model on the phone reads first, before the whole chat) hardly change.
    public static func offersBuilder(_ said: [String], hasSite: Bool) -> Bool {
        if hasSite { return true }
        for m in said.reversed() {
            if isAsked(m) || isToTry(m) { return false }
            if Building.isAsked(m) || namesAPage(m) { return true }
        }
        return true
    }

    /// The tools that stay away for this turn, so it's written into the reply: the builder, and for
    /// a graph, a diagram, a logo or an SVG the maker of photos and paintings, which can't do any of them.
    ///
    /// `small`: a small model says to itself that it can draw a fox without any tool and calls Python
    /// all the same, and looks photosynthesis up for a diagram of it. So it has none of that as long
    /// as it's about what was drawn, but for a graph that needs figures. `hasFiles`: they may be in one.
    public static func aside(_ said: [String], hasSite: Bool, small: Bool = false, hasFiles: Bool = false) -> Set<String> {
        var out: Set<String> = offersBuilder(said, hasSite: hasSite) ? [] : [SiteDesk.toolName]
        for m in said.reversed() {
            let asks = isAsked(m), named = asks && has(m, #"\b(svgs?|mermaid)\b"#)
            if !named, has(m, #"\b(photos?|pictures?|images?|paint(ing|ed)?|wallpaper|realistic|fotos?|bild(er)?|gemälde|gemalt\w*)\b"#) { break }
            guard asks else { continue }
            if named || isFigure(m) || has(m, #"\b(logos?|icons?|pictograms?|piktogramme?|symbole?|icône|icono|icona)\b"#) { out.insert("generate_image") }
            break
        }
        guard small, !hasSite else { return out }
        for m in said.reversed() {
            let sums = needsSums(m), looks = needsLooking(m)
            if isAsked(m) || isToTry(m) {
                if !sums, !hasFiles { out.insert("run_python") }
                if !looks, !lacksFigures(m) { out.formUnion(["web_search", "fetch_page"]) }
                break
            }
            // "make it blue", "thanks", "now with a hat": still about it
            if sums || looks || m.contains("?") || m.split(whereSeparator: \.isWhitespace).count > 14 || Building.isAsked(m)
                || m.lowercased().split(whereSeparator: { !($0.isLetter || $0 == "'") }).first.map({ questions.contains(String($0)) }) == true { break }
        }
        return out
    }

    private static func has(_ m: String, _ p: String) -> Bool { m.range(of: "(?i)" + p, options: .regularExpression) != nil }

    private static func isFigure(_ m: String) -> Bool {
        has(m, #"\b(charts?|graphs?|plot|flow ?charts?|mind ?map|time ?line|histogram|infographic|diagramm?e?s?|graph(ique|en)|schaubild|zeitstrahl|kurve|diagrama|gráfic[oa]|grafico)\b|diagramme?\b"#)
    }
    /// A graph of something the message gives no figures for: better looked up than made up.
    private static func lacksFigures(_ m: String) -> Bool {
        has(m, #"\b(charts?|graphs?|plot|histogram|infographic|\w*(balken|kreis|linien|torten|säulen)diagramm\w*|kurve|graphique|gráfic[oa]|grafico)\b"#)
            && m.split(whereSeparator: { !($0.isNumber || $0 == "." || $0 == ",") }).filter { $0.contains(where: \.isNumber) }.count < 3
    }
    private static func needsSums(_ m: String) -> Bool {
        has(m, #"\b(python|script|csv|json|xlsx?|excel|spreadsheet|files?|datei(en)?|data ?set|calculat\w*|comput\w*|statistic\w*|average|median|deviation|regression|simulat\w*|solve|percent|berechne\w*|prozent|rechne\w*|how (many|much)|wie ?viele?)\b|\d\s*%|\d\s*[*×÷^+]\s*\d"#)
    }
    private static func needsLooking(_ m: String) -> Bool {
        has(m, #"\b(search\w*|look ?(it )?up|google|web|online|internet|https?|latest|newest|current\w*|news|today\w*|yesterday|tomorrow|this (week|month|year)|prices?|such\w* (nach|im)|nachrichten|aktuell\w*|heute|gestern|morgen|preise?)\b"#)
    }

    /// The user wants to read the code itself, so it's not hidden behind what it makes.
    public static func wantsCode(_ asked: String?) -> Bool {
        guard let a = asked else { return false }
        func has(_ p: String) -> Bool { a.range(of: "(?i)" + p, options: .regularExpression) != nil }
        if has(#"\b(source|markup|snippets?|quell(code|text)|syntax)\b|(?<!\b(qr|bar|morse|dress|zip|area|colou?r|promo|secret)[ -])\bcode\b|</?[a-z][a-z0-9]*[\s>/]"#) { return true }
        // "how do I center a div?" wants to be told how; "show me how a pendulum swings" wants to see it
        return has(#"^\W*((so|ok|okay|hey|hi|and|und|also)\W+)*(how|what|why|when|which|explain|wie|was|warum|wann|welche\w*|erklär\w*)\b"#)
            && has(#"\b(html|css|javascript|js|svgs?|divs?|span|flexbox|css ?grid|selectors?|dom|stylesheets?|viewbox|canvas|mermaid|elements?|tags?|attributes?|event ?listeners?)\b"#)
            && !has(#"\b(demo|interactive|interaktiv\w*|play with|show me|zeig\w*)\b"#)
    }

    // MARK: What's in a reply

    /// How a block of a reply can be shown instead of its code.
    public enum Form: Equatable, Sendable { case drawing, graph, diagram, page }

    /// Judged by its language and how it starts, so it's known from the first line on.
    public static func form(_ language: String, _ code: String) -> Form? {
        let l = language.lowercased().trimmingCharacters(in: .whitespaces)
        if GraphFigure.isGraph(l) || (l == "json" && isGraphJSON(code)) { return .graph }
        if l == "mermaid" || l == "mmd" { return .diagram }
        if SVGDrawing.isDrawing(language, code) { return .drawing }
        return l == "html" || l == "htm" || l.hasPrefix("html ") ? .page : nil
    }

    /// Its own way of writing a graph, called JSON.
    private static func isGraphJSON(_ code: String) -> Bool {
        code.prefix(400).range(of: #""kind"\s*:\s*"(line|area|bars|points|parts)""#, options: .regularExpression) != nil
    }

    /// The app never makes a sexual picture, and what a model draws itself is one, too: when that
    /// was asked for, or its own words say so, it isn't shown. The names of its parts are read a
    /// little apart: a strip or a butt end is something else in a drawing's code.
    public static func mayShow(_ words: String, names: String = "", asked: String?) -> Bool {
        guard CompanionPhoto.isSexual(words) == false else { return false }
        let plain = names.replacingOccurrences(of: #"(?i)\b(strips?|butt|explicit)\b"#, with: " ", options: .regularExpression)
        guard !CompanionPhoto.isSexual(plain) else { return false }
        guard let asked, !asked.isEmpty else { return true }
        // a long text with a question under it isn't what's being drawn
        if asked.count <= 400 { return SiriWords.mayDraw(asked) }
        return asked.split(whereSeparator: { ".!?\n;".contains($0) }).allSatisfy { !asks(String($0)) || SiriWords.mayDraw(String($0)) } && SiriWords.mayDraw(String(asked.suffix(200)))
    }
    public static func mayShow(_ d: SVGDrawing, asked: String?) -> Bool { mayShow(d.words, names: d.names, asked: asked) }
    /// A page without a drawing in it can still be a picture, put together from coloured boxes: it counts as one when a drawing was asked for.
    public static func mayShow(_ p: SmallPage, asked: String?) -> Bool {
        let wanted = (asked ?? "").split(whereSeparator: { ".!?\n;".contains($0) }).contains { asks(String($0)) }
        return !(p.draws || wanted) || mayShow([p.title ?? "", p.words].joined(separator: "\n"), asked: asked)
    }

    /// What's in place of one that isn't shown.
    public static let refusal = "The app doesn’t make pictures like that."

    /// What a diagram is called.
    public static func diagramTitle(_ code: String) -> String {
        for p in [#"(?im)^\s*title\s*:?\s+(\S.*)$"#, #"(?im)^\s*accTitle\s*:\s*(\S.*)$"#, #"(?im)^\s*pie\s+(?:showData\s+)?title\s+(\S.*)$"#] {
            guard let re = try? NSRegularExpression(pattern: p), let m = re.firstMatch(in: code, range: NSRange(code.startIndex..., in: code)), let r = Range(m.range(at: 1), in: code) else { continue }
            let t = code[r].trimmingCharacters(in: CharacterSet(charactersIn: " \"'\t"))
            if !t.isEmpty { return String(t.prefix(80)) }
        }
        let first = code.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty && !$0.hasPrefix("%%") && !$0.hasPrefix("---") }?.lowercased() ?? ""
        return first.hasPrefix("flowchart") || first.hasPrefix("graph") ? "Flowchart" : first.hasPrefix("mindmap") ? "Mind map" : first.hasPrefix("timeline") ? "Timeline" : first.hasPrefix("pie") ? "Graph" : "Diagram"
    }

    /// A diagram without the mistakes small models make: no first line, brackets and quotes in a
    /// box's words that aren't in quotes themselves.
    public static func mended(diagram code: String) -> String {
        var lines = code.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        while let l = lines.first?.trimmingCharacters(in: .whitespaces).lowercased(), l.isEmpty || l == "mermaid" { lines.removeFirst(); if lines.isEmpty { return code } }
        let first = lines.first { let t = $0.trimmingCharacters(in: .whitespaces); return !t.isEmpty && !t.hasPrefix("%%") }?.trimmingCharacters(in: .whitespaces) ?? ""
        if first.range(of: #"^(graph|flowchart)\b"#, options: [.regularExpression, .caseInsensitive]) == nil {
            guard first.range(of: #"-->|---|-\.->|==>"#, options: .regularExpression) != nil, first != "---" else { return lines.joined(separator: "\n") }
            lines.insert("flowchart TD", at: 0)
        }
        // id[words], id{words}, id(words): the words in quotes when there's something in them that means more to Mermaid
        guard let re = try? NSRegularExpression(pattern: #"(\b\w+)(?:\[(?![\[(/\\"])([^\]\n]*)\]|\{(?![{"])([^}\n]*)\}|\((?![(\["])((?:[^()\n]|\([^()\n]*\))*)\))"#) else { return code }
        return lines.map { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            guard !["style ", "classDef ", "class ", "linkStyle ", "click ", "%%", "subgraph "].contains(where: t.hasPrefix) else { return line }
            var out = "", at = line.startIndex
            for m in re.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                guard let all = Range(m.range, in: line), let id = Range(m.range(at: 1), in: line), let k = [2, 3, 4].first(where: { m.range(at: $0).location != NSNotFound }), let words = Range(m.range(at: k), in: line) else { continue }
                let w = String(line[words])
                guard w.contains(where: { "()[]{}\"<>|#;".contains($0) }) else { continue }
                let (a, b) = k == 2 ? ("[", "]") : k == 3 ? ("{", "}") : ("(", ")")
                out += line[at..<all.lowerBound] + line[id] + a + "\"" + w.replacingOccurrences(of: "\"", with: "#quot;") + "\"" + b
                at = all.upperBound
            }
            return out + line[at...]
        }.joined(separator: "\n")
    }

    // MARK: Where nothing can be shown

    /// What a block is called where only words fit. Nil when it stays the code it is.
    public static func name(_ language: String, _ code: String, closed: Bool = true, asked: String? = nil) -> String? {
        switch form(language, code) {
        case .drawing: return SVGDrawing(closed ? code : String(code.prefix(2000))).map { $0.shapes > 0 || !closed ? $0.title ?? "Drawing" : nil } ?? (closed ? nil : "Drawing")
        case .graph: return (GraphFigure(code)?.title ?? TouchCard(code)?.title) ?? (closed && TouchCard(code) == nil ? nil : "Graph")
        case .diagram: return diagramTitle(code)
        case .page: return wantsCode(asked) ? nil : SmallPage(code).map { $0.title ?? "Page" }
        case nil:
            guard TouchCard.isCard(language) else { return nil }
            guard let c = TouchCard(code) else { return closed ? nil : "" }
            return c.title ?? ""
        }
    }

    /// The reply in words: a drawing is called by its title, a card to touch too. Other code stays.
    public static func plain(_ text: String, asked: String? = nil) -> String {
        guard text.contains("```") || text.contains("~~~") || text.range(of: "<svg", options: .caseInsensitive) != nil else { return text }
        // asked for again whenever the reply is laid out
        let key = "\(asked ?? "")\u{0}\(text)" as NSString
        if let t = read.object(forKey: key) { return t as String }
        let t = rewritten(text) { name($0, $1, closed: $2, asked: asked) }.text
        read.setObject(t as NSString, forKey: key)
        return t
    }
    /// NSCache looks after its own threads.
    nonisolated(unsafe) private static let read: NSCache<NSString, NSString> = { let c = NSCache<NSString, NSString>(); c.countLimit = 40; return c }()

    /// Something is shown in it, or will be when it's written.
    public static func shows(_ text: String) -> Bool {
        text.range(of: #"(?m)^[ \t>]*(```|~~~)[ \t]*(svg|xml-svg|mermaid|mmd|chart|graph|plot|touch)\b|^\s*<svg[\s>]"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// The reply's words, and on its own what is shown in it.
    public static func apart(_ text: String) -> (words: String, shown: [Shown]) {
        var shown: [Shown] = []
        let words = rewritten(text) { l, c, _ in
            guard form(l, c) != nil, name(l, c) != nil else { return TouchCard.isCard(l) ? "" : nil }
            shown.append(Shown(language: l, code: c))
            return ""
        }.text
        return (words, shown)
    }
    public struct Shown: Hashable, Sendable { public let language: String, code: String }

    /// `text` with some of its blocks as something else (nil: as it is), and what the blocks were.
    static func rewritten(_ text: String, _ change: (_ language: String, _ code: String, _ closed: Bool) -> String?) -> (text: String, changed: Int) {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var out: [String] = [], i = 0, changed = 0
        while i < lines.count {
            var body: [String] = [], k = i + 1, closed = false, language = ""
            if let f = Markdown.fence(lines[i]) {
                language = f.info
                while k < lines.count {
                    if let c = Markdown.fence(lines[k]), c.marker.first == f.marker.first, c.marker.count >= f.marker.count, c.info.isEmpty { closed = true; break }
                    body.append(lines[k]); k += 1
                }
            } else if let n = Markdown.svg(lines, at: i) {
                language = "svg"; body = Array(lines[i..<n.end]); closed = n.closed; k = n.end - 1
            } else { out.append(lines[i]); i += 1; continue }
            if let t = change(language, body.joined(separator: "\n"), closed) {
                changed += 1
                if !t.isEmpty { out.append(t) } else if out.last?.isEmpty == true { out.removeLast() }
            } else { out += lines[i..<min(lines.count, k + 1)] }
            i = k + 1
        }
        return (out.joined(separator: "\n"), changed)
    }

    // MARK: A small context

    /// The chat with its older drawings called by name, until it fits: they take the room the talk
    /// needs. The newest one stays whole, so "make it blue" works.
    public static func shorteningOldOnes(_ messages: [Message], to tokens: Int) -> [Message] {
        var used = TokenCount.estimate(messages)
        guard used > tokens else { return messages }
        func isDrawn(_ l: String, _ c: String) -> Bool { form(l, c).map { $0 != .page || SmallPage(c) != nil } ?? false }
        var all = messages
        guard let newest = messages.lastIndex(where: { m in m.role == .assistant && rewritten(m.text) { l, c, _ in isDrawn(l, c) ? "" : nil }.changed > 0 }) else { return messages }
        for i in all.indices where i < newest && all[i].role == .assistant && used > tokens {
            let before = TokenCount.estimate(all[i].text)
            var changed = 0
            all[i].parts = all[i].parts.map { p in
                guard case .text(let t) = p else { return p }
                let r = rewritten(t) { l, c, closed in isDrawn(l, c) ? "(Shown here: \(name(l, c, closed: closed) ?? "a drawing"))" : nil }
                changed += r.changed
                return r.changed > 0 ? .text(r.text) : p
            }
            if changed > 0 { used -= before - TokenCount.estimate(all[i].text) }
        }
        return all
    }
}
