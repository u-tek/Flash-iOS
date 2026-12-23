// Finds the photos a few made-up pages ask for, with the app's own code, and saves them.
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

let asks = ["sourdough-loaf-on-a-wooden-board", "croissants-in-a-basket", "baker-kneading-dough", "coffee-shop-interior", "golden-retriever-in-a-park",
            "mountain-lake-sunrise", "vintage-red-bicycle", "sushi-platter", "yoga-class", "modern-kitchen", "barber-cutting-hair", "surfer-riding-a-wave",
            "bread-closeup", "chocolate-cake", "florist-shop", "mechanic-repairing-a-car"]
let html = "<html><body>" + asks.map { "<img src=\"images/\($0).jpg\" alt=\"\($0.replacingOccurrences(of: "-", with: " "))\">" }.joined() + "</body></html>"
let wanted = SitePictures.wanted(["index.html": html], having: ["index.html"]).pictures
// how many questions the library takes
if let u = SitePictures.openverse("bread"), let (_, r) = try? await URLSession.shared.data(from: u), let h = r as? HTTPURLResponse {
    print("CHECK openverse \(h.statusCode) \(h.allHeaderFields.filter { "\($0.key)".lowercased().contains("limit") })")
}
let began = Date()
let got = await SitePictures.get(wanted, shrink: { SitePictures.looksLikePicture($0) ? $0 : nil })
let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "photos")
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for w in wanted {
    let d = got.pictures[w.file]
    print("CHECK \(w.file) [\(w.words)] \(d.map { "\($0.count / 1000) KB" } ?? "NOT FOUND")")
    if let d { try d.write(to: out.appendingPathComponent((w.file as NSString).lastPathComponent)) }
}
got.credits.forEach { print("CREDIT \($0)") }
print("CHECK \(got.pictures.count) of \(wanted.count) in \(Int(Date().timeIntervalSince(began))) s")
if got.pictures.count * 4 < wanted.count * 3 { exit(1) }
