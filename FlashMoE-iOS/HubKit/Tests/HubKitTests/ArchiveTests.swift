import XCTest
@testable import HubKit

final class ArchiveTests: XCTestCase {
    /// Built with Python's tarfile like a GitHub tarball: pax global header, a top
    /// folder, a 144-character path (pax "path" record), a symlink and an empty file.
    static let fixture = "H4sIAAAAAAAC/+2YP07DMByFPXMKqyww1LGdf1MlkKjUBQlxA5O4bUTiRKmR0iNxDi5GQgdQoGLBJlLeNyRWFg9P3/s5ZgELbh5Ut9Eq1y1xAj9x7s25jD/Xw3fBRSoI3REPvBysavvtyTyRgmZ1VWljV+opEzLM9faCgLlQL9vlKfjA2R6D1EkUnff/2zqNBCc0hv8+839c397dr1mVe89f8HH/J0nf/xz5O+eSbnRZ1qh8+H9os6BShWHN0bP/cuy/iFIO/33QtIWxV4v922vfAotr9MDMYBP4/5OhHM9/KSShHfx3jogj2ii7X30ZBLnWzb89tkWpme0smsj3/HeW6e/n/5H/Mo05zv9eKGuz+ygA+DZ3/8vCPE/j/kf0U6k//0tnNxLw/4f8ddXY4zB6J5B/yPH/BwAAAAAAAAAA/BnviHLtpgAoAAA="

    func testExtractsGitHubStyleTarball() throws {
        let gz = Data(base64Encoded: Self.fixture)!
        let entries = TarGz.stripTopFolder(try TarGz.extract(gz))
        let byPath = Dictionary(entries.map { ($0.path, $0.data) }, uniquingKeysWith: { a, _ in a })
        XCTAssertEqual(Set(byPath.keys), ["README.md", "src/main.py", String(repeating: "deep/", count: 25) + "file.txt", "empty.txt"])
        XCTAssertEqual(byPath["README.md"], Data("# Hello\n".utf8))
        XCTAssertEqual(String(data: byPath["src/main.py"]!, encoding: .utf8), "print(\"héllo\")\n")
        XCTAssertEqual(byPath["empty.txt"], Data())
    }

    func testSizeLimitsAndBadInput() throws {
        let gz = Data(base64Encoded: Self.fixture)!
        let small = try TarGz.extract(gz, maxFileSize: 9)   // "long path\n" is 10 bytes
        XCTAssertFalse(small.contains { $0.path.hasSuffix("file.txt") })
        XCTAssertThrowsError(try TarGz.extract(gz, maxTotal: 1000))
        XCTAssertThrowsError(try TarGz.extract(Data("not gzip at all, just text".utf8)))
        XCTAssertThrowsError(try TarGz.extract(gz.prefix(gz.count - 20)))
    }

    func testGitBlobShaMatchesGit() {
        // `printf '# Hello\n' | git hash-object --stdin`, and the empty blob
        XCTAssertEqual(GitBlob.sha(Data("# Hello\n".utf8)), "fec56017dc1b1ac87ad6e54e3cb3a20bb8dcc5ab")
        XCTAssertEqual(GitBlob.sha(Data()), "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391")
    }
}
