import Foundation
#if canImport(WatchConnectivity)
import WatchConnectivity
#endif

/// Sends the next two weeks of events to the Apple Watch app.
@MainActor
final class WatchBridge: NSObject {
    static let shared = WatchBridge()
    private weak var store: CalendarStore?
    private var pending: Task<Void, Never>?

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
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let store else { return }
            self.send(store)
        }
        #endif
    }

    static func payload(from store: CalendarStore) -> WatchPayload {
        let start = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.date(byAdding: .day, value: 14, to: start)!
        let events = store.occurrences(in: DateInterval(start: start, end: end)).prefix(300).map {
            WatchEvent(id: $0.id, title: $0.displayTitle, start: $0.start, end: $0.end, allDay: $0.allDay,
                       colorHex: $0.colorHex, location: $0.location, calendarName: $0.calendarName)
        }
        let s = AppSettings.shared
        return WatchPayload(events: Array(events), accentHex: s.accentHex, use24Hour: s.use24Hour, generated: Date())
    }

    private func send(_ store: CalendarStore) {
        #if canImport(WatchConnectivity) && !targetEnvironment(macCatalyst)
        let s = WCSession.default
        guard s.activationState == .activated, s.isPaired, s.isWatchAppInstalled,
              let data = try? JSONEncoder().encode(Self.payload(from: store)) else { return }
        try? s.updateApplicationContext(["payload": data])
        #endif
    }
}

#if canImport(WatchConnectivity) && !targetEnvironment(macCatalyst)
extension WatchBridge: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in if let store = self.store { self.push(from: store) } }
    }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    /// The watch asks for fresh data when it opens.
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        Task { @MainActor in
            guard let store = self.store, let data = try? JSONEncoder().encode(Self.payload(from: store)) else { replyHandler([:]); return }
            replyHandler(["payload": data])
        }
    }
}
#endif
