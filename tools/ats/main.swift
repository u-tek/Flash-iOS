// Asks addresses over plain http with the app's own network rules (its Info.plist), in the simulator.
import Foundation

final class Waiter: NSObject, URLSessionDownloadDelegate {
    let done = DispatchSemaphore(value: 0)
    var says = "nothing"
    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo l: URL) { says = "\((downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0)" }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) { if let e { says = "error \((e as NSError).code)" }; done.signal() }
}
let key = ProcessInfo.processInfo.environment["KEY"] ?? ""
for at in (ProcessInfo.processInfo.environment["AT"] ?? "").split(separator: ",") {
    var r = URLRequest(url: URL(string: "http://\(at)/pc/hello")!, timeoutInterval: 8)
    r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
    let c = URLSessionConfiguration.background(withIdentifier: "ats.\(UUID().uuidString)")
    c.isDiscretionary = false
    c.timeoutIntervalForResource = 10
    for (name, config) in [("open", URLSessionConfiguration.ephemeral), ("closed", c)] {
        let w = Waiter(), s = URLSession(configuration: config, delegate: w, delegateQueue: nil)
        s.downloadTask(with: r).resume()
        print("ATS \(at) \(name): \(w.done.wait(timeout: .now() + 14) == .success ? w.says : "no answer")")
    }
}
print("ATS done")
exit(0)
