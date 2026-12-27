/*
 * UIDemoSite.swift — screenshot mode's website: a real folder of files, opened by the real
 * page tester, with its card in a chat and its window (UIDemo).
 */

import SwiftUI
import HubKit

extension UIDemo {
    static let siteScenes = ["site", "site-chat", "site-making", "site-code"]
    private static let siteId = UUID(uuidString: "5C1E0000-0000-4000-8000-000000000099")!

    /// The chat, with the site made or on its way.
    @MainActor static func openSite(_ scene: String, _ router: AppRouter, _ store: ConversationStore) {
        for old in store.conversations where old.title == "Ridge walks" { store.delete(old.id) }   // from the scene before
        let making = scene == "site-making"
        var c = Conversation(title: "Ridge walks", model: model)
        let card = ContentPart.artifact(id: siteId, title: "Ridge Walks")
        c.messages = [.user("Make a website for my walking tours"),
                      Message(role: .assistant, parts: making ? [card] : [card, .text("It has your tours with prices, a booking form that checks the date, and a page that works on phones and computers.")],
                              modelLabel: "Qwen4 35B A3B")]
        if !making, scene != "site-code" {
            c.messages += [.user("Make the header darker"), Message(role: .assistant, parts: [card, .text("Done.")], modelLabel: "Qwen4 35B A3B")]
        }
        let chat = store.add(c)

        var s = Site(id: siteId, chat: chat, title: "Ridge Walks", folder: "Sites/ridge-walks")
        let fm = FileManager.default
        try? fm.removeItem(at: s.url)
        try? fm.createDirectory(at: s.url.appendingPathComponent("images"), withIntermediateDirectories: true)
        for (name, text) in siteFiles { try? Data(text.utf8).write(to: s.url.appendingPathComponent(name)) }
        for (i, name) in ["misty-ridge", "canyon-trail", "green-valley", "night-forest"].enumerated() {
            try? picture([1, 2, 0, 3][i], i == 0 ? .screen : .classicTall).jpegData(compressionQuality: 0.9)?.write(to: s.url.appendingPathComponent("images/\(name).jpg"))
        }
        s.versions = [.init(id: 1, at: Date().addingTimeInterval(-600), run: UUID()), .init(id: 2, at: Date().addingTimeInterval(-60), run: UUID())]
        SiteShelf.shared.demo(s, stage: making ? .writing(file: "style.css", lines: 84) : nil)
        if making { busyChat = chat }
        router.open(.chat(chat))
        Task {
            try? await Task.sleep(for: .seconds(1))
            // the real tester, for the card's picture and for CI's log
            let found = await SiteTester.look(s.url, id: s.id)
            note("site: \(found.map { $0.found.jsonString.prefix(600) } ?? "not tried")")
            s.at = Date()
            SiteShelf.shared.demo(s, stage: making ? .writing(file: "style.css", lines: 84) : nil)
            if scene == "site-code" { SiteShelf.shared.look(siteId).tab = .files }
            if scene == "site" || scene == "site-code" { siteToOpen?(s) }
        }
    }

    private static let siteFiles = [
        "index.html": """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>Ridge Walks</title>
        <link rel="stylesheet" href="style.css">
        </head>
        <body>
        <header>
          <nav><a class="name" href="#top">Ridge Walks</a><a href="#tours">Tours</a><a href="#book">Book</a></nav>
          <div class="hero" id="top">
            <h1>Be up there before the sun is</h1>
            <p>Small guided walks, six people at most, all year round.</p>
            <a class="button" href="#book">Book a walk</a>
          </div>
        </header>
        <main>
          <section id="tours">
            <h2>Tours</h2>
            <div class="grid">
              <article><img src="images/green-valley.jpg" alt="Green valley"><h3>Valley loop</h3><p>9 km, 3 hours</p><b>$45</b></article>
              <article><img src="images/canyon-trail.jpg" alt="Canyon trail"><h3>Canyon trail</h3><p>14 km, 5 hours</p><b>$70</b></article>
              <article><img src="images/night-forest.jpg" alt="Forest at night"><h3>Night walk</h3><p>6 km, 2 hours</p><b>$55</b></article>
            </div>
          </section>
          <section id="book">
            <h2>Book</h2>
            <form>
              <label>Name<input name="name" required></label>
              <label>Date<input name="date" type="date" required></label>
              <button>Send</button>
              <output></output>
            </form>
          </section>
        </main>
        <script src="app.js"></script>
        </body>
        </html>
        """,
        "style.css": """
        :root { --ink: #16211f; --paper: #f6f4ee; --moss: #2f5d52; }
        * { box-sizing: border-box; margin: 0; }
        body { font: 17px/1.5 system-ui, sans-serif; color: var(--ink); background: var(--paper); }
        header { color: white; background: linear-gradient(#0b1a1acc, #0b1a1a55), url(images/misty-ridge.jpg) center/cover; }
        nav { display: flex; gap: 24px; padding: 20px 24px; }
        nav a { color: inherit; text-decoration: none; }
        nav .name { font-weight: 700; margin-right: auto; }
        .hero { padding: 72px 24px 88px; max-width: 720px; }
        h1 { font-size: clamp(36px, 8vw, 64px); line-height: 1.05; letter-spacing: -0.02em; }
        .hero p { margin: 16px 0 28px; font-size: 19px; }
        .button, button { display: inline-block; padding: 14px 22px; border: 0; border-radius: 12px; background: white; color: var(--ink); font: inherit; font-weight: 600; text-decoration: none; }
        section { padding: 56px 24px; max-width: 1080px; margin: auto; }
        h2 { font-size: 30px; margin-bottom: 20px; }
        .grid { display: grid; gap: 20px; grid-template-columns: repeat(auto-fit, minmax(220px, 1fr)); }
        article { background: white; border-radius: 16px; overflow: hidden; padding-bottom: 18px; }
        article img { width: 100%; height: 200px; object-fit: cover; display: block; margin-bottom: 14px; }
        article h3, article p, article b { padding: 0 18px; display: block; }
        form { display: grid; gap: 14px; max-width: 420px; }
        input { display: block; width: 100%; margin-top: 6px; padding: 12px; border: 1px solid #c9c6bb; border-radius: 10px; font: inherit; }
        form button { background: var(--moss); color: white; }
        """,
        "app.js": """
        const form = document.querySelector('form');
        form.addEventListener('submit', e => {
          e.preventDefault();
          const day = new Date(form.date.value);
          form.querySelector('output').textContent = day < new Date() ? 'Pick a day that is still to come.' : `See you then, ${form.name.value}!`;
        });
        """,
    ]
}
