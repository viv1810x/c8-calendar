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
    @StateObject private var browser = ServerBrowser()
    @State private var resolving: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: kind.symbol).font(.largeTitle).foregroundStyle(.tint).frame(width: 50)
                        VStack(alignment: .leading) { Text(kind.title).font(.headline); Text(kind.subtitle).font(.footnote).foregroundStyle(.secondary) }
                    }
                }
                if kind == .c8server {
                    Section {
                        if browser.servers.isEmpty {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("Looking for servers on this network…").foregroundStyle(.secondary)
                            }
                        }
                        ForEach(browser.servers) { s in
                            Button {
                                Task {
                                    resolving = s.name
                                    if let u = await browser.resolve(s) { url = u; if name.isEmpty { name = s.name } }
                                    resolving = nil
                                }
                            } label: {
                                HStack {
                                    Image(systemName: "server.rack").foregroundStyle(.tint)
                                    Text(s.name).foregroundStyle(.primary)
                                    Spacer()
                                    if resolving == s.name { ProgressView() }
                                    else if !url.isEmpty && name == s.name { Image(systemName: "checkmark").foregroundStyle(.tint) }
                                }
                            }
                        }
                    } header: { Text("Found nearby") } footer: {
                        Text("Servers on your Wi-Fi appear here. Away from home, type the address below instead.")
                    }
                }
                Section {
                    TextField("Account name", text: $name, prompt: Text(defaultName))
                    if kind != .icloud {
                        TextField("Server address", text: $url, prompt: Text(placeholder))
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    TextField(kind == .icloud ? "Apple ID (email)" : "Username", text: $username)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.username)
                    SecureField(kind == .icloud ? "App-specific password" : "Password", text: $password).textContentType(.password)
                    if kind != .icloud { Toggle("Allow self-signed certificate", isOn: $allowSelfSigned) }
                } footer: { Text(help) }

                if kind == .c8server {
                    Section("Don't have one yet?") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Install it on any computer that stays on (home server, Raspberry Pi, NAS, Mac or VPS). Paste this in its Terminal:")
                                .font(.footnote)
                            Text(Self.installCommand).font(.caption.monospaced()).padding(8)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Color(.tertiarySystemFill)))
                            Button { UIPasteboard.general.string = Self.installCommand } label: { Label("Copy Command", systemImage: "doc.on.doc") }
                                .font(.footnote)
                            Text("It prints a username and password, and the server then shows up above automatically. Windows and Docker downloads: github.com/\(Self.repo)")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        .textSelection(.enabled)
                    }
                }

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
            .onAppear { if kind == .c8server { browser.start() } }
            .onDisappear { browser.stop() }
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

    static let repo = "viv1810x/c8-calendar-server"
    static let installCommand = "curl -fsSL https://raw.githubusercontent.com/\(repo)/HEAD/get.sh | sh"

    private var placeholder: String {
        switch kind {
        case .c8server: return "http://192.168.1.10:5232"
        case .nextcloud: return "https://cloud.example.com"
        default: return "https://calendar.example.com/dav"
        }
    }

    private var defaultName: String {
        switch kind {
        case .c8server: return URL(string: normalizedURL)?.host.map { "C8 Server (\($0))" } ?? "C8 Calendar Server"
        case .icloud: return "iCloud"
        case .nextcloud: return "Nextcloud"
        default: return URL(string: normalizedURL)?.host ?? "Calendar Server"
        }
    }

    private var help: String {
        switch kind {
        case .c8server: return "Enter the address the server printed when it started (port 5232 by default). It can be a home IP, a Tailscale name or an https:// domain."
        case .icloud: return "Create an app-specific password at account.apple.com → Sign-In and Security → App-Specific Passwords. Your normal Apple ID password won't work."
        case .nextcloud: return "Use your Nextcloud address (for example https://c8server.your-tailnet.ts.net:8443). An app password from Nextcloud → Settings → Security is recommended."
        case .caldav: return "Enter the server root or the CalDAV address. Works with Radicale, Baïkal, SOGo, Zimbra, Kerio, Fastmail, Synology and most company CalDAV servers. For Exchange/Microsoft 365, add the account in the system Settings app and turn on Device Accounts."
        case .local: return ""
        }
    }

    /// Pasted logins often carry a stray space or line break; servers would reject them.
    private var cleanUser: String { username.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var cleanPassword: String { password.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The address that worked when connecting (may differ from what was typed, e.g. http instead of https).
    @State private var workingURL: String?

    private var normalizedURL: String { workingURL ?? kind.candidateURLs(typed: url).first ?? "" }

    private func connect() {
        error = nil
        let candidates = kind.candidateURLs(typed: url)
        guard !candidates.isEmpty, candidates.allSatisfy({ URL(string: $0)?.host != nil }) else { error = CalDAVError.badURL.localizedDescription; return }
        busy = true
        Task {
            let client = CalDAVClient(username: cleanUser, password: cleanPassword, allowSelfSigned: allowSelfSigned)
            var lastError: Error = CalDAVError.notCalDAV
            for candidate in candidates {
                do {
                    let cals = try await client.discover(URL(string: candidate)!)
                    if !cals.isEmpty { found = cals; workingURL = candidate; error = nil; busy = false; return }
                } catch CalDAVError.unauthorized {
                    lastError = CalDAVError.unauthorized // the server answered: no point trying other addresses
                    break
                } catch {
                    lastError = error
                }
            }
            if case CalDAVError.unauthorized = lastError {
                // Explain for the kind of server they picked, not every kind at once.
                switch kind {
                case .c8server: self.error = "Your C8 Calendar Server didn't accept that username or password. Both are case-sensitive; if you pasted them, check for extra spaces."
                case .nextcloud: self.error = "Nextcloud didn't accept that login. If your account uses two-step login, create an app password in Nextcloud → Settings → Security and use that."
                case .icloud: self.error = "iCloud didn't accept that login. Use your Apple ID email and an app-specific password from account.apple.com (not your normal password)."
                default: self.error = "The server didn't accept that username or password."
                }
                busy = false
                return
            }
            let msg = lastError is URLError
                ? "Nothing answered at that address. Make sure your calendar server (C8 Calendar Server or Nextcloud) is running there, and check the address and port (C8 Calendar Server uses 5232)."
                : ((lastError as? LocalizedError)?.errorDescription ?? lastError.localizedDescription)
            self.error = candidates.count > 1 && !(lastError is CalDAVError) ? "\(msg) (tried \(candidates.joined(separator: " and ")))" : msg
            busy = false
        }
    }

    private func save() {
        let acc = Account(name: name.isEmpty ? defaultName : name, kind: kind, serverURL: normalizedURL,
                          username: cleanUser, allowSelfSigned: allowSelfSigned)
        guard Keychain.set(cleanPassword, for: acc.id) else {
            error = "This device wouldn't let C8 Calendar save the password in the Keychain, so sync can't sign in. Restart the device and try again."
            return
        }
        store.context.insert(acc)
        store.save()
        Task { await store.sync(acc) }
        dismiss()
    }
}
