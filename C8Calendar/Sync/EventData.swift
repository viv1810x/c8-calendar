import Foundation

/// One VEVENT, decoded into the fields the app shows and edits.
struct VEventData: Equatable {
    var uid: String
    var title: String
    var location: String
    var notes: String
    var url: String
    var start: Date
    var end: Date
    var allDay: Bool
    var timeZone: TimeZone
    var rrule: RRule?
    var exdates: [Date]
    var recurrenceID: Date?
    var status: String?

    init(uid: String = UUID().uuidString, title: String = "", location: String = "", notes: String = "", url: String = "",
         start: Date, end: Date, allDay: Bool = false, timeZone: TimeZone = .current, rrule: RRule? = nil,
         exdates: [Date] = [], recurrenceID: Date? = nil, status: String? = nil) {
        self.uid = uid; self.title = title; self.location = location; self.notes = notes; self.url = url
        self.start = start; self.end = end; self.allDay = allDay; self.timeZone = timeZone; self.rrule = rrule
        self.exdates = exdates; self.recurrenceID = recurrenceID; self.status = status
    }

    init?(_ c: ICSComponent) {
        guard c.name == "VEVENT", let s = ICS.date(c.first("DTSTART")) else { return nil }
        uid = c.text("UID") ?? UUID().uuidString
        title = c.text("SUMMARY") ?? ""
        location = c.text("LOCATION") ?? ""
        notes = c.text("DESCRIPTION") ?? ""
        url = c.first("URL")?.value ?? ""
        start = s.date; allDay = s.allDay; timeZone = s.timeZone
        if let e = ICS.date(c.first("DTEND")), e.date > s.date {
            end = e.date
        } else if let d = c.first("DURATION").flatMap({ ICS.duration($0.value) }), d > 0 {
            end = s.date.addingTimeInterval(d)
        } else {
            end = s.allDay ? Calendar.current.date(byAdding: .day, value: 1, to: s.date)! : s.date
        }
        rrule = c.first("RRULE").flatMap { RRule($0.value, timeZone: s.timeZone) }
        exdates = c.all("EXDATE").flatMap(ICS.dates)
        recurrenceID = ICS.date(c.first("RECURRENCE-ID"))?.date
        status = c.first("STATUS")?.value.uppercased()
    }
}

/// A calendar object resource: a master event plus any edited single occurrences.
struct EventSeries {
    var master: VEventData?
    var overrides: [VEventData]

    init(ics: String) {
        let events = ICS.parse(ics).flatMap { $0.name == "VCALENDAR" ? $0.children : [$0] }.compactMap(VEventData.init)
        master = events.first { $0.recurrenceID == nil }
        overrides = events.filter { $0.recurrenceID != nil }
        if master == nil, let first = overrides.first, overrides.count == 1 { master = first; overrides = [] }
    }

    struct Instance { var event: VEventData; var start: Date; var end: Date; var isRecurring: Bool }

    func instances(in range: DateInterval) -> [Instance] {
        guard let master else { return overrides.filter { overlaps($0.start, $0.end, range) }.map { Instance(event: $0, start: $0.start, end: $0.end, isRecurring: true) } }
        var out: [Instance] = []
        if let rule = master.rrule {
            let duration = master.end.timeIntervalSince(master.start)
            let overrideKeys = Set(overrides.compactMap { $0.recurrenceID.map { key($0, allDay: master.allDay) } })
            let ex = Set(master.exdates.map { key($0, allDay: master.allDay) })
            let lookbehind = DateInterval(start: range.start.addingTimeInterval(-max(duration, 0)), end: range.end)
            for s in rule.occurrences(from: master.start, in: lookbehind, timeZone: master.allDay ? .current : master.timeZone) {
                let k = key(s, allDay: master.allDay)
                if ex.contains(k) || overrideKeys.contains(k) { continue }
                let e = master.allDay ? Calendar.current.date(byAdding: .day, value: dayCount(master), to: s)! : s.addingTimeInterval(duration)
                if overlaps(s, e, range) { out.append(Instance(event: master, start: s, end: e, isRecurring: true)) }
            }
            for o in overrides where overlaps(o.start, o.end, range) && o.status != "CANCELLED" {
                out.append(Instance(event: o, start: o.start, end: o.end, isRecurring: true))
            }
        } else if overlaps(master.start, master.end, range) {
            out.append(Instance(event: master, start: master.start, end: master.end, isRecurring: false))
        }
        return out.sorted { $0.start < $1.start }
    }

    private func dayCount(_ e: VEventData) -> Int {
        max(1, Calendar.current.dateComponents([.day], from: e.start, to: e.end).day ?? 1)
    }
    private func key(_ d: Date, allDay: Bool) -> Int {
        allDay ? Int(Calendar.current.startOfDay(for: d).timeIntervalSince1970 / 3600) : Int(d.timeIntervalSince1970)
    }
    private func overlaps(_ s: Date, _ e: Date, _ r: DateInterval) -> Bool {
        e == s ? (s >= r.start && s < r.end) : (s < r.end && e > r.start)
    }
}

// MARK: - Writing

enum ICSWriter {
    static let prodID = "-//C8 Server//C8 Calendar 1.0//EN"

    /// Creates a brand-new VCALENDAR for an event.
    static func makeCalendar(_ e: VEventData) -> String {
        var cal = ICSComponent(name: "VCALENDAR")
        cal.properties = [ICSProperty("VERSION", "2.0"), ICSProperty("PRODID", prodID), ICSProperty("CALSCALE", "GREGORIAN")]
        var ev = ICSComponent(name: "VEVENT")
        ev.set(ICSProperty("UID", e.uid))
        ev.set(ICSProperty("DTSTAMP", ICS.format(Date())))
        ev.set(ICSProperty("CREATED", ICS.format(Date())))
        apply(e, to: &ev)
        if !e.allDay && e.rrule != nil { cal.children.append(ICS.vtimezone(e.timeZone, around: e.start)) }
        cal.children.append(ev)
        return cal.serialized()
    }

    /// Updates the master event inside existing ICS text, keeping everything we don't understand.
    static func update(_ ics: String, with e: VEventData) -> String {
        var roots = ICS.parse(ics)
        guard let ci = roots.firstIndex(where: { $0.name == "VCALENDAR" }),
              let ei = roots[ci].children.firstIndex(where: { $0.name == "VEVENT" && $0.first("RECURRENCE-ID") == nil })
                ?? roots[ci].children.firstIndex(where: { $0.name == "VEVENT" })
        else { return makeCalendar(e) }
        var ev = roots[ci].children[ei]
        apply(e, to: &ev)
        let seq = Int(ev.first("SEQUENCE")?.value ?? "0") ?? 0
        ev.set(ICSProperty("SEQUENCE", String(seq + 1)))
        ev.set(ICSProperty("DTSTAMP", ICS.format(Date())))
        roots[ci].children[ei] = ev
        if !e.allDay && e.rrule != nil,
           !roots[ci].children.contains(where: { $0.name == "VTIMEZONE" && $0.first("TZID")?.value == e.timeZone.identifier }) {
            roots[ci].children.insert(ICS.vtimezone(e.timeZone, around: e.start), at: 0)
        }
        return roots[ci].serialized()
    }

    /// Removes one occurrence from a recurring series (adds an EXDATE, drops any override for it).
    static func excluding(_ occurrence: Date, from ics: String) -> String {
        var roots = ICS.parse(ics)
        guard let ci = roots.firstIndex(where: { $0.name == "VCALENDAR" }) else { return ics }
        guard let ei = roots[ci].children.firstIndex(where: { $0.name == "VEVENT" && $0.first("RECURRENCE-ID") == nil }),
              let master = VEventData(roots[ci].children[ei]) else { return ics }
        let same: (Date) -> Bool = { d in
            master.allDay ? Calendar.current.isDate(d, inSameDayAs: occurrence) : abs(d.timeIntervalSince(occurrence)) < 1
        }
        roots[ci].children.removeAll { c in
            c.name == "VEVENT" && (ICS.date(c.first("RECURRENCE-ID")).map { same($0.date) } ?? false)
        }
        let idx = roots[ci].children.firstIndex(where: { $0.name == "VEVENT" && $0.first("RECURRENCE-ID") == nil })!
        // EXDATE must use the same form as DTSTART (date, zoned local time, or UTC).
        let tzid = roots[ci].children[idx].first("DTSTART")?.param("TZID")
        let prop: ICSProperty
        if let tzid, !master.allDay {
            prop = ICSProperty("EXDATE", ICS.format(occurrence, timeZone: ICS.timeZone(tzid)), params: [("TZID", tzid)])
        } else {
            prop = ICS.dateProperty("EXDATE", occurrence, allDay: master.allDay, timeZone: nil)
        }
        roots[ci].children[idx].properties.append(prop)
        roots[ci].children[idx].set(ICSProperty("DTSTAMP", ICS.format(Date())))
        return roots[ci].serialized()
    }

    private static func apply(_ e: VEventData, to ev: inout ICSComponent) {
        ev.setText("SUMMARY", e.title.isEmpty ? "New Event" : e.title)
        ev.setText("LOCATION", e.location)
        ev.setText("DESCRIPTION", e.notes)
        if e.url.isEmpty { ev.remove("URL") } else { ev.set(ICSProperty("URL", e.url)) }
        // Recurring timed events keep their zone so they stay at the same wall-clock time across DST.
        let tz: TimeZone? = e.rrule != nil ? e.timeZone : nil
        ev.set(ICS.dateProperty("DTSTART", e.start, allDay: e.allDay, timeZone: tz))
        ev.set(ICS.dateProperty("DTEND", e.end, allDay: e.allDay, timeZone: tz))
        ev.remove("DURATION")
        if let r = e.rrule { ev.set(ICSProperty("RRULE", r.string)) } else { ev.remove("RRULE"); ev.remove("EXDATE"); ev.remove("RDATE") }
        ev.set(ICSProperty("LAST-MODIFIED", ICS.format(Date())))
    }
}
