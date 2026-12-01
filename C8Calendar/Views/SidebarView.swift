import SwiftUI
import SwiftData

struct SidebarView: View {
    @EnvironmentObject var store: CalendarStore
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var device: DeviceCalendars
    @Query(sort: \Account.createdAt) private var accounts: [Account]
    var onSettings: () -> Void

    var body: some View {
        List {
            Section {
                DatePicker("", selection: Binding(get: { store.selectedDate }, set: { store.selectedDate = store.calendar.startOfDay(for: $0) }),
                           displayedComponents: .date)
                    .datePickerStyle(.graphical).labelsHidden()
                    .listRowInsets(EdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 6))
            }
            ForEach(accounts) { acc in
                Section {
                    ForEach(acc.sortedCalendars) { c in
                        Button {
                            c.isVisible.toggle(); store.save()
                        } label: {
                            HStack {
                                Image(systemName: c.isVisible ? "checkmark.square.fill" : "square").foregroundStyle(c.color).font(.title3)
                                Text(c.name).foregroundStyle(.primary)
                                Spacer()
                                if c.isReadOnly { Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.tertiary) }
                            }
                        }
                    }
                } header: {
                    HStack {
                        Label(acc.kind == .local ? "On This Device" : acc.name, systemImage: acc.kind.symbol)
                        Spacer()
                        if acc.lastError != nil { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                    }
                }
            }
            if device.enabled {
                ForEach(device.groupedBySource, id: \.0) { source, cals in
                    Section {
                        ForEach(cals, id: \.calendarIdentifier) { c in
                            Button { device.toggle(c) } label: {
                                HStack {
                                    Image(systemName: device.hidden.contains(c.calendarIdentifier) ? "square" : "checkmark.square.fill")
                                        .foregroundStyle(Color(cgColor: c.cgColor)).font(.title3)
                                    Text(c.title).foregroundStyle(.primary)
                                }
                            }
                        }
                    } header: { Label(source, systemImage: "building.columns") }
                }
            }
            Section {
                Button { Task { await store.syncAll(manual: true) } } label: { Label(store.isSyncing ? "Syncing…" : "Sync Now", systemImage: "arrow.triangle.2.circlepath") }
                    .disabled(store.isSyncing)
                Button(action: onSettings) { Label("Settings & Accounts", systemImage: "gearshape") }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await store.syncAll(manual: true) }
    }
}
