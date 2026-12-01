import XCTest
@testable import C8Calendar

/// Checks the special-calendar astronomy against published times (USNO / NASA / timeanddate.com).
final class AstronomyTests: XCTestCase {
    func utc(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0) -> Date {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        return c.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }
    func near(_ a: Date, _ b: Date, minutes: Double, _ what: String) {
        XCTAssertLessThan(abs(a.timeIntervalSince(b)) / 60, minutes, "\(what): got \(a), expected \(b)")
    }

    func testMoonPhases() {
        let ph = Astronomy.phases(from: utc(2024, 4, 1), to: utc(2024, 5, 1))
        let new = ph.first { $0.phase == .new }!, full = ph.first { $0.phase == .full }!
        near(new.date, utc(2024, 4, 8, 18, 21), minutes: 3, "new moon 8 Apr 2024")
        near(full.date, utc(2024, 4, 23, 23, 49), minutes: 3, "full moon 23 Apr 2024")
        let ph2 = Astronomy.phases(from: utc(2025, 3, 1), to: utc(2025, 4, 1))
        near(ph2.first { $0.phase == .full }!.date, utc(2025, 3, 14, 6, 55), minutes: 3, "full moon 14 Mar 2025")
        near(ph2.first { $0.phase == .firstQuarter }!.date, utc(2025, 3, 6, 16, 32), minutes: 3, "first quarter 6 Mar 2025")
        near(ph2.first { $0.phase == .lastQuarter }!.date, utc(2025, 3, 22, 11, 29), minutes: 3, "last quarter 22 Mar 2025")
    }

    func testEclipses() {
        func eclipseNear(_ d: Date) -> Astronomy.EclipseKind? {
            Astronomy.phases(from: d.addingTimeInterval(-86400 * 2), to: d.addingTimeInterval(86400 * 2))
                .compactMap { Astronomy.eclipse(k: $0.k)?.0 }.first
        }
        XCTAssertEqual(eclipseNear(utc(2024, 4, 8, 18)), .totalSolar)
        XCTAssertEqual(eclipseNear(utc(2023, 10, 14, 18)), .annularSolar)
        XCTAssertEqual(eclipseNear(utc(2023, 4, 20, 4)), .hybridSolar)
        XCTAssertEqual(eclipseNear(utc(2025, 9, 21, 19)), .partialSolar)
        XCTAssertEqual(eclipseNear(utc(2025, 3, 14, 7)), .totalLunar)
        XCTAssertEqual(eclipseNear(utc(2024, 9, 18, 2)), .partialLunar)
        XCTAssertEqual(eclipseNear(utc(2024, 3, 25, 7)), .penumbralLunar)
        XCTAssertEqual(eclipseNear(utc(2026, 8, 12, 17)), .totalSolar)
        XCTAssertNil(eclipseNear(utc(2025, 6, 11, 7)), "an ordinary full moon")
        // Whole-year count: 2024 had 4 eclipses (penumbral Mar, total solar Apr, partial lunar Sep, annular Oct).
        let year = Astronomy.phases(from: utc(2024, 1, 1), to: utc(2025, 1, 1)).filter { $0.phase == .new || $0.phase == .full }
        XCTAssertEqual(year.compactMap { Astronomy.eclipse(k: $0.k) }.count, 4)
    }

    func testSeasonsAndPerihelion() {
        near(Astronomy.season(.marchEquinox, year: 2024), utc(2024, 3, 20, 3, 6), minutes: 3, "March equinox 2024")
        near(Astronomy.season(.juneSolstice, year: 2025), utc(2025, 6, 21, 2, 42), minutes: 3, "June solstice 2025")
        near(Astronomy.season(.decemberSolstice, year: 2024), utc(2024, 12, 21, 9, 20), minutes: 3, "December solstice 2024")
        // Only the date is shown for these (the short formula's time can be a few hours off).
        near(Astronomy.perihelion(year: 2025, aphelion: false), utc(2025, 1, 4, 13, 28), minutes: 8 * 60, "perihelion 2025")
        near(Astronomy.perihelion(year: 2025, aphelion: true), utc(2025, 7, 3, 19, 55), minutes: 8 * 60, "aphelion 2025")
        near(Astronomy.perihelion(year: 2026, aphelion: false), utc(2026, 1, 3, 17, 15), minutes: 8 * 60, "perihelion 2026")
    }

    func testSupermoon() {
        // 17 Oct 2024: closest full moon of 2024 (~357,200 km). 24 Feb 2024: farthest (~405,000 km).
        let close = Astronomy.moonDistanceKm(utc(2024, 10, 17, 11, 26))
        XCTAssertEqual(close, 357_200, accuracy: 1_500)
        XCTAssertGreaterThan(Astronomy.moonDistanceKm(utc(2024, 2, 24, 12, 30)), 404_000)
    }

    func testSunTimesNewYork() {
        var ny = Calendar(identifier: .gregorian); ny.timeZone = TimeZone(identifier: "America/New_York")!
        let day = ny.date(from: DateComponents(year: 2025, month: 6, day: 21))!
        let r = Astronomy.sunCrossings(day: day, latitude: 40.7128, longitude: -74.0060, altitude: -0.833, calendar: ny)!
        near(r.rise, utc(2025, 6, 21, 9, 25), minutes: 3, "NYC sunrise")   // 5:25 EDT
        near(r.set, utc(2025, 6, 22, 0, 31), minutes: 3, "NYC sunset")     // 8:31 PM EDT
        // Tromsø in June: midnight sun, no sunset.
        XCTAssertNil(Astronomy.sunCrossings(day: day, latitude: 69.65, longitude: 18.96, altitude: -0.833, calendar: ny))
    }

    func testSpecialCalendarsOffByDefaultAndNames() {
        let year = DateInterval(start: utc(2025, 1, 1), end: utc(2026, 1, 1))
        XCTAssertTrue(SpecialCalendars.events(in: year, enabled: [], location: nil).isEmpty, "nothing unless turned on")
        let ev = SpecialCalendars.events(in: year, enabled: [.moonPhases, .fullMoonNames, .eclipses, .seasons, .meteorShowers], location: nil)
        XCTAssertEqual(ev.filter { $0.title.hasPrefix("🌕") }.count, 12)
        XCTAssertTrue(ev.contains { $0.title.contains("Harvest Moon") })
        XCTAssertTrue(ev.contains { $0.title.contains("Wolf Moon") })
        XCTAssertEqual(ev.filter { $0.kind == .seasons }.count, 4)
        XCTAssertEqual(ev.filter { $0.kind == .eclipses }.count, 4) // 2025: 2 lunar, 2 solar
        XCTAssertTrue(ev.contains { $0.title.contains("Perseids") })
        // 2026 has a Blue Moon (two full moons in May).
        let y26 = SpecialCalendars.events(in: DateInterval(start: utc(2026, 1, 1), end: utc(2027, 1, 1)), enabled: [.fullMoonNames], location: nil)
        XCTAssertTrue(y26.contains { $0.title.contains("Blue Moon") })
        // Sun times only with a location.
        let week = DateInterval(start: utc(2025, 6, 1), end: utc(2025, 6, 8))
        XCTAssertTrue(SpecialCalendars.events(in: week, enabled: [.sunriseSunset], location: nil).isEmpty)
        let sun = SpecialCalendars.events(in: week, enabled: [.sunriseSunset, .goldenHour, .blueHour], location: .init(latitude: 40.71, longitude: -74.0))
        XCTAssertGreaterThanOrEqual(sun.filter { $0.title.contains("Sunrise") }.count, 6)
        XCTAssertTrue(sun.filter { $0.kind == .goldenHour }.allSatisfy { $0.end > $0.start })
    }
}
