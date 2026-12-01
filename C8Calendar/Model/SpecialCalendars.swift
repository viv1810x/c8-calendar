import Foundation

/// Optional built-in calendars (moon, sky, photography…). All off by default; turned on in Settings → Special Calendars.
/// Events are calculated on the device (see Astronomy.swift), are read-only and are never uploaded.
enum SpecialKind: String, CaseIterable, Identifiable {
    case moonPhases, fullMoonNames, supermoons, eclipses
    case seasons, meteorShowers, perihelion, darkSky
    case sunriseSunset, goldenHour, blueHour, astroNight
    case daylightSaving

    var id: String { rawValue }

    enum Group: String, CaseIterable { case moon = "Moon", sky = "Sky & Seasons", photography = "Photography", other = "Other"
        var colorHex: String {
            switch self { case .moon: return "#7C7F9E"; case .sky: return "#5B5BD6"; case .photography: return "#E2A100"; case .other: return "#687076" }
        }
    }

    var group: Group {
        switch self {
        case .moonPhases, .fullMoonNames, .supermoons, .eclipses: return .moon
        case .seasons, .meteorShowers, .perihelion, .darkSky: return .sky
        case .sunriseSunset, .goldenHour, .blueHour, .astroNight: return .photography
        case .daylightSaving: return .other
        }
    }

    var title: String {
        switch self {
        case .moonPhases: return "Moon phases"
        case .fullMoonNames: return "Full moon names"
        case .supermoons: return "Supermoons & micromoons"
        case .eclipses: return "Solar & lunar eclipses"
        case .seasons: return "Equinoxes & solstices"
        case .meteorShowers: return "Meteor shower peaks"
        case .perihelion: return "Earth closest & farthest from the Sun"
        case .darkSky: return "Dark-sky windows (astrophotography)"
        case .sunriseSunset: return "Sunrise & sunset"
        case .goldenHour: return "Golden hour"
        case .blueHour: return "Blue hour"
        case .astroNight: return "Astronomical night (true dark)"
        case .daylightSaving: return "Daylight saving time changes"
        }
    }

    var detail: String {
        switch self {
        case .moonPhases: return "New moon, first quarter, full moon, last quarter."
        case .fullMoonNames: return "Wolf, Snow, Worm, Pink, Flower, Strawberry, Buck, Sturgeon, Harvest, Hunter's, Beaver, Cold and Blue moons."
        case .supermoons: return "Full moons when the Moon is closest to (or farthest from) Earth."
        case .eclipses: return "Total, annular, hybrid and partial solar eclipses; total, partial and penumbral lunar eclipses."
        case .seasons: return "The start of each astronomical season."
        case .meteorShowers: return "Quadrantids, Lyrids, Perseids, Geminids and more (peak nights, approximate)."
        case .perihelion: return "Perihelion in early January, aphelion in early July."
        case .darkSky: return "The moonless nights around each new moon, best for Milky Way and deep-sky shots."
        case .sunriseSunset: return "For your location."
        case .goldenHour: return "Warm, soft light after sunrise and before sunset (sun between −4° and 6°)."
        case .blueHour: return "Deep blue twilight (sun between −6° and −4°)."
        case .astroNight: return "When the sky is fully dark (sun more than 18° below the horizon)."
        case .daylightSaving: return "When the clocks change in your time zone."
        }
    }

    var symbol: String {
        switch self {
        case .moonPhases: return "moonphase.full.moon"
        case .fullMoonNames: return "moon.circle"
        case .supermoons: return "plus.magnifyingglass"
        case .eclipses: return "circle.lefthalf.filled"
        case .seasons: return "leaf"
        case .meteorShowers: return "sparkles"
        case .perihelion: return "sun.max"
        case .darkSky: return "moon.stars"
        case .sunriseSunset: return "sunrise"
        case .goldenHour: return "sun.horizon"
        case .blueHour: return "camera.aperture"
        case .astroNight: return "moon.zzz"
        case .daylightSaving: return "clock.arrow.2.circlepath"
        }
    }

    var needsLocation: Bool { group == .photography }
}

struct SpecialEvent {
    var id: String
    var kind: SpecialKind
    var title: String
    var notes: String
    var start: Date
    var end: Date
    var allDay: Bool
}

enum SpecialCalendars {
    struct Location { var latitude: Double; var longitude: Double }

    static let meteorShowers: [(month: Int, day: Int, name: String, rate: Int)] = [
        (1, 3, "Quadrantids", 110), (4, 22, "Lyrids", 18), (5, 6, "Eta Aquariids", 50), (7, 30, "Southern Delta Aquariids", 25),
        (8, 12, "Perseids", 100), (10, 8, "Draconids", 10), (10, 21, "Orionids", 20), (11, 17, "Leonids", 15),
        (12, 14, "Geminids", 150), (12, 22, "Ursids", 10),
    ]
    static let moonNames = ["Wolf Moon", "Snow Moon", "Worm Moon", "Pink Moon", "Flower Moon", "Strawberry Moon",
                            "Buck Moon", "Sturgeon Moon", "Corn Moon", "Hunter's Moon", "Beaver Moon", "Cold Moon"]

    static func events(in range: DateInterval, enabled: Set<SpecialKind>, location: Location?, calendar cal: Calendar = .current) -> [SpecialEvent] {
        guard !enabled.isEmpty else { return [] }
        var out: [SpecialEvent] = []
        let tf = DateFormatter()
        tf.timeStyle = .short
        tf.dateStyle = .none
        func time(_ d: Date) -> String { tf.string(from: d) }
        func allDay(_ id: String, _ kind: SpecialKind, _ title: String, at d: Date, notes: String, days: Int = 1) {
            let s = cal.startOfDay(for: d)
            out.append(SpecialEvent(id: "special:\(id)", kind: kind, title: title, notes: notes, start: s,
                                    end: cal.date(byAdding: .day, value: days, to: s)!, allDay: true))
        }
        let years = cal.component(.year, from: range.start)...cal.component(.year, from: range.end)

        // Moon: phases, names, super/micro, eclipses, dark-sky windows.
        let moon: Set<SpecialKind> = [.moonPhases, .fullMoonNames, .supermoons, .eclipses, .darkSky]
        if !enabled.isDisjoint(with: moon) {
            // A month of margin each side so "Blue Moon" and the dark-sky windows see their neighbours.
            let phases = Astronomy.phases(from: range.start.addingTimeInterval(-40 * 86400), to: range.end.addingTimeInterval(40 * 86400))
            let fulls = phases.filter { $0.phase == .full }
            for p in phases {
                let key = Int(p.date.timeIntervalSince1970)
                if p.phase == .full {
                    var labels: [String] = []
                    var notes = "Exact time: \(time(p.date))."
                    if enabled.contains(.fullMoonNames) {
                        labels.append(fullMoonName(p, among: fulls, calendar: cal))
                    }
                    if enabled.contains(.supermoons) {
                        let km = Astronomy.moonDistanceKm(p.date)
                        if km <= 362_000 { labels.append("Supermoon"); notes += " The Moon is about \(Int(km / 1000) * 1000) km away, near its closest." }
                        else if km >= 405_000 { labels.append("Micromoon"); notes += " The Moon is about \(Int(km / 1000) * 1000) km away, near its farthest." }
                    }
                    if enabled.contains(.moonPhases) || !labels.isEmpty, range.contains(p.date) {
                        let title = (["🌕 Full Moon"] + labels).joined(separator: " · ")
                        allDay("moon:\(key)", labels.contains("Supermoon") || labels.contains("Micromoon") ? .supermoons : .moonPhases, title, at: p.date, notes: notes)
                    }
                } else if enabled.contains(.moonPhases), range.contains(p.date) {
                    allDay("moon:\(key)", .moonPhases, "\(p.phase.symbol) \(p.phase.title)", at: p.date, notes: "Exact time: \(time(p.date)).")
                }
                if enabled.contains(.eclipses), p.phase == .new || p.phase == .full, let (kind, when) = Astronomy.eclipse(k: p.k), range.contains(when) {
                    allDay("eclipse:\(Int(when.timeIntervalSince1970))", .eclipses, kind.rawValue, at: when,
                           notes: "Greatest eclipse at \(time(when)). Visible only from parts of the world; check an eclipse map for your area.")
                }
                if enabled.contains(.darkSky), p.phase == .new {
                    let s = cal.date(byAdding: .day, value: -2, to: cal.startOfDay(for: p.date))!
                    let e = cal.date(byAdding: .day, value: 3, to: cal.startOfDay(for: p.date))!
                    if s < range.end && e > range.start {
                        out.append(SpecialEvent(id: "special:dark:\(key)", kind: .darkSky, title: "✨ Dark-sky window",
                                                notes: "New moon \(cal.startOfDay(for: p.date).formatted(date: .abbreviated, time: .omitted)) at \(time(p.date)). Moonless nights: best for the Milky Way and deep-sky photography.",
                                                start: s, end: e, allDay: true))
                    }
                }
            }
        }

        for y in years {
            if enabled.contains(.seasons) {
                for s in Astronomy.Season.allCases {
                    let d = Astronomy.season(s, year: y)
                    if range.contains(d) { allDay("season:\(y):\(s.rawValue)", .seasons, s.title, at: d, notes: "Exact time: \(time(d)).") }
                }
            }
            if enabled.contains(.perihelion) {
                let p = Astronomy.perihelion(year: y, aphelion: false), a = Astronomy.perihelion(year: y, aphelion: true)
                // The date is reliable; the time from this formula can be off by a few hours, so it isn't shown.
                if range.contains(p) { allDay("peri:\(y)", .perihelion, "Earth at perihelion", at: p, notes: "Earth is closest to the Sun today, about 147.1 million km away.") }
                if range.contains(a) { allDay("aph:\(y)", .perihelion, "Earth at aphelion", at: a, notes: "Earth is farthest from the Sun today, about 152.1 million km away.") }
            }
            if enabled.contains(.meteorShowers) {
                for m in meteorShowers {
                    guard let d = cal.date(from: DateComponents(year: y, month: m.month, day: m.day)), range.contains(d) else { continue }
                    allDay("meteor:\(y):\(m.name)", .meteorShowers, "☄️ \(m.name) peak", at: d,
                           notes: "Up to about \(m.rate) meteors an hour under dark skies. Best after midnight; the peak can shift by a day.")
                }
            }
        }

        if enabled.contains(.daylightSaving) {
            let tz = cal.timeZone
            var cursor = range.start
            while let t = tz.nextDaylightSavingTimeTransition(after: cursor), t < range.end {
                let before = tz.secondsFromGMT(for: t.addingTimeInterval(-1)), after = tz.secondsFromGMT(for: t)
                let forward = after > before
                let mins = abs(after - before) / 60
                let amount = mins % 60 == 0 ? "\(mins / 60) hour\(mins == 60 ? "" : "s")" : "\(mins) minutes"
                allDay("dst:\(Int(t.timeIntervalSince1970))", .daylightSaving, forward ? "Daylight saving time begins" : "Daylight saving time ends",
                       at: t, notes: "Clocks go \(forward ? "forward" : "back") \(amount) at \(time(t)).")
                cursor = t
            }
        }

        // Photography: needs a location.
        let photo: Set<SpecialKind> = [.sunriseSunset, .goldenHour, .blueHour, .astroNight]
        if let loc = location, !enabled.isDisjoint(with: photo) {
            var day = cal.startOfDay(for: range.start)
            var count = 0
            while day < range.end && count < 800 {
                count += 1
                func cross(_ alt: Double, _ d: Date = day) -> (rise: Date, set: Date)? {
                    Astronomy.sunCrossings(day: d, latitude: loc.latitude, longitude: loc.longitude, altitude: alt, calendar: cal)
                }
                let key = Int(day.timeIntervalSince1970)
                func timed(_ id: String, _ kind: SpecialKind, _ title: String, _ s: Date, _ e: Date, _ notes: String) {
                    if s < range.end && e >= range.start { out.append(SpecialEvent(id: "special:\(id):\(key)", kind: kind, title: title, notes: notes, start: s, end: e, allDay: false)) }
                }
                if enabled.contains(.sunriseSunset), let r = cross(-0.833) {
                    timed("sunrise", .sunriseSunset, "🌅 Sunrise", r.rise, r.rise, "Sunrise at \(time(r.rise)).")
                    timed("sunset", .sunriseSunset, "🌇 Sunset", r.set, r.set, "Sunset at \(time(r.set)).")
                }
                if enabled.contains(.goldenHour), let lo = cross(-4) {
                    let hi = cross(6)
                    timed("golden-am", .goldenHour, "Golden hour", lo.rise, hi?.rise ?? lo.rise.addingTimeInterval(3600), "Soft, warm light after sunrise.")
                    timed("golden-pm", .goldenHour, "Golden hour", hi?.set ?? lo.set.addingTimeInterval(-3600), lo.set, "Soft, warm light before sunset.")
                }
                if enabled.contains(.blueHour), let lo = cross(-6), let hi = cross(-4) {
                    timed("blue-am", .blueHour, "Blue hour", lo.rise, hi.rise, "Deep blue twilight before sunrise.")
                    timed("blue-pm", .blueHour, "Blue hour", hi.set, lo.set, "Deep blue twilight after sunset.")
                }
                if enabled.contains(.astroNight), let tonight = cross(-18),
                   let next = cross(-18, cal.date(byAdding: .day, value: 1, to: day)!) {
                    timed("astronight", .astroNight, "Astronomical night", tonight.set, next.rise, "The sky is fully dark until \(time(next.rise)).")
                }
                day = cal.date(byAdding: .day, value: 1, to: day)!
            }
        }
        return out
    }

    /// Traditional name of a full moon: Harvest Moon is the one nearest the September equinox (Hunter's follows),
    /// a second full moon in the same month is a Blue Moon.
    static func fullMoonName(_ p: Astronomy.PhaseEvent, among fulls: [Astronomy.PhaseEvent], calendar cal: Calendar) -> String {
        let month = cal.component(.month, from: p.date), year = cal.component(.year, from: p.date)
        if let prev = fulls.last(where: { $0.date < p.date }), cal.isDate(prev.date, equalTo: p.date, toGranularity: .month) {
            return "Blue Moon"
        }
        let eq = Astronomy.season(.septemberEquinox, year: year)
        let nearest = fulls.filter { cal.component(.year, from: $0.date) == year }
            .min { abs($0.date.timeIntervalSince(eq)) < abs($1.date.timeIntervalSince(eq)) }
        if let nearest, abs(nearest.date.timeIntervalSince(p.date)) < 3600 { return "Harvest Moon" }
        if let nearest, p.date > nearest.date, p.date.timeIntervalSince(nearest.date) < 32 * 86400 { return "Hunter's Moon" }
        return moonNames[month - 1]
    }
}
