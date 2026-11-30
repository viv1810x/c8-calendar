import SwiftUI
import WatchConnectivity
import WatchKit
import os

private let log = Logger(subsystem: "com.c8server.calendar.watch", category: "sync")

/// The watch's own copy of the calendar plus a queue of changes waiting for the iPhone.
@MainActor
final class WatchModel: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = WatchModel()

    @Published private(set) var payload: WatchPayload?
    @Published private(set) var pending: [WatchChange] = []
    @Published private(set) var phoneReachable = false
    @Published var selectedDay = Calendar.current.startOfDay(for: Date())
    @Published var page: WatchPage = WatchSettings.shared.startPage

    private let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    private var calendarFile: URL { docs.appendingPathComponent("calendar.json") }
    private var pendingFile: URL { docs.appendingPathComponent("pending.json") }

    override init() {
        super.init()
        if let d = try? Data(contentsOf: calendarFile) { payload = try? JSONDecoder().decode(WatchPayload.self, from: d) }
        else if let d = UserDefaults.standard.data(forKey: "payload") { payload = try? JSONDecoder().decode(WatchPayload.self, from: d) }
        if let d = try? Data(contentsOf: pendingFile) { pending = (try? JSONDecoder().decode([WatchChange].self, from: d)) ?? [] }
        #if DEBUG
        if payload == nil && ProcessInfo.processInfo.arguments.contains("-demo") { payload = Self.demo() }
        #endif
        if WCSession.isSupported() { WCSession.default.delegate = self; WCSession.default.activate() }
    }

    // MARK: What the views show

    var prefs: WatchPrefs { payload?.prefs ?? WatchPrefs() }
    var calendars: [WatchCalendar] { payload?.calendars ?? [] }
    var lastSync: Date? { payload?.generated }

    var accent: Color {
        let s = WatchSettings.shared.accentHex
        return Color(hex: s.isEmpty ? prefs.accentHex : s)
    }
    var use24Hour: Bool {
        switch WatchSettings.shared.timeFormat { case .h12: return false; case .h24: return true; case .follow: return prefs.use24Hour }
    }
    var defaultDuration: Int { WatchSettings.shared.defaultDuration > 0 ? WatchSettings.shared.defaultDuration : prefs.defaultDuration }
    var defaultCalendarID: String {
        let mine = WatchSettings.shared.defaultCalendarID
        if !mine.isEmpty, calendars.contains(where: { $0.id == mine }) { return mine }
        return prefs.defaultCalendarID.isEmpty ? (calendars.first?.id ?? "") : prefs.defaultCalendarID
    }
    var calendar: Calendar { var c = Calendar.current; c.firstWeekday = prefs.firstWeekday; return c }

    /// The stored copy with the watch's own unsent changes applied on top.
    var events: [WatchEvent] {
        var list = payload?.events ?? []
        let deletes = pending.filter { $0.kind == .delete }
        if !deletes.isEmpty {
            list.removeAll { e in deletes.contains { d in d.ref == e.ref && (d.wholeSeries || !e.isRecurring || abs(d.occurrenceStart.timeIntervalSince(e.start)) < 1) } }
        }
        for c in pending where c.kind == .add && !deletes.contains(where: { $0.ref == "w:\(c.id.uuidString)" }) {
            let cal = calendars.first { $0.id == c.calendarID }
            list.append(WatchEvent(id: "w:\(c.id.uuidString)", title: c.title.isEmpty ? "New Event" : c.title, start: c.start, end: c.end,
                                   allDay: c.allDay, colorHex: cal?.colorHex ?? prefs.accentHex, location: c.location,
                                   calendarName: cal?.name ?? "Default calendar", notes: c.notes, calendarID: c.calendarID,
                                   ref: "w:\(c.id.uuidString)", pending: c.confirmed != true))
        }
        return list.sorted { ($0.allDay ? 0 : 1, $0.start) < ($1.allDay ? 0 : 1, $1.start) }
    }

    func events(on day: Date) -> [WatchEvent] { events.filter { $0.touches(day) } }

    var pendingCount: Int { pending.filter { $0.confirmed != true }.count }

    func time(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = use24Hour ? "HH:mm" : (Calendar.current.component(.minute, from: d) == 0 ? "h a" : "h:mm a")
        return f.string(from: d)
    }
    func timeRange(_ e: WatchEvent) -> String { e.allDay ? "All day" : "\(time(e.start)) – \(time(e.end))" }

    // MARK: Changes made on the watch

    func add(title: String, start: Date, end: Date, allDay: Bool, calendarID: String, location: String) {
        let c = WatchChange(kind: .add, title: title, start: start, end: end, allDay: allDay, location: location, calendarID: calendarID)
        pending.append(c)
        savePending()
        transfer(c)
        if WatchSettings.shared.haptics { WKInterfaceDevice.current().play(.success) }
    }

    func delete(_ e: WatchEvent, wholeSeries: Bool) {
        if e.pending, let id = UUID(uuidString: String(e.ref.dropFirst(2))) {
            // Still queued for the phone? Then just take it back.
            let queued = WCSession.isSupported() ? WCSession.default.outstandingUserInfoTransfers : []
            if let t = queued.first(where: { ($0.userInfo[WatchChange.userInfoKey] as? Data).flatMap { try? JSONDecoder().decode(WatchChange.self, from: $0) }?.id == id }) {
                t.cancel()
                pending.removeAll { $0.id == id }
                savePending()
                return
            }
        }
        let c = WatchChange(kind: .delete, ref: e.ref, occurrenceStart: e.start, isRecurring: e.isRecurring, wholeSeries: wholeSeries)
        pending.append(c)
        savePending()
        transfer(c)
        if WatchSettings.shared.haptics { WKInterfaceDevice.current().play(.click) }
    }

    /// iPhone nearby → send right away (with an acknowledgement).
    /// Otherwise → transferUserInfo, which watchOS queues and delivers when the phone is back, even days later.
    /// The iPhone ignores changes it already saved, so sending twice is harmless.
    private func transfer(_ c: WatchChange) {
        guard WCSession.isSupported(), let data = try? JSONEncoder().encode(c) else { return }
        let s = WCSession.default
        if s.activationState == .activated && s.isReachable {
            s.sendMessage([WatchChange.userInfoKey: data], replyHandler: { _ in
                log.info("iPhone saved change \(c.id.uuidString, privacy: .public)")
                Task { @MainActor in self.confirm(c.id) }
            }, errorHandler: { error in
                log.error("direct send failed, queueing: \(error.localizedDescription, privacy: .public)")
                s.transferUserInfo([WatchChange.userInfoKey: data])
            })
        } else {
            s.transferUserInfo([WatchChange.userInfoKey: data])
        }
    }

    /// The iPhone acknowledged a change. It stays visible (no longer marked "waiting") until the next copy includes it.
    private func confirm(_ id: UUID) {
        guard let i = pending.firstIndex(where: { $0.id == id }) else { return }
        pending[i].confirmed = true
        savePending()
        refresh()
    }

    private func savePending() {
        try? JSONEncoder().encode(pending).write(to: pendingFile, options: .atomic)
    }

    func refresh() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isReachable else { return }
        WCSession.default.sendMessage(["refresh": true], replyHandler: { reply in
            let d = Self.unpack(reply)
            Task { @MainActor in
                if let d { self.apply(d) }
                // The phone just answered, so it's reachable: push anything it hasn't confirmed yet.
                self.phoneReachable = true
                self.resendQueued()
            }
        }, errorHandler: nil)
    }

    /// Re-sends everything the iPhone hasn't confirmed yet (it ignores anything it already saved).
    func resendQueued() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let s = WCSession.default
        let queued = Set(s.outstandingUserInfoTransfers.compactMap {
            ($0.userInfo[WatchChange.userInfoKey] as? Data).flatMap { try? JSONDecoder().decode(WatchChange.self, from: $0) }?.id
        })
        for c in pending where c.confirmed != true && (s.isReachable || !queued.contains(c.id)) { transfer(c) }
    }

    func clearCopy() {
        payload = nil
        try? FileManager.default.removeItem(at: calendarFile)
        refresh()
    }

    // MARK: Receiving the iPhone's copy

    private func apply(_ data: Data) {
        let p: WatchPayload
        do { p = try JSONDecoder().decode(WatchPayload.self, from: data) } catch {
            log.error("calendar copy could not be read: \(String(describing: error), privacy: .public)")
            return
        }
        log.info("calendar copy received: \(p.events.count) events, \(p.appliedChanges.count) applied changes")
        if let cur = payload, cur.generated > p.generated { return } // an older copy arrived late
        payload = p
        try? data.write(to: calendarFile, options: .atomic)
        let done = Set(p.appliedChanges)
        let before = pending.count
        pending.removeAll { done.contains($0.id) }
        if pending.count != before { savePending() }
    }

    /// Copies arrive compressed ("payloadZ") in application context or message replies, or uncompressed as a file.
    nonisolated static func unpack(_ dict: [String: Any]) -> Data? {
        if let z = dict["payloadZ"] as? Data { return try? (z as NSData).decompressed(using: .zlib) as Data }
        return dict["payload"] as? Data
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let ctx = session.receivedApplicationContext
        let reachable = session.isReachable
        Task { @MainActor in
            if let d = Self.unpack(ctx) { self.apply(d) }
            self.phoneReachable = reachable
            self.resendQueued()
            self.refresh()
        }
    }
    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let r = session.isReachable
        Task { @MainActor in self.phoneReachable = r; if r { self.resendQueued(); self.refresh() } }
    }
    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        log.info("file arrived: \(file.fileURL.lastPathComponent, privacy: .public)")
        guard let data = try? Data(contentsOf: file.fileURL) else { log.error("file unreadable"); return } // must be read before returning
        Task { @MainActor in self.apply(data) }
    }
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = Self.unpack(applicationContext) else { return }
        Task { @MainActor in self.apply(data) }
    }

    #if DEBUG
    static func demo() -> WatchPayload {
        let c = Calendar.current, t = c.startOfDay(for: Date())
        func at(_ d: Int, _ h: Int, _ m: Int = 0) -> Date { c.date(bySettingHour: h, minute: m, second: 0, of: c.date(byAdding: .day, value: d, to: t)!)! }
        let ev = [("Team stand-up", at(0, 9), at(0, 9, 15), "#F76B15", "Zoom"), ("Design review", at(0, 11), at(0, 12, 30), "#F76B15", "Room 4B"),
                  ("Gym", at(0, 18), at(0, 19), "#2F6FED", ""), ("Dentist", at(1, 15), at(1, 16), "#2F6FED", "Main St Dental")]
        return WatchPayload(events: ev.enumerated().map { i, e in
            WatchEvent(id: "\(i)", title: e.0, start: e.1, end: e.2, allDay: false, colorHex: e.3, location: e.4, calendarName: "Demo", ref: "s:\(i)") },
            calendars: [WatchCalendar(id: "s:demo", name: "Personal", colorHex: "#2F6FED", group: "On iPhone")])
    }
    #endif
}

enum WatchPage: String, CaseIterable, Identifiable { case agenda, day, month; var id: String { rawValue } }

/// Watch-only preferences. "Follow iPhone" values use what the phone sends.
@MainActor
final class WatchSettings: ObservableObject {
    static let shared = WatchSettings()
    enum TimeFormat: String, CaseIterable { case follow, h12, h24 }
    private let d = UserDefaults.standard

    @Published var startPage: WatchPage { didSet { d.set(startPage.rawValue, forKey: "w.startPage") } }
    @Published var accentHex: String { didSet { d.set(accentHex, forKey: "w.accent") } }
    @Published var timeFormat: TimeFormat { didSet { d.set(timeFormat.rawValue, forKey: "w.time") } }
    @Published var defaultDuration: Int { didSet { d.set(defaultDuration, forKey: "w.duration") } }
    @Published var defaultCalendarID: String { didSet { d.set(defaultCalendarID, forKey: "w.calendar") } }
    @Published var showEnded: Bool { didSet { d.set(showEnded, forKey: "w.showEnded") } }
    @Published var showLocation: Bool { didSet { d.set(showLocation, forKey: "w.showLocation") } }
    @Published var agendaDays: Int { didSet { d.set(agendaDays, forKey: "w.agendaDays") } }
    @Published var haptics: Bool { didSet { d.set(haptics, forKey: "w.haptics") } }
    @Published var hourHeight: Double { didSet { d.set(hourHeight, forKey: "w.hourHeight") } }

    private init() {
        startPage = WatchPage(rawValue: d.string(forKey: "w.startPage") ?? "") ?? .agenda
        accentHex = d.string(forKey: "w.accent") ?? ""
        timeFormat = TimeFormat(rawValue: d.string(forKey: "w.time") ?? "") ?? .follow
        defaultDuration = d.integer(forKey: "w.duration")
        defaultCalendarID = d.string(forKey: "w.calendar") ?? ""
        showEnded = d.bool(forKey: "w.showEnded")
        showLocation = d.object(forKey: "w.showLocation") as? Bool ?? true
        agendaDays = d.object(forKey: "w.agendaDays") as? Int ?? 14
        haptics = d.object(forKey: "w.haptics") as? Bool ?? true
        hourHeight = d.object(forKey: "w.hourHeight") as? Double ?? 44
    }
}
