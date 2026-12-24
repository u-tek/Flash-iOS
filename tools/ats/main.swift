// A small app with FlashMoE's own network rules (its Info.plist), for the simulator. It asks
// Tailscale addresses over plain http while it's open, then waits for an answer the way
// PCLink does when the app is left: a background download that wakes it.
import UIKit

func note(_ s: String) {
    let f = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("out.txt")
    let old = (try? String(contentsOf: f, encoding: .utf8)) ?? ""
    try? (old + "ATS " + s + "\n").write(to: f, atomically: true, encoding: .utf8)
}

@main
final class App: UIResponder, UIApplicationDelegate, URLSessionDownloadDelegate {
    var woken: (() -> Void)?
    lazy var closed: URLSession = {
        let c = URLSessionConfiguration.background(withIdentifier: "ats.closed")
        c.sessionSendsLaunchEvents = true
        c.isDiscretionary = false
        return URLSession(configuration: c, delegate: self, delegateQueue: .main)
    }()

    func application(_ a: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        _ = closed
        guard a.applicationState != .background else { note("started by iOS"); return true }
        let e = ProcessInfo.processInfo.environment
        Task {
            for at in (e["AT"] ?? "").split(separator: ",") {
                do {
                    let (_, r) = try await URLSession(configuration: .ephemeral).data(for: URLRequest(url: URL(string: "http://\(at)/now")!, timeoutInterval: 8))
                    note("\(at) open: \((r as? HTTPURLResponse)?.statusCode ?? 0)")
                } catch { note("\(at) open: error \((error as NSError).code)") }
            }
            for (name, url) in [("web", "https://www.apple.com/library/test/success.html"), ("mac", "http://127.0.0.1:8799/now"), ("near", "http://\(e["LATER"] ?? "")/now"), ("later", "http://\(e["LATER"] ?? "")/later")] {
                let t = closed.downloadTask(with: URLRequest(url: URL(string: url)!))
                t.taskDescription = name
                t.resume()
            }
            note("waiting")
        }
        return true
    }
    func applicationDidEnterBackground(_ a: UIApplication) { note("left") }
    func application(_ a: UIApplication, handleEventsForBackgroundURLSession id: String, completionHandler: @escaping () -> Void) { note("woken"); woken = completionHandler }
    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo l: URL) {
        note("closed \(downloadTask.taskDescription ?? ""): \((downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0) \((try? String(contentsOf: l, encoding: .utf8))?.prefix(5) ?? "") state \(UIApplication.shared.applicationState.rawValue)")
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) { if let e { note("closed \(task.taskDescription ?? ""): error \((e as NSError).code) \((e as NSError).userInfo)".replacingOccurrences(of: "\n", with: " ")) } }
    func urlSessionDidFinishEvents(forBackgroundURLSession s: URLSession) { woken?(); woken = nil }
}
