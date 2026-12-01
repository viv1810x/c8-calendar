#if DEBUG
import Foundation
import SwiftData

/// Launch arguments for testing without taps:
///   -seedDemo YES          fill "On My Device" with sample events
///   -testMode month|week|day|agenda
///   -testCalDAV <url> -testUser <u> -testPass <p>   add a CalDAV account and sync
@MainActor
enum DebugHooks {
    static func run(_ store: CalendarStore) {
        let d = UserDefaults.standard
        if let m = d.string(forKey: "testMode"), let mode = ViewMode(rawValue: m) { store.mode = mode }
        if d.bool(forKey: "seedDemo") { seed(store) }
        // -testSpecialAll YES: every special calendar on, sun times for New York.
        if d.bool(forKey: "testSpecialAll") {
            let s = AppSettings.shared
            s.specialCalendars = Set(SpecialKind.allCases.map(\.rawValue))
            s.specialLatitude = 40.7128; s.specialLongitude = -74.0060; s.specialPlace = "New York, NY"
        }
        if let url = d.string(forKey: "testCalDAV"), !store.accounts.contains(where: { $0.serverURL == url }) {
            let a = Account(name: "Test Server", kind: .caldav, serverURL: url, username: d.string(forKey: "testUser") ?? "")
            store.context.insert(a)
            Keychain.set(d.string(forKey: "testPass") ?? "", for: a.id)
            store.save()
        }
        // -testAddEvent "Title": after syncing, add an event (today 5 PM) to the first server calendar.
        if let title = d.string(forKey: "testAddEvent") {
            Task {
                // The launch sync may already be running; wait until the server calendars have arrived.
                var cal: CalendarSource?
                for _ in 0..<40 where cal == nil {
                    await store.syncAll()
                    cal = store.writableCalendars.first(where: { $0.isRemote })
                    if cal == nil { try? await Task.sleep(for: .milliseconds(500)) }
                }
                guard let cal else { return }
                let s = Calendar.current.date(bySettingHour: 17, minute: 0, second: 0, of: Date())!
                store.save(EventDraft(data: VEventData(title: title, location: "Main St Dental", start: s, end: s.addingTimeInterval(3600)),
                                      target: .stored(cal.id), resourceID: nil, deviceEventID: nil))
            }
        }
    }

    static func seed(_ store: CalendarStore) {
        guard let local = store.accounts.first(where: { $0.kind == .local }) else { return }
        let cals = local.sortedCalendars
        guard let personal = cals.first, (personal.events ?? []).isEmpty else { return }
        let work = cals.count > 1 ? cals[1] : personal
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        func at(_ dayOffset: Int, _ h: Int, _ m: Int = 0) -> Date {
            cal.date(bySettingHour: h, minute: m, second: 0, of: cal.date(byAdding: .day, value: dayOffset, to: today)!)!
        }
        let items: [(CalendarSource, VEventData)] = [
            (work, VEventData(title: "Team stand-up", location: "Zoom", start: at(0, 9), end: at(0, 9, 15), rrule: RRule(freq: .weekly, byDay: (2...6).map { .init(ordinal: nil, weekday: $0) }))),
            (work, VEventData(title: "Design review", location: "Room 4B", start: at(0, 11), end: at(0, 12, 30))),
            (work, VEventData(title: "1:1 with manager", start: at(0, 11, 30), end: at(0, 12))),
            (personal, VEventData(title: "Gym", start: at(0, 18), end: at(0, 19), rrule: RRule(freq: .weekly, interval: 1, byDay: [.init(ordinal: nil, weekday: 2), .init(ordinal: nil, weekday: 4)]))),
            (personal, VEventData(title: "Dentist", location: "Main St Dental", start: at(1, 15), end: at(1, 16))),
            (work, VEventData(title: "Quarterly planning", start: at(2, 0), end: at(4, 0), allDay: true)),
            (personal, VEventData(title: "Mom's birthday", start: at(5, 0), end: at(6, 0), allDay: true, rrule: RRule(freq: .yearly))),
            (work, VEventData(title: "Server maintenance", notes: "Update Jellyfin & Nextcloud", start: at(3, 20), end: at(3, 22))),
            (personal, VEventData(title: "Dinner with friends", location: "Luigi's", start: at(-2, 19), end: at(-2, 21))),
            (work, VEventData(title: "Sprint demo", start: at(7, 14), end: at(7, 15))),
        ]
        for (c, e) in items {
            store.context.insert(EventResource(ics: ICSWriter.makeCalendar(e), calendar: c))
        }
        store.save()
    }
}
#endif
