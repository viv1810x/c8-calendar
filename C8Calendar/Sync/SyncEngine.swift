import Foundation
import SwiftData

/// Two-way CalDAV sync. Local changes are pushed first (with If-Match so nothing is overwritten blindly),
/// then the server's ETags are diffed against ours and only changed events are downloaded.
@MainActor
final class SyncEngine {
    let context: ModelContext
    init(context: ModelContext) { self.context = context }

    func client(for a: Account, password: String? = nil) -> CalDAVClient {
        CalDAVClient(username: a.username, password: password ?? Keychain.get(a.id), allowSelfSigned: a.allowSelfSigned)
    }

    func sync(_ account: Account) async {
        guard account.kind.isRemote, let base = URL(string: account.serverURL) else { return }
        let client = client(for: account)
        do {
            try await refreshCalendars(account, client: client, base: base)
            // Deletions first, everywhere: a moved event's old copy must be gone before the new one is uploaded
            // (iCloud and others reject the same UID twice).
            var deleted = Set<UUID>()
            for cal in account.sortedCalendars where cal.remoteURL != nil {
                if try await pushDeletes(cal, client: client) { deleted.insert(cal.id) }
            }
            for cal in account.sortedCalendars where cal.remoteURL != nil {
                if deleted.contains(cal.id) { cal.ctag = nil } // force a pull
                try await sync(cal, client: client)
            }
            account.lastSync = Date()
            account.lastError = nil
            account.needsPassword = false
        } catch {
            account.lastError = error.localizedDescription
            switch error {
            case CalDAVError.unauthorized, CalDAVError.rateLimited: account.needsPassword = true
            default: break
            }
        }
        try? context.save()
    }

    /// Adds calendars that appeared on the server and removes ones that were deleted there.
    func refreshCalendars(_ account: Account, client: CalDAVClient, base: URL) async throws {
        let remote = try await client.discover(base)
        var existing = Dictionary((account.calendars ?? []).compactMap { c in c.remoteURL.map { ($0, c) } }, uniquingKeysWith: { a, _ in a })
        for (i, r) in remote.enumerated() {
            if let c = existing.removeValue(forKey: r.url.absoluteString) {
                if c.name != r.name { c.name = r.name }
                c.isReadOnly = r.readOnly
            } else {
                let used = (account.calendars ?? []).map(\.colorHex)
                let c = CalendarSource(name: r.name, colorHex: r.colorHex ?? Palette.next(after: used), remoteURL: r.url.absoluteString, account: account)
                c.isReadOnly = r.readOnly
                c.sortOrder = i
                context.insert(c)
                account.calendars?.append(c)
            }
        }
        // Calendars gone from the server: drop them unless they still hold unsent changes.
        for (_, c) in existing where !(c.events ?? []).contains(where: { $0.needsUpload }) {
            context.delete(c)
        }
    }

    /// Sends pending deletions for one calendar. Returns true if anything was deleted.
    @discardableResult
    func pushDeletes(_ cal: CalendarSource, client: CalDAVClient) async throws -> Bool {
        var any = false
        for ev in cal.events ?? [] where ev.pendingDelete {
            if let u = ev.remoteURL.flatMap(URL.init(string:)) {
                do { try await client.delete(u, etag: ev.etag) }
                catch CalDAVError.conflict { ev.pendingDelete = false; ev.etag = nil; continue } // changed remotely: pull restores it
            }
            context.delete(ev); any = true
        }
        return any
    }

    func sync(_ cal: CalendarSource, client: CalDAVClient) async throws {
        guard let calURL = cal.remoteURL.flatMap(URL.init(string:)) else { return }
        var pushed = false

        // 1. Push deletions and edits.
        for ev in cal.events ?? [] {
            if ev.pendingDelete {
                if let u = ev.remoteURL.flatMap(URL.init(string:)) {
                    do { try await client.delete(u, etag: ev.etag) } catch CalDAVError.conflict { /* changed remotely: pull will restore it */ ev.pendingDelete = false; ev.etag = nil; continue }
                }
                context.delete(ev); pushed = true
            } else if ev.needsUpload {
                guard !cal.isReadOnly else { ev.needsUpload = false; continue }
                let url = ev.remoteURL.flatMap(URL.init(string:)) ?? calURL.appendingPathComponent(safeName(ev.uid) + ".ics")
                do {
                    let tag = try await client.put(url, ics: ev.ics, etag: ev.remoteURL == nil ? nil : ev.etag)
                    ev.remoteURL = url.absoluteString
                    ev.etag = tag  // may be nil: then the pull below fetches the server's tag
                    ev.needsUpload = false
                } catch CalDAVError.conflict {
                    ev.needsUpload = false; ev.etag = nil // server wins; refetched below
                }
                pushed = true
            }
        }

        // 2. Pull if anything changed.
        let tag = try await client.ctag(calURL)
        if !pushed, let tag, tag == cal.ctag { return }

        let remote = try await client.etags(calURL)
        var local: [String: EventResource] = [:]
        for ev in cal.events ?? [] { if let u = ev.remoteURL { local[u] = ev } }

        for (url, ev) in local where remote[url] == nil && !ev.needsUpload {
            context.delete(ev)
        }
        let changed = remote.filter { url, etag in
            guard let ev = local[url] else { return true }
            return !ev.needsUpload && ev.etag != etag
        }.compactMap { URL(string: $0.key) }

        for chunk in stride(from: 0, to: changed.count, by: 50).map({ Array(changed[$0..<min($0 + 50, changed.count)]) }) {
            for res in try await client.multiget(calURL, urls: chunk) {
                guard res.ics.contains("BEGIN:VEVENT") else { continue }
                let key = res.url.absoluteString
                if let ev = local[key] {
                    ev.ics = res.ics; ev.etag = res.etag ?? remote[key]; ev.refreshIndex()
                } else {
                    let ev = EventResource(ics: res.ics, calendar: cal)
                    ev.remoteURL = key; ev.etag = res.etag ?? remote[key]
                    context.insert(ev)
                    local[key] = ev
                }
            }
        }
        cal.ctag = try await client.ctag(calURL) ?? tag
    }

    private func safeName(_ uid: String) -> String {
        let ok = uid.allSatisfy { $0.isLetter || $0.isNumber || "-_.@".contains($0) }
        return ok && !uid.isEmpty ? uid : UUID().uuidString
    }

    // MARK: Moving between device and server

    /// Moves every event of `from` into `to` (device ↔ server, server ↔ server).
    func moveEvents(from: CalendarSource, to: CalendarSource) {
        for ev in from.events ?? [] where !ev.pendingDelete {
            let copy = EventResource(ics: ev.ics, calendar: to)
            copy.needsUpload = to.isRemote
            context.insert(copy)
            if from.isRemote && ev.remoteURL != nil { ev.pendingDelete = true } else { context.delete(ev) }
        }
        try? context.save()
    }

    func moveEvent(_ ev: EventResource, to: CalendarSource) {
        guard ev.calendar?.id != to.id else { return }
        let copy = EventResource(ics: ev.ics, calendar: to)
        copy.needsUpload = to.isRemote
        context.insert(copy)
        if ev.calendar?.isRemote == true && ev.remoteURL != nil { ev.pendingDelete = true } else { context.delete(ev) }
    }

    /// Creates a calendar on the server (MKCALENDAR) or on the device.
    func createCalendar(in account: Account, name: String, colorHex: String) async throws -> CalendarSource {
        var remote: String?
        if account.kind.isRemote, let base = URL(string: account.serverURL) {
            let client = client(for: account)
            guard let home = try await client.homeSet(base) else { throw CalDAVError.notCalDAV }
            remote = try await client.makeCalendar(home: home, name: name, colorHex: colorHex).absoluteString
        }
        let c = CalendarSource(name: name, colorHex: colorHex, remoteURL: remote, account: account)
        c.sortOrder = (account.calendars?.count ?? 0)
        context.insert(c)
        account.calendars?.append(c)
        try? context.save()
        return c
    }
}
