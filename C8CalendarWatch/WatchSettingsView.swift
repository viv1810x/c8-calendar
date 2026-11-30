import SwiftUI
import WatchConnectivity

struct WatchSettingsView: View {
    @EnvironmentObject var model: WatchModel
    @EnvironmentObject var settings: WatchSettings
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClear = false

    private let accents: [(String, String)] = [("iPhone", ""), ("Blue", "#2F6FED"), ("Indigo", "#5B5BD6"), ("Purple", "#8E4EC6"),
                                              ("Pink", "#E93D82"), ("Red", "#E5484D"), ("Orange", "#F76B15"), ("Amber", "#E2A100"),
                                              ("Green", "#30A46C"), ("Teal", "#12A594")]

    var body: some View {
        NavigationStack {
            List {
                Section("Sync") {
                    HStack {
                        Image(systemName: model.phoneReachable ? "iphone" : "iphone.slash")
                            .foregroundStyle(model.phoneReachable ? .green : .secondary)
                        Text(model.phoneReachable ? "iPhone connected" : "iPhone not nearby").font(.footnote)
                    }
                    if let s = model.lastSync {
                        LabeledContent("Copy from", value: s.formatted(date: .abbreviated, time: .shortened)).font(.footnote)
                    }
                    LabeledContent("Events on watch", value: "\(model.payload?.events.count ?? 0)").font(.footnote)
                    if model.pendingCount > 0 {
                        LabeledContent("Waiting to send", value: "\(model.pendingCount)").font(.footnote).foregroundStyle(.orange)
                    }
                    Button { model.resendQueued(); model.refresh() } label: { Label("Sync Now", systemImage: "arrow.triangle.2.circlepath") }
                }

                Section("Views") {
                    Picker("Open to", selection: $settings.startPage) {
                        Text("Agenda").tag(WatchPage.agenda); Text("Day").tag(WatchPage.day); Text("Month").tag(WatchPage.month)
                    }
                    Picker("Agenda shows", selection: $settings.agendaDays) {
                        Text("1 week").tag(7); Text("2 weeks").tag(14); Text("1 month").tag(30); Text("3 months").tag(90)
                    }
                    Toggle("Show ended events", isOn: $settings.showEnded)
                    Toggle("Show locations", isOn: $settings.showLocation)
                    Picker("Day zoom", selection: $settings.hourHeight) {
                        Text("Small").tag(32.0); Text("Medium").tag(44.0); Text("Large").tag(60.0)
                    }
                }

                Section("Look") {
                    Picker("Accent", selection: $settings.accentHex) {
                        ForEach(accents, id: \.1) { name, hex in
                            HStack {
                                Circle().fill(hex.isEmpty ? Color(hex: model.prefs.accentHex) : Color(hex: hex)).frame(width: 10, height: 10)
                                Text(hex.isEmpty ? "Same as iPhone" : name)
                            }.tag(hex)
                        }
                    }
                    Picker("Time", selection: $settings.timeFormat) {
                        Text("Same as iPhone").tag(WatchSettings.TimeFormat.follow)
                        Text("12-hour").tag(WatchSettings.TimeFormat.h12)
                        Text("24-hour").tag(WatchSettings.TimeFormat.h24)
                    }
                }

                Section("New Events") {
                    Picker("Calendar", selection: $settings.defaultCalendarID) {
                        Text("Same as iPhone").tag("")
                        ForEach(model.calendars) { Text($0.name).tag($0.id) }
                    }
                    Picker("Length", selection: $settings.defaultDuration) {
                        Text("Same as iPhone").tag(0)
                        ForEach([15, 30, 45, 60, 90, 120], id: \.self) { Text($0 < 60 ? "\($0) min" : "\(Double($0) / 60, specifier: "%g") hr").tag($0) }
                    }
                    Toggle("Haptic feedback", isOn: $settings.haptics)
                }

                Section {
                    Button("Reload Copy from iPhone", role: .destructive) { confirmClear = true }
                } footer: {
                    Text("Your calendar is copied to this watch so it works without your iPhone. Events you add here are sent when the iPhone is back in range.")
                }
            }
            .navigationTitle("Settings")
            .confirmationDialog("Reload the calendar from your iPhone? Unsent changes are kept.", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Reload", role: .destructive) { model.clearCopy() }
            }
        }
        .tint(model.accent)
    }
}
