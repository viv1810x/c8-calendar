import SwiftUI

struct AppearanceSettingsView: View {
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        Form {
            Section("Theme") {
                Picker("Theme", selection: $settings.theme) {
                    Text("System").tag(AppSettings.Theme.system); Text("Light").tag(AppSettings.Theme.light); Text("Dark").tag(AppSettings.Theme.dark)
                }
                .pickerStyle(.segmented)
            }
            Section("Accent Color") {
                ColorGrid(selection: $settings.accentHex, colors: AppSettings.accents.map(\.1))
            }
            Section {
                Picker("Event style", selection: $settings.eventStyle) {
                    Text("Tinted").tag(AppSettings.EventStyle.tinted); Text("Filled").tag(AppSettings.EventStyle.filled); Text("Outlined").tag(AppSettings.EventStyle.outlined)
                }
                .pickerStyle(.segmented)
                preview
                VStack(alignment: .leading) {
                    Text("Corner roundness")
                    Slider(value: $settings.roundedCorners, in: 0...12, step: 1)
                }
            } header: { Text("Events") }
            Section("Text") {
                Picker("Text size", selection: $settings.textSize) {
                    ForEach(AppSettings.TextSize.allCases) { Text($0.title).tag($0) }
                }
            }
            Section("Month View") {
                Toggle("Shade weekends", isOn: $settings.shadeWeekends)
                Toggle("Show week numbers", isOn: $settings.showWeekNumbers)
                Toggle("Show event times", isOn: $settings.showEventTimesInMonth)
                Toggle("Show day's events below month (iPhone)", isOn: $settings.showDayListInMonth)
                Toggle("Show day's events below week (iPhone)", isOn: $settings.showDayListInWeek)
            }
            Section { Button("Reset Appearance", role: .destructive) { settings.resetAppearance() } }
        }
        .navigationTitle("Appearance")
    }

    private var preview: some View {
        let now = Date()
        let samples = [
            Occurrence(id: "p1", ref: .stored(UUID()), title: "Team stand-up", start: now, end: now.addingTimeInterval(1800), allDay: false,
                       colorHex: "#2F6FED", location: "Room 4", notes: "", calendarName: "Work", isRecurring: true),
            Occurrence(id: "p2", ref: .stored(UUID()), title: "Dentist", start: now, end: now.addingTimeInterval(3600), allDay: false,
                       colorHex: "#30A46C", location: "", notes: "", calendarName: "Personal", isRecurring: false),
        ]
        return HStack(spacing: 8) {
            VStack(spacing: 3) { ForEach(samples) { EventChip(event: $0) } }.frame(width: 110)
            TimedEventBlock(event: samples[0]).frame(height: 46)
        }
        .padding(.vertical, 4)
    }
}

struct CalendarBehaviorSettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var store: CalendarStore

    var body: some View {
        Form {
            Section("Week") {
                Picker("Week starts on", selection: $settings.firstWeekday) {
                    ForEach(1...7, id: \.self) { Text(Calendar.current.standaloneWeekdaySymbols[$0 - 1]).tag($0) }
                }
                Picker("Week view shows", selection: $settings.weekDays) {
                    Text("7 days").tag(7); Text("Work week (5 days)").tag(5); Text("3 days").tag(3); Text("2 days").tag(2)
                }
            }
            Section("Views") {
                Picker("Open in", selection: $settings.defaultMode) { ForEach(ViewMode.allCases) { Text($0.title).tag($0) } }
                Toggle("Swipe to change dates", isOn: $settings.swipeToNavigate)
                Toggle("Floating “+” button", isOn: $settings.showFloatingButton)
            }
            Section {
                VStack(alignment: .leading) {
                    Text("Hour height: \(Int(settings.hourHeight)) pt")
                    Slider(value: $settings.hourHeight, in: 30...140, step: 2)
                }
                Picker("Scroll to", selection: $settings.dayStartHour) {
                    ForEach(0..<13, id: \.self) { Text(settings.hourLabel($0)).tag($0) }
                }
                Toggle("24-hour time", isOn: $settings.use24Hour)
            } header: { Text("Day & Week") } footer: { Text("Tip: pinch the day or week view to zoom.") }
            Section("Agenda") {
                Picker("Show", selection: $settings.agendaDays) {
                    Text("2 weeks").tag(14); Text("1 month").tag(30); Text("2 months").tag(60); Text("3 months").tag(90); Text("6 months").tag(180)
                }
                Toggle("Hide days without events", isOn: $settings.hideEmptyAgendaDays)
            }
            Section("Sync") {
                Picker("Sync while open every", selection: $settings.syncMinutes) {
                    Text("5 minutes").tag(5); Text("10 minutes").tag(10); Text("30 minutes").tag(30); Text("1 hour").tag(60); Text("Manual only").tag(0)
                }
            }
        }
        .navigationTitle("Calendar & Views")
    }
}

struct NewEventSettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var store: CalendarStore

    var body: some View {
        Form {
            Picker("Default calendar", selection: $store.defaultCalendarID) {
                ForEach(store.writableCalendars) { c in
                    Text("\(c.name) (\(c.isRemote ? c.account?.name ?? "Server" : "Device"))").tag(c.id.uuidString)
                }
            }
            Picker("Default length", selection: $settings.defaultDuration) {
                Text("15 minutes").tag(15); Text("30 minutes").tag(30); Text("45 minutes").tag(45)
                Text("1 hour").tag(60); Text("1.5 hours").tag(90); Text("2 hours").tag(120)
            }
        }
        .navigationTitle("New Events")
    }
}
