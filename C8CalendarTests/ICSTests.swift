import XCTest
@testable import C8Calendar

final class ICSTests: XCTestCase {
    let sample = """
    BEGIN:VCALENDAR\r
    VERSION:2.0\r
    PRODID:-//Test//EN\r
    BEGIN:VEVENT\r
    UID:abc-123\r
    DTSTAMP:20261101T120000Z\r
    DTSTART;TZID=America/New_York:20261102T090000\r
    DTEND;TZID=America/New_York:20261102T093000\r
    SUMMARY:Stand-up\\, daily\r
    DESCRIPTION:Line one\\nLine two that is quite long so that it needs to be fol\r
     ded across lines\r
    RRULE:FREQ=WEEKLY;BYDAY=MO,WE,FR;COUNT=6\r
    EXDATE;TZID=America/New_York:20261104T090000\r
    BEGIN:VALARM\r
    ACTION:DISPLAY\r
    TRIGGER:-PT10M\r
    END:VALARM\r
    END:VEVENT\r
    END:VCALENDAR\r
    """

    func testParseUnfoldAndEscape() throws {
        let s = EventSeries(ics: sample)
        let m = try XCTUnwrap(s.master)
        XCTAssertEqual(m.uid, "abc-123")
        XCTAssertEqual(m.title, "Stand-up, daily")
        XCTAssertEqual(m.notes, "Line one\nLine two that is quite long so that it needs to be folded across lines")
        XCTAssertEqual(m.timeZone.identifier, "America/New_York")
        XCTAssertEqual(m.end.timeIntervalSince(m.start), 1800)
        XCTAssertEqual(m.rrule?.byDay.map(\.weekday), [2, 4, 6])
    }

    func testRecurrenceWithCountAndExdate() {
        let s = EventSeries(ics: sample)
        let range = DateInterval(start: date("2026-10-01"), end: date("2027-01-01"))
        let starts = s.instances(in: range).map(\.start)
        // COUNT=6: Nov 2,4,6,9,11,13 — minus EXDATE Nov 4 → 5 instances
        XCTAssertEqual(starts.count, 5)
        var ny = Calendar(identifier: .gregorian); ny.timeZone = TimeZone(identifier: "America/New_York")!
        XCTAssertEqual(starts.map { ny.component(.day, from: $0) }, [2, 6, 9, 11, 13])
        XCTAssertTrue(starts.allSatisfy { ny.component(.hour, from: $0) == 9 })
    }

    func testRoundTripKeepsUnknownComponents() {
        var m = EventSeries(ics: sample).master!
        m.title = "Renamed"
        let out = ICSWriter.update(sample, with: m)
        XCTAssertTrue(out.contains("BEGIN:VALARM"))
        XCTAssertTrue(out.contains("SUMMARY:Renamed"))
        XCTAssertTrue(out.contains("SEQUENCE:1"))
        XCTAssertEqual(EventSeries(ics: out).master?.title, "Renamed")
        let lines = out.components(separatedBy: "\r\n")
        XCTAssertGreaterThan(lines.count, 10)
        XCTAssertTrue(lines.allSatisfy { $0.utf8.count <= 75 }, "lines must be folded")
    }

    func testMonthlyByDayOrdinal() {
        let r = RRule("FREQ=MONTHLY;BYDAY=-1FR;COUNT=3")!
        var cal = Calendar(identifier: .gregorian); cal.timeZone = .current
        let start = cal.date(from: DateComponents(year: 2026, month: 1, day: 30, hour: 10))!
        let out = r.occurrences(from: start, in: DateInterval(start: start, end: date("2027-01-01")))
        XCTAssertEqual(out.map { cal.component(.day, from: $0) }, [30, 27, 27]) // last Fridays of Jan/Feb/Mar 2026
    }

    func testYearlyAllDay() {
        let e = VEventData(title: "Birthday", start: date("2020-03-05"), end: date("2020-03-06"), allDay: true, rrule: RRule(freq: .yearly))
        let ics = ICSWriter.makeCalendar(e)
        XCTAssertTrue(ics.contains("DTSTART;VALUE=DATE:20200305"))
        let inst = EventSeries(ics: ics).instances(in: DateInterval(start: date("2026-01-01"), end: date("2027-01-01")))
        XCTAssertEqual(inst.count, 1)
        XCTAssertTrue(Calendar.current.isDate(inst[0].start, inSameDayAs: date("2026-03-05")))
        XCTAssertTrue(inst[0].event.allDay)
    }

    func testExcludingOccurrence() {
        let e = VEventData(title: "Daily", start: date("2026-11-01", hour: 8), end: date("2026-11-01", hour: 9), rrule: RRule(freq: .daily))
        let ics = ICSWriter.excluding(date("2026-11-03", hour: 8), from: ICSWriter.makeCalendar(e))
        let n = EventSeries(ics: ics).instances(in: DateInterval(start: date("2026-11-01"), end: date("2026-11-06"))).count
        XCTAssertEqual(n, 4)
    }

    func testOverrideReplacesOccurrence() {
        let ics = """
        BEGIN:VCALENDAR
        BEGIN:VEVENT
        UID:x
        DTSTART:20261102T140000Z
        DTEND:20261102T150000Z
        RRULE:FREQ=DAILY;COUNT=3
        SUMMARY:Base
        END:VEVENT
        BEGIN:VEVENT
        UID:x
        RECURRENCE-ID:20261103T140000Z
        DTSTART:20261103T160000Z
        DTEND:20261103T170000Z
        SUMMARY:Moved
        END:VEVENT
        END:VCALENDAR
        """
        let inst = EventSeries(ics: ics).instances(in: DateInterval(start: date("2026-11-01"), end: date("2026-11-10")))
        XCTAssertEqual(inst.map(\.event.title), ["Base", "Moved", "Base"])
    }

    func testDurationAndWindowsZone() {
        let ics = """
        BEGIN:VCALENDAR
        BEGIN:VEVENT
        UID:y
        DTSTART;TZID=Pacific Standard Time:20261110T100000
        DURATION:PT1H30M
        SUMMARY:Exchange meeting
        END:VEVENT
        END:VCALENDAR
        """
        let m = EventSeries(ics: ics).master!
        XCTAssertEqual(m.timeZone.identifier, "America/Los_Angeles")
        XCTAssertEqual(m.end.timeIntervalSince(m.start), 5400)
    }

    func testMultistatusParsing() {
        let xml = """
        <?xml version="1.0"?>
        <d:multistatus xmlns:d="DAV:" xmlns:cs="http://calendarserver.org/ns/" xmlns:c="urn:ietf:params:xml:ns:caldav">
          <d:response><d:href>/cal/home/work/</d:href>
            <d:propstat><d:prop><d:displayname>Work</d:displayname><d:resourcetype><d:collection/><c:calendar/></d:resourcetype>
              <cs:getctag>42</cs:getctag>
              <c:supported-calendar-component-set><c:comp name="VEVENT"/></c:supported-calendar-component-set></d:prop>
              <d:status>HTTP/1.1 200 OK</d:status></d:propstat>
            <d:propstat><d:prop><x:calendar-color xmlns:x="http://apple.com/ns/ical/"/></d:prop><d:status>HTTP/1.1 404 Not Found</d:status></d:propstat>
          </d:response>
        </d:multistatus>
        """
        let r = DAVResponse.parseMultistatus(Data(xml.utf8))
        XCTAssertEqual(r.count, 1)
        XCTAssertEqual(r[0].props["displayname"]?.trimmed, "Work")
        XCTAssertEqual(r[0].props["getctag"]?.trimmed, "42")
        XCTAssertNil(r[0].props["calendar-color"])
        XCTAssertEqual(r[0].props["supported-calendar-component-set"]?.children.first?.attributes["name"], "VEVENT")
    }

    private func date(_ s: String, hour: Int = 0) -> Date {
        let p = s.split(separator: "-").map { Int($0)! }
        return Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: hour))!
    }
}
