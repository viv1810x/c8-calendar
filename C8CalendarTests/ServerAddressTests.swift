import XCTest
@testable import C8Calendar

/// What happens to the address people type in Add Account.
final class ServerAddressTests: XCTestCase {
    func testNextcloudWithoutSchemeTriesHttpsThenHttp() {
        // Nextcloud on a home server often runs plain http on a custom port (e.g. :8080).
        XCTAssertEqual(AccountKind.nextcloud.candidateURLs(typed: "100.94.10.52:8080"),
                       ["https://100.94.10.52:8080/remote.php/dav/", "http://100.94.10.52:8080/remote.php/dav/"])
        XCTAssertEqual(AccountKind.nextcloud.candidateURLs(typed: "http://192.168.1.164:8080"), ["http://192.168.1.164:8080/remote.php/dav/"])
        XCTAssertEqual(AccountKind.nextcloud.candidateURLs(typed: "https://cloud.example.com/remote.php/dav"), ["https://cloud.example.com/remote.php/dav"])
    }

    func testC8ServerDefaultsToHttpAndPort5232() {
        XCTAssertEqual(AccountKind.c8server.candidateURLs(typed: "192.168.1.10"), ["http://192.168.1.10:5232", "https://192.168.1.10"])
        XCTAssertEqual(AccountKind.c8server.candidateURLs(typed: "box.tail1234.ts.net"), ["http://box.tail1234.ts.net", "https://box.tail1234.ts.net"])
    }

    func testICloudIgnoresTypedAddress() {
        XCTAssertEqual(AccountKind.icloud.candidateURLs(typed: "whatever"), ["https://caldav.icloud.com/"])
    }

    /// Optional live probe: NEXTCLOUD_PROBE_URL=https://host:8443/ — with a wrong password the server must answer
    /// "unauthorized" (reachable), not a connection error. Checks the https→http redirect workaround.
    func testLiveServerAnswersWithUnauthorized() async throws {
        guard let s = ProcessInfo.processInfo.environment["NEXTCLOUD_PROBE_URL"] else { throw XCTSkip("NEXTCLOUD_PROBE_URL not set") }
        let client = CalDAVClient(username: "probe-user", password: "wrong-password")
        do {
            _ = try await client.discover(URL(string: s)!)
            XCTFail("a wrong password should not succeed")
        } catch CalDAVError.unauthorized {
            // reached the server
        }
    }
}
