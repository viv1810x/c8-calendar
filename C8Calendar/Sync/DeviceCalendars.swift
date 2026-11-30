import EventKit
import SwiftUI

/// Calendars from accounts set up in the system (Exchange / Microsoft 365, Google, Yahoo, corporate profiles…).
/// These are read and written through EventKit, so company sign-in rules (MDM, modern auth) keep working.
@MainActor
final class DeviceCalendars: ObservableObject {
    let store = EKEventStore()
    @Published private(set) var calendars: [EKCalendar] = []
    @Published private(set) var authorized = false
    @Published var enabled: Bool { didSet { UserDefaults.standard.set(enabled, forKey: "deviceCalendarsEnabled"); reload() } }
    @Published var hidden: Set<String> { didSet { UserDefaults.standard.set(Array(hidden), forKey: "deviceCalendarsHidden") } }
    @Published private(set) var revision = 0

    init() {
        enabled = UserDefaults.standard.bool(forKey: "deviceCalendarsEnabled")
        hidden = Set(UserDefaults.standard.stringArray(forKey: "deviceCalendarsHidden") ?? [])
        authorized = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
        reload()
    }

    func requestAccess() async {
        authorized = (try? await store.requestFullAccessToEvents()) ?? false
        if authorized { enabled = true }
        reload()
    }

    func reload() {
        authorized = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        calendars = (enabled && authorized) ? store.calendars(for: .event).sorted { ($0.source.title, $0.title) < ($1.source.title, $1.title) } : []
        revision += 1
    }

    var visibleCalendars: [EKCalendar] { calendars.filter { !hidden.contains($0.calendarIdentifier) } }
    var writableCalendars: [EKCalendar] { calendars.filter(\.allowsContentModifications) }
    var groupedBySource: [(String, [EKCalendar])] {
        Dictionary(grouping: calendars, by: { $0.source.title }).sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    func toggle(_ cal: EKCalendar) {
        if hidden.contains(cal.calendarIdentifier) { hidden.remove(cal.calendarIdentifier) } else { hidden.insert(cal.calendarIdentifier) }
        revision += 1
    }

    func occurrences(in range: DateInterval) -> [Occurrence] {
        let cals = visibleCalendars
        guard !cals.isEmpty else { return [] }
        let pred = store.predicateForEvents(withStart: range.start, end: range.end, calendars: cals)
        return store.events(matching: pred).map { e in
            Occurrence(id: "ek:\(e.eventIdentifier ?? UUID().uuidString):\(e.startDate.timeIntervalSince1970)",
                       ref: .device(e.eventIdentifier ?? ""), title: e.title ?? "",
                       start: e.startDate, end: e.endDate, allDay: e.isAllDay,
                       colorHex: UIColor(cgColor: e.calendar.cgColor).hexString,
                       location: e.location ?? "", notes: e.notes ?? "", calendarName: e.calendar.title,
                       isRecurring: e.hasRecurrenceRules)
        }
    }

    func event(_ id: String) -> EKEvent? { store.event(withIdentifier: id) }
}

extension UIColor {
    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(max(0, min(1, r)) * 255), Int(max(0, min(1, g)) * 255), Int(max(0, min(1, b)) * 255))
    }
}
