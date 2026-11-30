import SwiftUI
import WatchConnectivity

@main
struct C8CalendarWatchApp: App {
    @StateObject private var model = WatchModel.shared
    var body: some Scene {
        WindowGroup { WatchRootView().environmentObject(model) }
    }
}

@MainActor
final class WatchModel: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = WatchModel()
    @Published var payload: WatchPayload?

    override init() {
        super.init()
        if let data = UserDefaults.standard.data(forKey: "payload"), let p = try? JSONDecoder().decode(WatchPayload.self, from: data) { payload = p }
        #if DEBUG
        if payload == nil && ProcessInfo.processInfo.arguments.contains("-demo") { payload = Self.demo() }
        #endif
        if WCSession.isSupported() { WCSession.default.delegate = self; WCSession.default.activate() }
    }

    var accent: Color { Color(hex: payload?.accentHex ?? "#2F6FED") }

    func refresh() {
        guard WCSession.default.activationState == .activated, WCSession.default.isReachable else { return }
        WCSession.default.sendMessage(["refresh": true], replyHandler: { reply in
            if let data = reply["payload"] as? Data { Task { @MainActor in self.apply(data) } }
        }, errorHandler: nil)
    }

    func apply(_ data: Data) {
        guard let p = try? JSONDecoder().decode(WatchPayload.self, from: data) else { return }
        payload = p
        UserDefaults.standard.set(data, forKey: "payload")
    }

    func time(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = (payload?.use24Hour ?? false) ? "HH:mm" : "h:mm a"
        return f.string(from: d)
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let ctx = session.receivedApplicationContext
        Task { @MainActor in
            if let data = ctx["payload"] as? Data { self.apply(data) }
            self.refresh()
        }
    }
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = applicationContext["payload"] as? Data else { return }
        Task { @MainActor in self.apply(data) }
    }

    #if DEBUG
    static func demo() -> WatchPayload {
        let c = Calendar.current, t = c.startOfDay(for: Date())
        func at(_ d: Int, _ h: Int, _ m: Int = 0) -> Date { c.date(bySettingHour: h, minute: m, second: 0, of: c.date(byAdding: .day, value: d, to: t)!)! }
        let ev = [("Team stand-up", at(0, 9), at(0, 9, 15), "#F76B15", "Zoom"), ("Design review", at(0, 11), at(0, 12, 30), "#F76B15", "Room 4B"),
                  ("Gym", at(0, 18), at(0, 19), "#2F6FED", ""), ("Dentist", at(1, 15), at(1, 16), "#2F6FED", "Main St Dental")]
        return WatchPayload(events: ev.enumerated().map { i, e in WatchEvent(id: "\(i)", title: e.0, start: e.1, end: e.2, allDay: false, colorHex: e.3, location: e.4, calendarName: "Demo") },
                            accentHex: "#2F6FED", use24Hour: false, generated: Date())
    }
    #endif
}

struct WatchRootView: View {
    @EnvironmentObject var model: WatchModel

    var body: some View {
        NavigationStack {
            Group {
                if let p = model.payload {
                    let upcoming = p.events.filter { $0.end > Date() }.sorted { $0.start < $1.start }
                    let days = Dictionary(grouping: upcoming) { Calendar.current.startOfDay(for: max($0.start, Calendar.current.startOfDay(for: Date()))) }
                    List {
                        if let next = upcoming.first(where: { !$0.allDay }) {
                            Section { NextUpCard(event: next) }
                        }
                        ForEach(days.keys.sorted(), id: \.self) { day in
                            Section(header: Text(dayTitle(day)).foregroundStyle(Calendar.current.isDateInToday(day) ? model.accent : .secondary)) {
                                ForEach(days[day]!) { e in NavigationLink { WatchEventDetail(event: e) } label: { WatchEventRow(event: e) } }
                            }
                        }
                        if upcoming.isEmpty { Text("Nothing in the next two weeks").foregroundStyle(.secondary) }
                    }
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "iphone.and.arrow.forward").font(.title2)
                        Text("Open C8 Calendar on your iPhone to send your events.").font(.footnote).multilineTextAlignment(.center)
                    }
                    .padding()
                }
            }
            .navigationTitle("Calendar")
            .tint(model.accent)
        }
        .onAppear { model.refresh() }
    }

    private func dayTitle(_ d: Date) -> String {
        if Calendar.current.isDateInToday(d) { return "Today" }
        if Calendar.current.isDateInTomorrow(d) { return "Tomorrow" }
        return d.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
}

struct NextUpCard: View {
    @EnvironmentObject var model: WatchModel
    let event: WatchEvent
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(event.start <= Date() ? "NOW" : "UP NEXT").font(.caption2.weight(.bold)).foregroundStyle(Color(hex: event.colorHex))
            Text(event.title).font(.headline).lineLimit(2)
            Text(event.start <= Date() ? "Until \(model.time(event.end))" : "\(model.time(event.start)) · \(event.start, style: .relative)")
                .font(.footnote).foregroundStyle(.secondary)
            if !event.location.isEmpty { Text(event.location).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
        }
        .listRowBackground(RoundedRectangle(cornerRadius: 12).fill(Color(hex: event.colorHex).opacity(0.25)))
    }
}

struct WatchEventRow: View {
    @EnvironmentObject var model: WatchModel
    let event: WatchEvent
    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(Color(hex: event.colorHex)).frame(width: 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title).font(.body).lineLimit(2)
                Text(event.allDay ? "All day" : "\(model.time(event.start)) – \(model.time(event.end))").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

struct WatchEventDetail: View {
    @EnvironmentObject var model: WatchModel
    let event: WatchEvent
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text(event.title).font(.headline)
                Text(event.start.formatted(.dateTime.weekday(.wide).month().day())).font(.footnote)
                Text(event.allDay ? "All day" : "\(model.time(event.start)) – \(model.time(event.end))").font(.footnote).foregroundStyle(.secondary)
                if !event.location.isEmpty { Label(event.location, systemImage: "mappin").font(.footnote) }
                Label(event.calendarName, systemImage: "circle.fill").font(.footnote).foregroundStyle(Color(hex: event.colorHex))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
