import XCTest
import Security
@testable import C8Calendar

final class KeychainTests: XCTestCase {
    /// The GitHub Mac build is signed without a team, so the data-protection keychain refuses it (-34018).
    /// The password must still land in a real keychain, not the debug-only fallback.
    func testPasswordIsReallyStored() throws {
        let id = UUID()
        defer { Keychain.delete(id) }
        XCTAssertTrue(Keychain.set("probe-secret", for: id))
        UserDefaults.standard.removeObject(forKey: "debug-pw-\(id.uuidString)") // ignore the debug fallback
        #if targetEnvironment(macCatalyst)
        XCTAssertEqual(Keychain.get(id), "probe-secret")
        #endif
        Keychain.delete(id)
        XCTAssertEqual(Keychain.get(id), "")
    }
}
