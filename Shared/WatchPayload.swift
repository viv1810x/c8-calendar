import Foundation

// Messages between the iPhone app and the Watch app.
//
// iPhone → Watch: a WatchPayload file with a full copy of the calendar (about a month back to a year ahead),
//                 the calendars you can add to, and display settings. Stored on the watch, so it works offline.
// Watch → iPhone: WatchChange items sent with transferUserInfo. watchOS queues them and delivers them when the
//                 phone is reachable again, even if the watch app was closed in between.

struct WatchEvent: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var colorHex: String
    var location: String
    var calendarName: String
    var notes: String = ""
    var calendarID: String = ""      // "s:<uuid>" (C8 calendar) or "d:<identifier>" (device / Exchange calendar)
    var ref: String = ""             // what the iPhone needs to find this event again
    var isRecurring: Bool = false
    var canDelete: Bool = true
    var pending: Bool = false        // created on the watch, not yet confirmed by the iPhone

    init(id: String, title: String, start: Date, end: Date, allDay: Bool, colorHex: String, location: String, calendarName: String,
         notes: String = "", calendarID: String = "", ref: String = "", isRecurring: Bool = false, canDelete: Bool = true, pending: Bool = false) {
        self.id = id; self.title = title; self.start = start; self.end = end; self.allDay = allDay; self.colorHex = colorHex
        self.location = location; self.calendarName = calendarName; self.notes = notes; self.calendarID = calendarID
        self.ref = ref; self.isRecurring = isRecurring; self.canDelete = canDelete; self.pending = pending
    }

    // Tolerant decoding: an iPhone and watch on different app versions must still understand each other.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        start = try c.decode(Date.self, forKey: .start)
        end = try c.decodeIfPresent(Date.self, forKey: .end) ?? start
        allDay = try c.decodeIfPresent(Bool.self, forKey: .allDay) ?? false
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "#2F6FED"
        location = try c.decodeIfPresent(String.self, forKey: .location) ?? ""
        calendarName = try c.decodeIfPresent(String.self, forKey: .calendarName) ?? ""
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        calendarID = try c.decodeIfPresent(String.self, forKey: .calendarID) ?? ""
        ref = try c.decodeIfPresent(String.self, forKey: .ref) ?? ""
        isRecurring = try c.decodeIfPresent(Bool.self, forKey: .isRecurring) ?? false
        canDelete = try c.decodeIfPresent(Bool.self, forKey: .canDelete) ?? !ref.isEmpty
        pending = try c.decodeIfPresent(Bool.self, forKey: .pending) ?? false
    }

    var isMultiDay: Bool { allDay || !Calendar.current.isDate(start, inSameDayAs: end.addingTimeInterval(-1)) }
    func touches(_ day: Date) -> Bool {
        let s = Calendar.current.startOfDay(for: day)
        let e = Calendar.current.date(byAdding: .day, value: 1, to: s)!
        if end <= start { return start >= s && start < e }
        return start < e && end > s
    }
}

struct WatchCalendar: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var colorHex: String
    var group: String
}

struct WatchPrefs: Codable, Hashable {
    var accentHex = "#2F6FED"
    var use24Hour = false
    var firstWeekday = 1
    var defaultDuration = 60
    var defaultCalendarID = ""
}

struct WatchPayload: Codable {
    var events: [WatchEvent]
    var calendars: [WatchCalendar] = []
    var prefs = WatchPrefs()
    var appliedChanges: [UUID] = []   // watch changes the iPhone has saved
    var rangeStart: Date = .distantPast
    var rangeEnd: Date = .distantFuture
    var generated: Date

    // Older payloads only had accentHex/use24Hour at the top level.
    var accentHex: String { prefs.accentHex }
    var use24Hour: Bool { prefs.use24Hour }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        events = try c.decodeIfPresent([WatchEvent].self, forKey: .events) ?? []
        calendars = try c.decodeIfPresent([WatchCalendar].self, forKey: .calendars) ?? []
        prefs = try c.decodeIfPresent(WatchPrefs.self, forKey: .prefs) ?? WatchPrefs()
        appliedChanges = try c.decodeIfPresent([UUID].self, forKey: .appliedChanges) ?? []
        rangeStart = try c.decodeIfPresent(Date.self, forKey: .rangeStart) ?? .distantPast
        rangeEnd = try c.decodeIfPresent(Date.self, forKey: .rangeEnd) ?? .distantFuture
        generated = try c.decodeIfPresent(Date.self, forKey: .generated) ?? .distantPast
    }

    init(events: [WatchEvent], calendars: [WatchCalendar] = [], prefs: WatchPrefs = WatchPrefs(), appliedChanges: [UUID] = [],
         rangeStart: Date = .distantPast, rangeEnd: Date = .distantFuture, generated: Date = Date()) {
        self.events = events; self.calendars = calendars; self.prefs = prefs; self.appliedChanges = appliedChanges
        self.rangeStart = rangeStart; self.rangeEnd = rangeEnd; self.generated = generated
    }
}

struct WatchChange: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case add, delete }
    var id = UUID()
    var kind: Kind
    var created = Date()
    // add
    var title = ""
    var start = Date()
    var end = Date()
    var allDay = false
    var location = ""
    var notes = ""
    var calendarID = ""
    // delete
    var ref = ""
    var occurrenceStart = Date()
    var isRecurring = false
    var wholeSeries = false
    /// Watch-only bookkeeping: the iPhone acknowledged it.
    var confirmed: Bool? = nil   // optional so older saved queues still decode

    static let userInfoKey = "c8change"
}
