import SwiftUI
import EventKit

enum RepeatChoice: String, CaseIterable, Identifiable {
    case never, daily, weekdays, weekly, biweekly, monthly, yearly, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .never: return "Never"
        case .daily: return "Every Day"
        case .weekdays: return "Every Weekday"
        case .weekly: return "Every Week"
        case .biweekly: return "Every 2 Weeks"
        case .monthly: return "Every Month"
        case .yearly: return "Every Year"
        case .custom: return "Custom (kept)"
        }
    }
    func rule(keeping existing: RRule?) -> RRule? {
        switch self {
        case .never: return nil
        case .daily: return RRule(freq: .daily)
        case .weekdays: return RRule(freq: .weekly, byDay: (2...6).map { RRule.Day(ordinal: nil, weekday: $0) })
        case .weekly: return RRule(freq: .weekly)
        case .biweekly: return RRule(freq: .weekly, interval: 2)
        case .monthly: return RRule(freq: .monthly)
        case .yearly: return RRule(freq: .yearly)
        case .custom: return existing
        }
    }
    static func from(_ r: RRule?) -> RepeatChoice {
        guard let r else { return .never }
        let simple = r.count == nil && r.until == nil && r.byMonthDay.isEmpty && r.byMonth.isEmpty && r.bySetPos.isEmpty && r.extra.isEmpty
        guard simple else { return .custom }
        switch (r.freq, r.interval, r.byDay.count) {
        case (.daily, 1, 0): return .daily
        case (.weekly, 1, 0): return .weekly
        case (.weekly, 2, 0): return .biweekly
        case (.weekly, 1, 5) where Set(r.byDay.map(\.weekday)) == Set(2...6) && r.byDay.allSatisfy({ $0.ordinal == nil }): return .weekdays
        case (.monthly, 1, 0): return .monthly
        case (.yearly, 1, 0): return .yearly
        default: return .custom
        }
    }
}

enum RepeatEnd: String, CaseIterable, Identifiable { case never, onDate, after; var id: String { rawValue } }

struct EventEditorView: View {
    @EnvironmentObject var store: CalendarStore
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var device: DeviceCalendars
    @Environment(\.dismiss) private var dismiss
    let request: EditorRequest

    @State private var data = VEventData(start: Date(), end: Date())
    @State private var target: EventDraft.Target?
    @State private var repeatChoice = RepeatChoice.never
    @State private var repeatEnd = RepeatEnd.never
    @State private var repeatUntil = Date()
    @State private var repeatCount = 10
    @State private var resourceID: UUID?
    @State private var deviceEventID: String?
    @State private var loaded = false
    @State private var originalRule: RRule?

    var isNew: Bool { if case .new = request { return true }; return false }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $data.title).font(settings.font(18, .semibold))
                    TextField("Location", text: $data.location)
                }
                Section {
                    Toggle("All-day", isOn: $data.allDay.animation())
                    DatePicker("Starts", selection: startBinding, displayedComponents: data.allDay ? .date : [.date, .hourAndMinute])
                    DatePicker("Ends", selection: endBinding, in: data.start..., displayedComponents: data.allDay ? .date : [.date, .hourAndMinute])
                    if !data.allDay {
                        HStack {
                            ForEach([15, 30, 60, 90, 120], id: \.self) { m in
                                Button(m < 60 ? "\(m)m" : (m % 60 == 0 ? "\(m / 60)h" : "\(Double(m) / 60)h")) {
                                    data.end = data.start.addingTimeInterval(Double(m) * 60)
                                }
                                .buttonStyle(.bordered).controlSize(.small)
                            }
                        }
                    }
                }
                Section {
                    Picker("Repeat", selection: $repeatChoice) {
                        ForEach(RepeatChoice.allCases.filter { $0 != .custom || originalRule != nil }) { Text($0.title).tag($0) }
                    }
                    if repeatChoice != .never && repeatChoice != .custom {
                        Picker("End Repeat", selection: $repeatEnd) {
                            Text("Never").tag(RepeatEnd.never); Text("On Date").tag(RepeatEnd.onDate); Text("After").tag(RepeatEnd.after)
                        }
                        if repeatEnd == .onDate { DatePicker("Until", selection: $repeatUntil, in: data.start..., displayedComponents: .date) }
                        if repeatEnd == .after { Stepper("\(repeatCount) times", value: $repeatCount, in: 2...999) }
                    }
                }
                Section {
                    Picker("Calendar", selection: $target) {
                        ForEach(store.accounts, id: \.id) { acc in
                            let cals = acc.sortedCalendars.filter { !$0.isReadOnly }
                            if !cals.isEmpty {
                                Section(acc.kind == .local ? "On This Device" : acc.name) {
                                    ForEach(cals, id: \.id) { c in
                                        Label { Text(c.name) } icon: { Image(systemName: "circle.fill").foregroundStyle(c.color) }
                                            .tag(Optional(EventDraft.Target.stored(c.id)))
                                    }
                                }
                            }
                        }
                        ForEach(device.groupedBySource, id: \.0) { source, cals in
                            let writable = cals.filter(\.allowsContentModifications)
                            if !writable.isEmpty {
                                Section(source) {
                                    ForEach(writable, id: \.calendarIdentifier) { c in
                                        Label { Text(c.title) } icon: { Image(systemName: "circle.fill").foregroundStyle(Color(cgColor: c.cgColor)) }
                                            .tag(Optional(EventDraft.Target.device(c.calendarIdentifier)))
                                    }
                                }
                            }
                        }
                    }
                    .pickerStyle(.navigationLink)
                    .disabled(!isNew && deviceEventID != nil)
                }
                Section("Notes") {
                    TextField("Notes", text: $data.notes, axis: .vertical).lineLimit(3...10)
                    TextField("URL", text: $data.url).keyboardType(.URL).textInputAutocapitalization(.never)
                }
            }
            .navigationTitle(isNew ? "New Event" : "Edit Event").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(isNew ? "Add" : "Save", action: save).bold().disabled(target == nil) }
            }
            .onAppear(perform: load)
        }
    }

    private var startBinding: Binding<Date> {
        Binding(get: { data.start }, set: { new in
            let dur = data.end.timeIntervalSince(data.start)
            data.start = data.allDay ? Calendar.current.startOfDay(for: new) : new
            data.end = data.start.addingTimeInterval(max(dur, 0))
        })
    }
    private var endBinding: Binding<Date> {
        Binding(get: { data.allDay ? Calendar.current.date(byAdding: .day, value: -1, to: data.end) ?? data.end : data.end },
                set: { new in data.end = data.allDay ? Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: new))! : new })
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        switch request {
        case .new(let start, let allDay):
            let cal = Calendar.current
            data = VEventData(start: allDay ? cal.startOfDay(for: start) : start,
                              end: allDay ? cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: start))! : start.addingTimeInterval(Double(settings.defaultDuration) * 60),
                              allDay: allDay)
            target = store.defaultCalendar.map { .stored($0.id) } ?? device.writableCalendars.first.map { .device($0.calendarIdentifier) }
        case .edit(let occ):
            switch occ.ref {
            case .stored(let id):
                guard let r = store.resource(id), let master = EventSeries(ics: r.ics).master else { return }
                data = master
                resourceID = id
                target = r.calendar.map { .stored($0.id) }
                originalRule = master.rrule
                repeatChoice = RepeatChoice.from(master.rrule)
                if let r = master.rrule, repeatChoice != .custom {
                    if let u = r.until { repeatEnd = .onDate; repeatUntil = u } else if let c = r.count { repeatEnd = .after; repeatCount = c }
                }
            case .special:
                return // read-only; the detail view never offers Edit for these
            case .device(let id):
                guard let ek = device.event(id) else { return }
                data = VEventData(uid: ek.calendarItemExternalIdentifier ?? UUID().uuidString, title: ek.title ?? "", location: ek.location ?? "",
                                  notes: ek.notes ?? "", url: ek.url?.absoluteString ?? "", start: ek.startDate,
                                  end: ek.isAllDay ? ek.endDate.addingTimeInterval(1) : ek.endDate, allDay: ek.isAllDay)
                if let rule = ek.recurrenceRules?.first {
                    let f: RRule.Freq = [.daily: .daily, .weekly: .weekly, .monthly: .monthly, .yearly: .yearly][rule.frequency] ?? .weekly
                    data.rrule = RRule(freq: f, interval: rule.interval)
                    repeatChoice = RepeatChoice.from(data.rrule)
                }
                deviceEventID = id
                target = .device(ek.calendar.calendarIdentifier)
            }
        }
    }

    private func save() {
        guard let target else { return }
        var rule = repeatChoice.rule(keeping: originalRule)
        if repeatChoice != .custom, rule != nil {
            switch repeatEnd {
            case .never: break
            case .onDate: rule?.until = Calendar.current.date(bySettingHour: 23, minute: 59, second: 59, of: repeatUntil)
            case .after: rule?.count = repeatCount
            }
        }
        data.rrule = rule
        if data.allDay {
            data.start = Calendar.current.startOfDay(for: data.start)
            if data.end <= data.start { data.end = Calendar.current.date(byAdding: .day, value: 1, to: data.start)! }
        }
        if data.end < data.start { data.end = data.start }
        store.save(EventDraft(data: data, target: target, resourceID: resourceID, deviceEventID: deviceEventID))
        dismiss()
    }
}
