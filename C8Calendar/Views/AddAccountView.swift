import SwiftUI

struct AddAccountView: View {
    @EnvironmentObject var store: CalendarStore
    @Environment(\.dismiss) private var dismiss
    let kind: AccountKind

    @State private var name = ""
    @State private var url = ""
    @State private var username = ""
    @State private var password = ""
    @State private var allowSelfSigned = false
    @State private var busy = false
    @State private var error: String?
    @State private var found: [RemoteCalendar] = []

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: kind.symbol).font(.largeTitle).foregroundStyle(.tint).frame(width: 50)
                        VStack(alignment: .leading) { Text(kind.title).font(.headline); Text(kind.subtitle).font(.footnote).foregroundStyle(.secondary) }
                    }
                }
                Section {
                    TextField("Account name", text: $name, prompt: Text(defaultName))
                    if kind != .icloud {
                        TextField("Server address", text: $url, prompt: Text(kind == .nextcloud ? "https://cloud.example.com" : "https://calendar.example.com/dav"))
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    TextField(kind == .icloud ? "Apple ID (email)" : "Username", text: $username)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.username)
                    SecureField(kind == .icloud ? "App-specific password" : "Password", text: $password).textContentType(.password)
                    if kind != .icloud { Toggle("Allow self-signed certificate", isOn: $allowSelfSigned) }
                } footer: { Text(help) }

                if let error { Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) } }

                if !found.isEmpty {
                    Section("Found \(found.count) calendars") {
                        ForEach(found, id: \.url) { c in
                            HStack {
                                Circle().fill(Color(hex: c.colorHex ?? "#888888")).frame(width: 10, height: 10)
                                Text(c.name)
                                if c.readOnly { Spacer(); Image(systemName: "lock").foregroundStyle(.secondary) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Add \(kind.title)").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else {
                        Button(found.isEmpty ? "Connect" : "Save", action: found.isEmpty ? connect : save).bold()
                            .disabled(username.isEmpty || password.isEmpty || (kind != .icloud && url.isEmpty))
                    }
                }
            }
        }
    }

    private var defaultName: String {
        switch kind {
        case .icloud: return "iCloud"
        case .nextcloud: return "Nextcloud"
        default: return URL(string: normalizedURL)?.host ?? "Calendar Server"
        }
    }

    private var help: String {
        switch kind {
        case .icloud: return "Create an app-specific password at account.apple.com → Sign-In and Security → App-Specific Passwords. Your normal Apple ID password won't work."
        case .nextcloud: return "Use your Nextcloud address (for example https://c8server.your-tailnet.ts.net:8443). An app password from Nextcloud → Settings → Security is recommended."
        case .caldav: return "Enter the server root or the CalDAV address. Works with Radicale, Baïkal, SOGo, Zimbra, Kerio, Fastmail, Synology and most company CalDAV servers. For Exchange/Microsoft 365, add the account in the system Settings app and turn on Device Accounts."
        case .local: return ""
        }
    }

    private var normalizedURL: String {
        var u = (kind == .icloud ? AccountKind.icloud.defaultURL : url).trimmingCharacters(in: .whitespaces)
        if !u.isEmpty && !u.contains("://") { u = "https://" + u }
        if kind == .nextcloud, !u.contains("/remote.php") {
            u = u.hasSuffix("/") ? u + "remote.php/dav/" : u + "/remote.php/dav/"
        }
        return u
    }

    private func connect() {
        error = nil
        guard let base = URL(string: normalizedURL), base.host != nil else { error = CalDAVError.badURL.localizedDescription; return }
        busy = true
        Task {
            do {
                let client = CalDAVClient(username: username, password: password, allowSelfSigned: allowSelfSigned)
                found = try await client.discover(base)
                if found.isEmpty { error = CalDAVError.notCalDAV.localizedDescription }
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            busy = false
        }
    }

    private func save() {
        let acc = Account(name: name.isEmpty ? defaultName : name, kind: kind, serverURL: normalizedURL,
                          username: username, allowSelfSigned: allowSelfSigned)
        store.context.insert(acc)
        Keychain.set(password, for: acc.id)
        store.save()
        Task { await store.sync(acc) }
        dismiss()
    }
}
