import SwiftUI

/// New event on the watch. Works without the iPhone: it's saved here and sent over when the phone is nearby.
struct WatchAddView: View {
    @EnvironmentObject var model: WatchModel
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var location = ""
    @State private var dayOffset = 0
    @State private var hour = 9
    @State private var minute = 0
    @State private var duration = 60
    @State private var allDay = false
    @State private var calendarID = ""
    @State private var loaded = false

    private let durations = [15, 30, 45, 60, 90, 120, 180, 240]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Title", text: $title)
                    TextField("Location (optional)", text: $location)
                }
                Section("Quick") {
                    HStack {
                        quick("In 1h") { set(Date().addingTimeInterval(3600)) }
                        quick("Tonight") { dayOffset = 0; hour = 19; minute = 0 }
                    }
                    HStack {
                        quick("Tmrw 9") { dayOffset = 1; hour = 9; minute = 0 }
                        quick("All day") { allDay = true }
                    }
                }
                Section {
                    Picker("Day", selection: $dayOffset) {
                        ForEach(0..<120, id: \.self) { Text(dayLabel($0)).tag($0) }
                    }
                    Toggle("All-day", isOn: $allDay)
                    if !allDay {
                        HStack(spacing: 2) {
                            Picker("Hour", selection: $hour) {
                                ForEach(0..<24, id: \.self) { Text(hourLabel($0)).tag($0) }
                            }
                            Picker("Min", selection: $minute) {
                                ForEach(Array(stride(from: 0, to: 60, by: 5)), id: \.self) { Text(String(format: ":%02d", $0)).tag($0) }
                            }
                        }
                        .pickerStyle(.wheel)
                        .frame(height: 64)
                        Picker("Length", selection: $duration) {
                            ForEach(durations, id: \.self) { Text(durationLabel($0)).tag($0) }
                        }
                    }
                }
                if !model.calendars.isEmpty {
                    Section {
                        Picker("Calendar", selection: $calendarID) {
                            ForEach(model.calendars) { c in
                                HStack { Circle().fill(Color(hex: c.colorHex)).frame(width: 8, height: 8); Text(c.name) }.tag(c.id)
                            }
                        }
                    }
                }
                Section {
                    Button { save() } label: { Label("Add Event", systemImage: "checkmark") .frame(maxWidth: .infinity) }
                        .tint(model.accent)
                    if !model.phoneReachable {
                        Text("iPhone not nearby — it's saved on the watch and sent later.").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("New Event")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear(perform: load)
        }
    }

    private func quick(_ label: String, _ action: @escaping () -> Void) -> some View {
        Button(label, action: action).font(.caption2).buttonStyle(.bordered).frame(maxWidth: .infinity)
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let cal = Calendar.current
        let base = model.selectedDay
        if cal.isDateInToday(base) || base < Date() {
            set(Date().addingTimeInterval(3600))
        } else {
            dayOffset = cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: base).day ?? 0
            hour = 9; minute = 0
        }
        duration = durations.contains(model.defaultDuration) ? model.defaultDuration : 60
        calendarID = model.defaultCalendarID
    }

    /// Rounds to the next 5 minutes.
    private func set(_ d: Date) {
        let cal = Calendar.current
        dayOffset = cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: cal.startOfDay(for: d)).day ?? 0
        hour = cal.component(.hour, from: d)
        minute = min(55, (cal.component(.minute, from: d) / 5) * 5)
        allDay = false
    }

    private func save() {
        let cal = Calendar.current
        let day = cal.date(byAdding: .day, value: dayOffset, to: cal.startOfDay(for: Date()))!
        let start = allDay ? day : cal.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        let end = allDay ? cal.date(byAdding: .day, value: 1, to: day)! : start.addingTimeInterval(Double(duration) * 60)
        model.add(title: title.trimmingCharacters(in: .whitespaces), start: start, end: end, allDay: allDay,
                  calendarID: calendarID, location: location)
        model.selectedDay = day
        dismiss()
    }

    private func dayLabel(_ offset: Int) -> String {
        switch offset {
        case 0: return "Today"
        case 1: return "Tomorrow"
        default:
            let d = Calendar.current.date(byAdding: .day, value: offset, to: Date())!
            return d.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
    }
    private func hourLabel(_ h: Int) -> String {
        model.use24Hour ? String(format: "%02d", h) : "\(h % 12 == 0 ? 12 : h % 12) \(h < 12 ? "AM" : "PM")"
    }
    private func durationLabel(_ m: Int) -> String {
        m < 60 ? "\(m) min" : (m % 60 == 0 ? "\(m / 60) hr" : "\(Double(m) / 60) hr")
    }
}
