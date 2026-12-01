import SwiftUI
import SwiftData

struct SettingsView: View {
    @EnvironmentObject var store: CalendarStore
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var device: DeviceCalendars
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Account.createdAt) private var accounts: [Account]
    @State private var addKind: AccountKind?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(accounts) { acc in
                        NavigationLink { AccountDetailView(account: acc) } label: { AccountRow(account: acc) }
                    }
                    Menu {
                        ForEach(AccountKind.allCases.filter { $0 != .local }) { k in
                            Button { addKind = k } label: { Label(k.title, systemImage: k.symbol) }
                        }
                    } label: { Label("Add Account", systemImage: "plus.circle.fill") }
                } header: { Text("Accounts") } footer: {
                    Text("Events in “On This Device” never leave this device. To sync between your devices you need a calendar server: C8 Calendar Server (free, install it on a home server or any computer) or Nextcloud with its Calendar app — or iCloud / another CalDAV server.")
                }

                Section {
                    if device.authorized {
                        Toggle("Show calendars from Settings", isOn: $device.enabled)
                    } else {
                        Button { Task { await device.requestAccess() } } label: { Label("Connect Device Accounts", systemImage: "building.columns") }
                    }
                } header: { Text("Exchange, Outlook & Google") } footer: {
                    Text("Company Exchange / Microsoft 365 and Google accounts added in the system Settings app show up here, using your company's sign-in.")
                }

                Section("Customize") {
                    NavigationLink { AppearanceSettingsView() } label: { Label("Appearance", systemImage: "paintpalette") }
                    NavigationLink { CalendarBehaviorSettingsView() } label: { Label("Calendar & Views", systemImage: "calendar") }
                    NavigationLink { NewEventSettingsView() } label: { Label("New Events", systemImage: "plus.square") }
                    NavigationLink { SpecialCalendarsView() } label: {
                        HStack {
                            Label("Special Calendars", systemImage: "moon.stars")
                            Spacer()
                            Text(settings.specialCalendars.isEmpty ? "Off" : "\(settings.specialCalendars.count) on").foregroundStyle(.secondary)
                        }
                    }
                }

                #if targetEnvironment(macCatalyst)
                if MacUpdater.shared.isEnabled {
                    MacUpdateSettings()
                } else {
                    Section { LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0") }
                }
                #else
                Section {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")
                }
                #endif
            }
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $addKind) { k in AddAccountView(kind: k).tint(settings.accent) }
        }
    }
}

struct AccountRow: View {
    let account: Account
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: account.kind.symbol).font(.title3).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(account.kind == .local ? "On This Device" : account.name)
                Group {
                    if let e = account.lastError { Text(e).foregroundStyle(.orange) }
                    else if account.kind == .local { Text("\(account.calendars?.count ?? 0) calendars, stored locally") }
                    else if let s = account.lastSync { Text("Synced \(s.formatted(.relative(presentation: .named)))") }
                    else { Text("Not synced yet") }
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }
}

// MARK: - Account detail

struct AccountDetailView: View {
    @EnvironmentObject var store: CalendarStore
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @Bindable var account: Account
    @State private var newCalendar = false
    @State private var confirmRemove = false
    @State private var password = ""
    @State private var syncing = false

    var body: some View {
        List {
            Section("Calendars") {
                ForEach(account.sortedCalendars) { c in
                    NavigationLink { CalendarEditView(calendar: c) } label: {
                        HStack {
                            Circle().fill(c.color).frame(width: 12, height: 12)
                            Text(c.name)
                            Spacer()
                            Text("\(c.events?.filter { !$0.pendingDelete }.count ?? 0)").foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
                Button { newCalendar = true } label: { Label("New Calendar", systemImage: "plus") }
            }
            if account.kind.isRemote {
                Section {
                    TextField("Name", text: $account.name)
                    LabeledContent("Server", value: account.serverURL).lineLimit(1).truncationMode(.middle)
                    LabeledContent("User", value: account.username)
                    if account.needsPassword {
                        Label("The server rejected the saved password, so automatic sync is paused. Type the current password below and tap Sync Now.", systemImage: "key.slash")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    SecureField(account.needsPassword ? "Current password" : "New password (optional)", text: $password)
                        .onSubmit {
                            let p = password.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !p.isEmpty else { return }
                            Keychain.set(p, for: account.id); password = ""
                            syncing = true
                            Task { await store.sync(account); syncing = false }
                        }
                    Toggle("Allow self-signed certificate", isOn: $account.allowSelfSigned)
                } header: { Text("Connection") } footer: {
                    Text("Turn on self-signed certificates only for your own home-lab server.")
                }
                Section {
                    Button {
                        let p = password.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !p.isEmpty { Keychain.set(p, for: account.id); password = "" }
                        syncing = true
                        Task { await store.sync(account); syncing = false }
                    } label: { Label(syncing ? "Syncing…" : "Sync Now", systemImage: "arrow.triangle.2.circlepath") }
                    .disabled(syncing)
                    if let e = account.lastError { Text(e).font(.footnote).foregroundStyle(.orange) }
                    if let s = account.lastSync { LabeledContent("Last sync", value: s.formatted(date: .abbreviated, time: .shortened)) }
                }
                Section {
                    Button("Remove Account", role: .destructive) { confirmRemove = true }
                } footer: { Text("Removing the account only deletes this device's copy. Your events stay on the server.") }
            }
        }
        .navigationTitle(account.kind == .local ? "On This Device" : account.name)
        .sheet(isPresented: $newCalendar) { NewCalendarView(account: account).tint(settings.accent) }
        .confirmationDialog("Remove \(account.name)?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { store.deleteAccount(account); dismiss() }
        }
        .onDisappear { store.save() }
    }
}

struct NewCalendarView: View {
    @EnvironmentObject var store: CalendarStore
    @Environment(\.dismiss) private var dismiss
    let account: Account
    @State private var name = ""
    @State private var color = Palette.colors[0]
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                TextField("Calendar name", text: $name)
                ColorGrid(selection: $color)
                if let error { Text(error).foregroundStyle(.red).font(.footnote) }
                Section { } footer: {
                    Text(account.kind.isRemote ? "The calendar is created on \(account.name) and syncs to every device using it." : "The calendar is stored only on this device.")
                }
            }
            .navigationTitle("New Calendar").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        busy = true
                        Task {
                            do { _ = try await store.engine.createCalendar(in: account, name: name, colorHex: color); store.bump(); dismiss() }
                            catch { self.error = error.localizedDescription }
                            busy = false
                        }
                    }
                    .disabled(name.isEmpty || busy)
                }
            }
        }
    }
}

// MARK: - Calendar edit

struct CalendarEditView: View {
    @EnvironmentObject var store: CalendarStore
    @Environment(\.dismiss) private var dismiss
    @Bindable var calendar: CalendarSource
    @State private var moveTarget: CalendarSource?
    @State private var confirmDelete = false

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $calendar.name)
                Toggle("Show in calendar", isOn: $calendar.isVisible)
            }
            Section("Color") { ColorGrid(selection: $calendar.colorHex) }
            Section {
                LabeledContent("Stored", value: calendar.isRemote ? "On \(calendar.account?.name ?? "server")" : "On this device")
                LabeledContent("Events", value: "\(calendar.events?.filter { !$0.pendingDelete }.count ?? 0)")
                if calendar.isReadOnly { Label("Read-only on the server", systemImage: "lock") }
            }
            Section {
                Picker("Move all events to", selection: $moveTarget) {
                    Text("Choose…").tag(CalendarSource?.none)
                    ForEach(store.writableCalendars.filter { $0.id != calendar.id }) { c in
                        Text("\(c.name) — \(c.isRemote ? (c.account?.name ?? "Server") : "This device")").tag(Optional(c))
                    }
                }
                if let t = moveTarget {
                    Button("Move \(calendar.events?.count ?? 0) events to \(t.name)") {
                        store.engine.moveEvents(from: calendar, to: t)
                        store.bump()
                        if let a = t.account, a.kind.isRemote, !a.needsPassword { Task { await store.sync(a) } }
                        if let a = calendar.account, a.kind.isRemote, !a.needsPassword { Task { await store.sync(a) } }
                        moveTarget = nil
                    }
                }
            } header: { Text("Device ↔ Server") } footer: {
                Text("Move a calendar's events from this device to a server (or back) without losing anything.")
            }
            if calendar.account?.kind == .local {
                Section { Button("Delete Calendar", role: .destructive) { confirmDelete = true } }
            }
        }
        .navigationTitle(calendar.name)
        .onDisappear { store.save() }
        .confirmationDialog("Delete \(calendar.name) and all its events?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { store.context.delete(calendar); store.save(); dismiss() }
        }
    }
}

struct ColorGrid: View {
    @Binding var selection: String
    var colors: [String] = Palette.colors
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
            ForEach(colors, id: \.self) { hex in
                Circle().fill(Color(hex: hex)).frame(width: 32, height: 32)
                    .overlay { if selection.uppercased() == hex.uppercased() { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) } }
                    .onTapGesture { selection = hex }
                    .accessibilityLabel(hex)
            }
            ColorPicker("", selection: Binding(get: { Color(hex: selection) }, set: { selection = UIColor($0).hexString }), supportsOpacity: false)
                .labelsHidden()
        }
        .padding(.vertical, 6)
    }
}
