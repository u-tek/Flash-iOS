import Foundation; import FoundationNetworking
// Apple's streaming answer, for running these files on Linux only: here it comes all at once
extension URLSession {
    func bytes(for r: URLRequest) async throws -> (AsyncThrowingStream<UInt8, Error>, URLResponse) {
        let (d, response) = try await data(for: r)
        return (AsyncThrowingStream { c in for b in d { c.yield(b) }; c.finish() }, response)
    }
}
