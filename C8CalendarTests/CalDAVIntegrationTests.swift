import XCTest
import SwiftData
@testable import C8Calendar

/// Runs against a real CalDAV server when CALDAV_URL is set (e.g. a local Radicale):
///   TEST_RUNNER_CALDAV_URL=http://127.0.0.1:5232/ TEST_RUNNER_CALDAV_USER=test xcodebuild test …
@MainActor
final class CalDAVIntegrationTests: XCTestCase {
    var url: URL!
    var user = ""
    var pass = ""

    override func setUp() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let s = env["CALDAV_URL"], let u = URL(string: s) else { throw XCTSkip("CALDAV_URL not set") }
        url = u; user = env["CALDAV_USER"] ?? "test"; pass = env["CALDAV_PASS"] ?? "x"
    }

    func testFullSyncCycle() async throws {
        let client = CalDAVClient(username: user, password: pass)
        let maybeHome = try await client.homeSet(url)
        let home = try XCTUnwrap(maybeHome)

        let store = CalendarStore(inMemory: true)
        let acc = Account(name: "Radicale", kind: .caldav, serverURL: url.absoluteString, username: user)
        store.context.insert(acc)
        Keychain.set(pass, for: acc.id)

        // 1. Create a calendar on the server through the app.
        let name = "Test \(UUID().uuidString.prefix(6))"
        let cal = try await store.engine.createCalendar(in: acc, name: name, colorHex: "#30A46C")
        let calURL = try XCTUnwrap(cal.remoteURL.flatMap(URL.init(string:)))
        let listed = try await client.listCalendars(home: home)
        XCTAssertTrue(listed.contains { $0.name == name }, "MKCALENDAR should create it")

        // 2. Create an event locally, sync, and see it on the server.
        let start = Date().addingTimeInterval(3600)
        store.save(EventDraft(data: VEventData(title: "From app", location: "Home", start: start, end: start.addingTimeInterval(1800)),
                              target: .stored(cal.id), resourceID: nil, deviceEventID: nil))
        await store.sync(acc)
        XCTAssertNil(acc.lastError, acc.lastError ?? "")
        var remote = try await client.etags(calURL)
        XCTAssertEqual(remote.count, 1)
        let ev = try XCTUnwrap(cal.events?.first)
        XCTAssertFalse(ev.needsUpload)
        XCTAssertNotNil(ev.remoteURL)

        // 3. Another client edits it on the server → the app picks it up.
        let r = try await client.multiget(calURL, urls: [URL(string: ev.remoteURL!)!]).first!
        var data = EventSeries(ics: r.ics).master!
        data.title = "Edited elsewhere"
        _ = try await client.put(r.url, ics: ICSWriter.update(r.ics, with: data), etag: r.etag)
        await store.sync(acc)
        XCTAssertEqual(cal.events?.first?.title, "Edited elsewhere")

        // 4. A new event created elsewhere (recurring) arrives, then we delete one occurrence.
        let rec = VEventData(title: "Weekly sync", start: start, end: start.addingTimeInterval(3600), rrule: RRule(freq: .weekly, count: 4))
        _ = try await client.put(calURL.appendingPathComponent("\(rec.uid).ics"), ics: ICSWriter.makeCalendar(rec), etag: nil)
        await store.sync(acc)
        XCTAssertEqual(cal.events?.count, 2)
        let range = DateInterval(start: start.addingTimeInterval(-60), end: start.addingTimeInterval(86400 * 40))
        let weekly = store.occurrences(in: range).filter { $0.title == "Weekly sync" }
        XCTAssertEqual(weekly.count, 4)
        store.delete(weekly[1], wholeSeries: false)
        await store.sync(acc)
        XCTAssertEqual(store.occurrences(in: range).filter { $0.title == "Weekly sync" }.count, 3)
        let serverCopy = try await client.multiget(calURL, urls: [calURL.appendingPathComponent("\(rec.uid).ics")]).first!
        XCTAssertTrue(serverCopy.ics.contains("EXDATE"))

        // 5. Move a device calendar's events up to the server.
        let local = Account(name: "On My Device", kind: .local)
        store.context.insert(local)
        let localCal = CalendarSource(name: "Local", colorHex: "#2F6FED", account: local)
        store.context.insert(localCal)
        store.context.insert(EventResource(ics: ICSWriter.makeCalendar(VEventData(title: "Was local", start: start, end: start.addingTimeInterval(600))), calendar: localCal))
        try store.context.save()
        store.engine.moveEvents(from: localCal, to: cal)
        await store.sync(acc)
        remote = try await client.etags(calURL)
        XCTAssertEqual(remote.count, 3)
        XCTAssertEqual(localCal.events?.count ?? 0, 0)

        // 6. Delete the whole event from the app → gone on the server.
        let first = store.occurrences(in: range).first { $0.title == "Edited elsewhere" }!
        store.delete(first, wholeSeries: true)
        await store.sync(acc)
        remote = try await client.etags(calURL)
        XCTAssertEqual(remote.count, 2)

        // 7. Discovery from the server root finds the calendar too.
        let found = try await client.discover(url)
        XCTAssertTrue(found.contains { $0.url.absoluteString == calURL.absoluteString })

        // Clean up the test calendar.
        try await client.send(calURL, method: "DELETE", accept: [200, 204])
    }
}
