import Foundation
import SwiftData
import SwiftUI
import EventKit

/// One event occurrence as shown on screen, whatever account it came from.
struct Occurrence: Identifiable, Hashable {
    enum Ref: Hashable { case stored(UUID), device(String), special(String) }
    var id: String
    var ref: Ref
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var colorHex: String
    var location: String
    var notes: String
    var calendarName: String
    var isRecurring: Bool

    var color: Color { Color(hex: colorHex) }
    var displayTitle: String { title.isEmpty ? "(No title)" : title }

    /// Does this occurrence show on the given day? (All-day ends are exclusive.)
    func touches(_ day: Date, cal: Calendar = .current) -> Bool {
        let s = cal.startOfDay(for: day)
        let e = cal.date(byAdding: .day, value: 1, to: s)!
        if end <= start { return start >= s && start < e }
        return start < e && end > s
    }
    var isMultiDay: Bool { allDay || !Calendar.current.isDate(start, inSameDayAs: end.addingTimeInterval(-1)) }
    /// Sunrise, golden hour… happen every day, so the month grid leaves them out (they'd crowd out real events).
    var isDailySunTime: Bool { if case .special = ref { return !allDay }; return false }
}

enum ViewMode: String, CaseIterable, Identifiable {
    case day, week, month, agenda
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .day: return "calendar.day.timeline.left"
        case .week: return "calendar.day.timeline.leading"
        case .month: return "calendar"
        case .agenda: return "list.bullet.rectangle"
        }
    }
}

@MainActor
final class CalendarStore: ObservableObject {
    let container: ModelContainer
    var context: ModelContext { container.mainContext }
    let device = DeviceCalendars()
    lazy var engine = SyncEngine(context: context)

    @Published var selectedDate = Calendar.current.startOfDay(for: Date())
    @Published var mode: ViewMode = AppSettings.shared.defaultMode
    @Published var defaultCalendarID: String = UserDefaults.standard.string(forKey: "defaultCalendar") ?? "" {
        didSet { UserDefaults.standard.set(defaultCalendarID, forKey: "defaultCalendar") }
    }
    @Published private(set) var revision = 0
    @Published private(set) var isSyncing = false

    private var cache: [String: [Occurrence]] = [:]
    private var cacheRevision = -1
    private var deviceRevision = -1

    init(inMemory: Bool = false) {
        let schema = Schema([Account.self, CalendarSource.self, EventResource.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory, cloudKitDatabase: .none)
        container = try! ModelContainer(for: schema, configurations: config)
        ensureLocalAccount()
    }

    var calendar: Calendar {
        var c = Calendar.current
        c.firstWeekday = AppSettings.shared.firstWeekday
        return c
    }

    func bump() { revision += 1; WatchBridge.shared.push(from: self) }

    // MARK: Accounts & calendars

    var accounts: [Account] {
        (try? context.fetch(FetchDescriptor<Account>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
    }
    var allCalendars: [CalendarSource] { accounts.flatMap(\.sortedCalendars) }
    var writableCalendars: [CalendarSource] { allCalendars.filter { !$0.isReadOnly } }

    func ensureLocalAccount() {
        guard !accounts.contains(where: { $0.kind == .local }) else { return }
        let a = Account(name: "On My Device", kind: .local)
        a.createdAt = .distantPast
        context.insert(a)
        let c = CalendarSource(name: "Personal", colorHex: Palette.colors[0], account: a)
        context.insert(c)
        a.calendars = [c]
        let w = CalendarSource(name: "Work", colorHex: Palette.colors[3], account: a)
        w.sortOrder = 1
        context.insert(w)
        a.calendars?.append(w)
        try? context.save()
    }

    var defaultCalendar: CalendarSource? {
        writableCalendars.first { $0.id.uuidString == defaultCalendarID } ?? writableCalendars.first
    }

    func calendarSource(_ id: UUID) -> CalendarSource? { allCalendars.first { $0.id == id } }

    func resource(_ id: UUID) -> EventResource? {
        var d = FetchDescriptor<EventResource>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    func save() { try? context.save(); bump() }

    // MARK: Occurrences

    func occurrences(in range: DateInterval) -> [Occurrence] {
        if cacheRevision != revision || deviceRevision != device.revision {
            cache.removeAll(); cacheRevision = revision; deviceRevision = device.revision
        }
        let key = "\(range.start.timeIntervalSince1970)-\(range.end.timeIntervalSince1970)"
        if let hit = cache[key] { return hit }

        let s = range.start, e = range.end
        let pred = #Predicate<EventResource> { ev in !ev.pendingDelete && ev.start < e && ev.end > s }
        let resources = (try? context.fetch(FetchDescriptor(predicate: pred))) ?? []
        var out: [Occurrence] = []
        for r in resources {
            guard let cal = r.calendar, cal.isVisible else { continue }
            for inst in EventSeries(ics: r.ics).instances(in: range) {
                out.append(Occurrence(id: "\(r.id.uuidString):\(inst.start.timeIntervalSince1970)", ref: .stored(r.id),
                                      title: inst.event.title, start: inst.start, end: inst.end, allDay: inst.event.allDay,
                                      colorHex: cal.colorHex, location: inst.event.location, notes: inst.event.notes,
                                      calendarName: cal.name, isRecurring: inst.isRecurring))
            }
        }
        out += device.occurrences(in: range)
        // Special calendars (moon, sky, photography…), calculated on the device.
        let prefs = AppSettings.shared
        for e in SpecialCalendars.events(in: range, enabled: prefs.specialKinds, location: prefs.specialLocation, calendar: calendar) {
            out.append(Occurrence(id: e.id, ref: .special(e.id), title: e.title, start: e.start, end: e.end, allDay: e.allDay,
                                  colorHex: e.kind.group.colorHex, location: "", notes: e.notes, calendarName: e.kind.group.rawValue,
                                  isRecurring: false))
        }
        out.sort { ($0.allDay ? 0 : 1, $0.start, $0.title) < ($1.allDay ? 0 : 1, $1.start, $1.title) }
        if cache.count > 60 { cache.removeAll() }
        cache[key] = out
        return out
    }

    func occurrences(on day: Date) -> [Occurrence] {
        let s = calendar.startOfDay(for: day)
        return occurrences(in: DateInterval(start: s, end: calendar.date(byAdding: .day, value: 1, to: s)!))
    }

    // MARK: Editing

    func save(_ draft: EventDraft) {
        switch draft.target {
        case .stored(let calID):
            guard let cal = calendarSource(calID) else { return }
            var data = draft.data
            if let id = draft.resourceID, let r = resource(id) {
                data.uid = r.uid.isEmpty ? data.uid : r.uid
                r.ics = ICSWriter.update(r.ics, with: data)
                r.refreshIndex()
                if let old = r.calendar, old.id != cal.id {
                    engine.moveEvent(r, to: cal)
                    if let acc = old.account, acc.kind.isRemote, acc.id != cal.account?.id { Task { await sync(acc) } }
                } else {
                    r.needsUpload = cal.isRemote
                }
            } else {
                let r = EventResource(ics: ICSWriter.makeCalendar(data), calendar: cal)
                r.needsUpload = cal.isRemote
                context.insert(r)
            }
            save()
            if cal.isRemote, let acc = cal.account { Task { await sync(acc) } }
        case .device(let calID):
            let ek = draft.deviceEventID.flatMap(device.event) ?? EKEvent(eventStore: device.store)
            guard let cal = device.store.calendar(withIdentifier: calID) else { return }
            ek.calendar = cal
            ek.title = draft.data.title; ek.location = draft.data.location; ek.notes = draft.data.notes
            ek.isAllDay = draft.data.allDay; ek.startDate = draft.data.start
            ek.endDate = draft.data.allDay ? draft.data.end.addingTimeInterval(-1) : draft.data.end
            ek.recurrenceRules = draft.data.rrule.map { [EKRecurrenceRule(recurrenceWith: $0.ekFrequency, interval: $0.interval, end: nil)] }
            try? device.store.save(ek, span: .futureEvents, commit: true)
            device.reload(); bump()
        }
    }

    /// Deletes one occurrence (recurring) or the whole event.
    func delete(_ occ: Occurrence, wholeSeries: Bool) {
        switch occ.ref {
        case .stored(let id):
            guard let r = resource(id) else { return }
            if occ.isRecurring && !wholeSeries {
                r.ics = ICSWriter.excluding(occ.start, from: r.ics)
                r.refreshIndex()
                r.needsUpload = r.calendar?.isRemote == true
            } else if r.remoteURL != nil {
                r.pendingDelete = true
            } else {
                context.delete(r)
            }
            save()
            if let acc = r.calendar?.account, acc.kind.isRemote { Task { await sync(acc) } }
        case .device(let id):
            guard let ek = device.event(id) else { return }
            if occ.isRecurring && !wholeSeries, let match = device.store.events(matching: device.store.predicateForEvents(withStart: occ.start, end: occ.end, calendars: [ek.calendar])).first(where: { $0.eventIdentifier == id }) {
                try? device.store.remove(match, span: .thisEvent, commit: true)
            } else {
                try? device.store.remove(ek, span: .futureEvents, commit: true)
            }
            device.reload(); bump()
        case .special:
            break // calculated events can't be deleted; turn the calendar off in Settings instead
        }
    }

    // MARK: Sync

    func sync(_ account: Account) async {
        await engine.sync(account)
        bump()
    }

    /// `manual` is a Sync Now tap or pull-to-refresh: it also retries accounts whose login was rejected.
    /// Automatic syncs skip those until the password is changed.
    func syncAll(manual: Bool = false) async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        for a in accounts where a.kind.isRemote && (manual || !a.needsPassword) { await engine.sync(a) }
        device.reload()
        bump()
    }

    func deleteAccount(_ a: Account) {
        Keychain.delete(a.id)
        context.delete(a)
        save()
    }
}

/// What the editor works on.
struct EventDraft {
    enum Target: Hashable { case stored(UUID), device(String) }
    var data: VEventData
    var target: Target
    var resourceID: UUID?
    var deviceEventID: String?
}

extension RRule {
    var ekFrequency: EKRecurrenceFrequency {
        switch freq { case .daily: return .daily; case .weekly: return .weekly; case .monthly: return .monthly; case .yearly: return .yearly }
    }
}
