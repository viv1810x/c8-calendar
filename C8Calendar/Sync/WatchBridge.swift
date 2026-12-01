import Foundation
import SwiftData
import UIKit
import os

private let watchLog = Logger(subsystem: "com.c8server.calendar", category: "watch")
#if canImport(WatchConnectivity)
import WatchConnectivity
#endif

/// Keeps the Apple Watch's copy of the calendar up to date and applies events created on the watch.
@MainActor
final class WatchBridge: NSObject {
    static let shared = WatchBridge()
    private weak var store: CalendarStore?
    private var pending: Task<Void, Never>?
    /// Watch changes already saved here (so a re-delivered change is never applied twice).
    private var applied: [UUID] = (UserDefaults.standard.stringArray(forKey: "watchApplied") ?? []).compactMap(UUID.init)

    func activate(store: CalendarStore) {
        self.store = store
        #if canImport(WatchConnectivity) && !targetEnvironment(macCatalyst)
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
        #endif
    }

    /// Debounced so a sync touching many events sends one update.
    func push(from store: CalendarStore) {
        #if canImport(WatchConnectivity) && !targetEnvironment(macCatalyst)
        guard WCSession.isSupported() else { return }
        pending?.cancel()
        pending = Task { [weak store] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let store else { return }
            self.send(store)
        }
        #endif
    }

    // MARK: Building the watch's copy

    static func payload(from store: CalendarStore, applied: [UUID]) -> WatchPayload {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let start = cal.date(byAdding: .day, value: -31, to: today)!
        let end = cal.date(byAdding: .day, value: 366, to: today)!
        let resources = Dictionary(((try? store.context.fetch(FetchDescriptor<EventResource>())) ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        // Daily sun times (sunrise, golden hour…) only for the next two weeks, to keep the watch's copy small.
        let sunCutoff = cal.date(byAdding: .day, value: 14, to: today)!
        let all = store.occurrences(in: DateInterval(start: start, end: end)).filter { o in
            if case .special = o.ref, !o.allDay { return o.start >= today && o.start < sunCutoff }
            return true
        }
        let events: [WatchEvent] = all.prefix(6000).map { o in
            var calID = "", ref = "", canDelete = true
            switch o.ref {
            case .stored(let id):
                ref = "s:\(id.uuidString)"
                if let c = resources[id]?.calendar { calID = "s:\(c.id.uuidString)"; canDelete = !c.isReadOnly }
            case .device(let id):
                ref = "d:\(id)"
                if let ek = store.device.event(id) { calID = "d:\(ek.calendar.calendarIdentifier)"; canDelete = ek.calendar.allowsContentModifications }
            case .special(let id):
                ref = "x:\(id)"; canDelete = false
            }
            return WatchEvent(id: o.id, title: o.displayTitle, start: o.start, end: o.end, allDay: o.allDay, colorHex: o.colorHex,
                              location: o.location, calendarName: o.calendarName, notes: String(o.notes.prefix(500)),
                              calendarID: calID, ref: ref, isRecurring: o.isRecurring, canDelete: canDelete)
        }

        var calendars: [WatchCalendar] = store.writableCalendars.map { c in
            WatchCalendar(id: "s:\(c.id.uuidString)", name: c.name, colorHex: c.colorHex,
                          group: c.account?.kind == .local ? "On iPhone" : (c.account?.name ?? "Server"))
        }
        calendars += store.device.writableCalendars.map {
            WatchCalendar(id: "d:\($0.calendarIdentifier)", name: $0.title, colorHex: UIColor(cgColor: $0.cgColor).hexString, group: $0.source.title)
        }

        let s = AppSettings.shared
        let prefs = WatchPrefs(accentHex: s.accentHex, use24Hour: s.use24Hour, firstWeekday: s.firstWeekday,
                               defaultDuration: s.defaultDuration, defaultCalendarID: store.defaultCalendar.map { "s:\($0.id.uuidString)" } ?? calendars.first?.id ?? "")
        return WatchPayload(events: events, calendars: calendars, prefs: prefs, appliedChanges: Array(applied.suffix(300)),
                            rangeStart: start, rangeEnd: end, generated: Date())
    }

    /// The copy, compressed. Usually 10–40 KB, small enough for application context and message replies.
    func compressedPayload() -> Data? {
        guard let store, let data = try? JSONEncoder().encode(Self.payload(from: store, applied: applied)) else { return nil }
        return try? (data as NSData).compressed(using: .zlib) as Data
    }

    private func send(_ store: CalendarStore) {
        #if canImport(WatchConnectivity) && !targetEnvironment(macCatalyst)
        let s = WCSession.default
        guard s.activationState == .activated, s.isPaired, s.isWatchAppInstalled else { return }
        // Application context always holds just the latest copy and is delivered as soon as the watch app runs.
        if let z = compressedPayload(), z.count < 60_000 {
            do {
                try s.updateApplicationContext(["payloadZ": z])
                watchLog.info("sent calendar copy via context (\(z.count) bytes)")
                return
            } catch { watchLog.error("context update failed: \(error.localizedDescription, privacy: .public)") }
        }
        guard let data = try? JSONEncoder().encode(Self.payload(from: store, applied: applied)) else { return }
        // Very large calendars go as a file. Only the newest copy matters.
        for t in s.outstandingFileTransfers where t.file.metadata?["kind"] as? String == "calendar" { t.cancel() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("watch-calendar-\(UUID().uuidString).json")
        do {
            try data.write(to: url)
            s.transferFile(url, metadata: ["kind": "calendar", "generated": Date().timeIntervalSince1970])
        } catch {}
        #endif
    }

    // MARK: Changes made on the watch

    func apply(_ change: WatchChange) {
        watchLog.info("watch change \(change.kind.rawValue, privacy: .public) \(change.id.uuidString, privacy: .public) store=\(self.store != nil) dup=\(self.applied.contains(change.id))")
        guard let store, !applied.contains(change.id) else { return }
        switch change.kind {
        case .add:
            var data = VEventData(uid: change.id.uuidString, title: change.title, location: change.location, notes: change.notes,
                                  start: change.start, end: change.end, allDay: change.allDay)
            if data.allDay {
                data.start = Calendar.current.startOfDay(for: data.start)
                if data.end <= data.start { data.end = Calendar.current.date(byAdding: .day, value: 1, to: data.start)! }
            }
            let target: EventDraft.Target
            if change.calendarID.hasPrefix("d:") {
                target = .device(String(change.calendarID.dropFirst(2)))
            } else if let id = UUID(uuidString: String(change.calendarID.dropFirst(2))), store.calendarSource(id) != nil {
                target = .stored(id)
            } else if let c = store.defaultCalendar {
                target = .stored(c.id)
            } else { return }
            store.save(EventDraft(data: data, target: target, resourceID: nil, deviceEventID: nil))
        case .delete:
            let ref = change.ref
            if ref.hasPrefix("w:") {
                // An event the watch created earlier: find it by its UID.
                let uid = String(ref.dropFirst(2))
                if let r = try? store.context.fetch(FetchDescriptor<EventResource>(predicate: #Predicate { $0.uid == uid })).first {
                    store.delete(occurrence(for: .stored(r.id), change), wholeSeries: true)
                }
            } else if ref.hasPrefix("s:"), let id = UUID(uuidString: String(ref.dropFirst(2))) {
                store.delete(occurrence(for: .stored(id), change), wholeSeries: change.wholeSeries)
            } else if ref.hasPrefix("d:") {
                store.delete(occurrence(for: .device(String(ref.dropFirst(2))), change), wholeSeries: change.wholeSeries)
            }
        }
        applied.append(change.id)
        if applied.count > 500 { applied.removeFirst(applied.count - 500) }
        UserDefaults.standard.set(applied.map(\.uuidString), forKey: "watchApplied")
        push(from: store)
    }

    private func occurrence(for ref: Occurrence.Ref, _ c: WatchChange) -> Occurrence {
        Occurrence(id: "", ref: ref, title: "", start: c.occurrenceStart, end: c.occurrenceStart.addingTimeInterval(60), allDay: false, colorHex: "",
                   location: "", notes: "", calendarName: "", isRecurring: c.isRecurring)
    }
}

#if canImport(WatchConnectivity) && !targetEnvironment(macCatalyst)
extension WatchBridge: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in if let store = self.store { self.push(from: store) } }
    }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in if let store = self.store { self.push(from: store) } }
    }

    /// Changes queued on the watch (delivered whenever the phone comes back in range).
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        watchLog.info("userInfo received, keys: \(userInfo.keys.joined(separator: ","), privacy: .public)")
        guard let data = userInfo[WatchChange.userInfoKey] as? Data else { return }
        let change: WatchChange
        do { change = try JSONDecoder().decode(WatchChange.self, from: data) } catch {
            watchLog.error("bad watch change: \(String(describing: error), privacy: .public)"); return
        }
        Task { @MainActor in self.apply(change) }
    }

    /// The watch asks for a fresh copy when it opens.
    /// Either a change sent directly (watch and phone are near each other) or a request for a fresh copy.
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        let change = (message[WatchChange.userInfoKey] as? Data).flatMap { try? JSONDecoder().decode(WatchChange.self, from: $0) }
        Task { @MainActor in
            if let change {
                self.apply(change)
                replyHandler(["applied": change.id.uuidString])
            } else if let z = self.compressedPayload(), z.count < 60_000 {
                replyHandler(["payloadZ": z])   // the fastest path when both are awake
            } else {
                if let store = self.store { self.send(store) }
                replyHandler(["ok": true])
            }
        }
    }

    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        try? FileManager.default.removeItem(at: fileTransfer.file.fileURL)
    }
}
#endif
