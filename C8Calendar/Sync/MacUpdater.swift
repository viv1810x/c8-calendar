#if targetEnvironment(macCatalyst)
import CryptoKit
import Darwin
import SwiftUI
import UIKit

/// Self-updater for the Mac app downloaded from GitHub (the DMG). The App Store copy has no update repository in
/// its Info.plist, so this stays switched off there and the App Store handles updates.
///
/// Releases are GitHub Releases tagged "apps-vX.Y.Z" with "C8-Calendar-X.Y.Z-mac.zip" and SHA256SUMS.
@MainActor
final class MacUpdater: ObservableObject {
    static let shared = MacUpdater()

    @Published private(set) var latest: String?
    @Published private(set) var notes = ""
    @Published private(set) var available = false
    @Published private(set) var status = ""
    @Published private(set) var busy = false
    @Published var showPrompt = false

    let repo = (Bundle.main.object(forInfoDictionaryKey: "C8UpdateRepo") as? String ?? "").trimmingCharacters(in: .whitespaces)
    var isEnabled: Bool { !repo.isEmpty && !repo.hasPrefix("$(") }
    var current: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }
    @AppStorage("macAutoUpdateCheck") var autoCheck = true

    private var assetURL: URL?
    private var sumsURL: URL?
    private var page: URL?
    private var assetName = ""

    private var apiBase: String {
        #if DEBUG
        if let s = UserDefaults.standard.string(forKey: "updateAPI") { return s } // tests use a local fake GitHub
        #endif
        return "https://api.github.com"
    }

    private struct Release: Decodable {
        let tag_name: String
        let body: String?
        let draft: Bool?
        let prerelease: Bool?
        let html_url: String?
        let assets: [Asset]
        struct Asset: Decodable { let name: String; let browser_download_url: String }
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        a.compare(b, options: .numeric) == .orderedDescending
    }

    /// Checks GitHub. `userInitiated` shows "you're up to date" instead of staying quiet.
    func check(userInitiated: Bool = false) async {
        guard isEnabled else { return }
        if !userInitiated {
            let last = UserDefaults.standard.double(forKey: "macUpdateLastCheck")
            guard autoCheck, Date().timeIntervalSince1970 - last > 20 * 3600 else { return }
        }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "macUpdateLastCheck")
        status = "Checking…"
        do {
            var req = URLRequest(url: URL(string: "\(apiBase)/repos/\(repo)/releases?per_page=30")!)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            req.setValue("C8Calendar-Updater", forHTTPHeaderField: "User-Agent")
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { status = "GitHub didn't answer."; return }
            let releases = try JSONDecoder().decode([Release].self, from: data)
                .filter { $0.tag_name.hasPrefix("apps-v") && $0.draft != true && $0.prerelease != true }
                .sorted { Self.isNewer(String($0.tag_name.dropFirst(6)), than: String($1.tag_name.dropFirst(6))) }
            guard let top = releases.first else { status = "No releases yet."; return }
            let v = String(top.tag_name.dropFirst(6))
            latest = v
            notes = top.body ?? ""
            page = top.html_url.flatMap(URL.init(string:))
            assetName = "C8-Calendar-\(v)-mac.zip"
            assetURL = top.assets.first { $0.name == assetName }.flatMap { URL(string: $0.browser_download_url) }
            sumsURL = top.assets.first { $0.name == "SHA256SUMS" }.flatMap { URL(string: $0.browser_download_url) }
            available = Self.isNewer(v, than: current)
            status = available ? "Version \(v) is available (you have \(current))." : "You have the newest version (\(current))."
            if available && (userInitiated || UserDefaults.standard.string(forKey: "macSkipUpdate") != v) { showPrompt = true }
        } catch {
            status = "Couldn't check for updates."
        }
    }

    func skipThisVersion() {
        if let latest { UserDefaults.standard.set(latest, forKey: "macSkipUpdate") }
        showPrompt = false
    }

    /// Downloads, verifies and installs the update, then reopens the app.
    func install() async {
        guard let assetURL, let sumsURL else {
            if let page { await UIApplication.shared.open(page) }
            return
        }
        busy = true
        defer { busy = false }
        do {
            status = "Downloading…"
            let (sumsData, _) = try await URLSession.shared.data(from: sumsURL)
            let want = String(decoding: sumsData, as: UTF8.self).split(separator: "\n").compactMap { line -> String? in
                let f = line.split(separator: " ", omittingEmptySubsequences: true)
                return f.count == 2 && f[1].trimmingCharacters(in: CharacterSet(charactersIn: "*")) == assetName ? String(f[0]).lowercased() : nil
            }.first
            guard let want else { status = "The release has no checksum; nothing was changed."; return }
            let (tmpFile, _) = try await URLSession.shared.download(from: assetURL)
            let zip = FileManager.default.temporaryDirectory.appendingPathComponent(assetName)
            try? FileManager.default.removeItem(at: zip)
            try FileManager.default.moveItem(at: tmpFile, to: zip)
            let digest = SHA256.hash(data: try Data(contentsOf: zip)).map { String(format: "%02x", $0) }.joined()
            guard digest == want else { status = "The download was damaged (checksum mismatch); nothing was changed."; return }

            let app = Bundle.main.bundleURL
            guard FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
                status = "Can't replace the app in \(app.deletingLastPathComponent().path). Download the update from GitHub."
                if let page { await UIApplication.shared.open(page) }
                return
            }
            status = "Installing… C8 Calendar will reopen."
            try launchReplacer(zip: zip, app: app)
            try? await Task.sleep(for: .milliseconds(400))
            exit(0)
        } catch {
            status = "Update failed: \(error.localizedDescription)"
        }
    }

    /// A tiny shell script finishes the job after this app quits: unpack, swap, reopen.
    private func launchReplacer(zip: URL, app: URL) throws {
        let q = { (s: String) in "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let script = """
        #!/bin/sh
        while kill -0 \(getpid()) 2>/dev/null; do sleep 0.3; done
        TMP=$(mktemp -d)
        /usr/bin/ditto -x -k \(q(zip.path)) "$TMP" || exit 1
        NEW=$(find "$TMP" -maxdepth 1 -name '*.app' | head -n 1)
        [ -n "$NEW" ] || exit 1
        rm -rf \(q(app.path + ".old"))
        mv \(q(app.path)) \(q(app.path + ".old")) && mv "$NEW" \(q(app.path)) && rm -rf \(q(app.path + ".old"))
        [ -d \(q(app.path)) ] || mv \(q(app.path + ".old")) \(q(app.path))
        /usr/bin/xattr -dr com.apple.quarantine \(q(app.path)) 2>/dev/null
        rm -rf "$TMP" \(q(zip.path))
        /usr/bin/open \(q(app.path))
        """
        let scriptURL = FileManager.default.temporaryDirectory.appendingPathComponent("c8-update-\(UUID().uuidString).sh")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        var pid: pid_t = 0
        let args = ["/bin/sh", scriptURL.path]
        var cargs = args.map { strdup($0) } + [nil]
        defer { cargs.forEach { free($0) } }
        let rc = posix_spawn(&pid, "/bin/sh", nil, nil, &cargs, environ)
        if rc != 0 { throw NSError(domain: NSPOSIXErrorDomain, code: Int(rc)) }
    }
}

/// "Update available" prompt shown over the main window.
struct MacUpdatePrompt: ViewModifier {
    @ObservedObject var updater = MacUpdater.shared
    func body(content: Content) -> some View {
        content
            .task {
                #if DEBUG
                if UserDefaults.standard.bool(forKey: "testUpdateNow") {
                    await updater.check(userInitiated: true)
                    if updater.available { await updater.install() }
                    return
                }
                #endif
                await updater.check()
            }
            .alert("C8 Calendar \(updater.latest ?? "") is available", isPresented: $updater.showPrompt) {
                Button("Update Now") { Task { await updater.install() } }
                Button("Later", role: .cancel) {}
                Button("Skip This Version") { updater.skipThisVersion() }
            } message: {
                Text(updater.notes.isEmpty ? "You have \(updater.current)." : String(updater.notes.prefix(300)))
            }
    }
}

/// Settings → Updates (Mac app from GitHub only).
struct MacUpdateSettings: View {
    @ObservedObject var updater = MacUpdater.shared
    var body: some View {
        Section {
            LabeledContent("Version", value: updater.current)
            Toggle("Check for updates automatically", isOn: $updater.autoCheck)
            Button(updater.busy ? "Updating…" : "Check for Updates") { Task { await updater.check(userInitiated: true) } }
                .disabled(updater.busy)
            if updater.available {
                Button("Install \(updater.latest ?? "") Now") { Task { await updater.install() } }.disabled(updater.busy)
            }
            if !updater.status.isEmpty { Text(updater.status).font(.footnote).foregroundStyle(.secondary) }
        } header: { Text("Updates") } footer: {
            Text("Updates come from the C8 Calendar releases on GitHub and are checked before installing.")
        }
    }
}
#endif
