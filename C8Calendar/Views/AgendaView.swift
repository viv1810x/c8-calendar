import SwiftUI

struct AgendaView: View {
    @EnvironmentObject var store: CalendarStore
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var device: DeviceCalendars
    var onOpen: (Occurrence) -> Void

    var body: some View {
        let cal = store.calendar
        let start = cal.startOfDay(for: store.selectedDate)
        let end = cal.date(byAdding: .day, value: settings.agendaDays, to: start)!
        let occ = store.occurrences(in: DateInterval(start: start, end: end))
        let days = (0..<settings.agendaDays).map { cal.date(byAdding: .day, value: $0, to: start)! }
        let grouped = days.map { d in (d, occ.filter { $0.touches(d, cal: cal) }) }
            .filter { !settings.hideEmptyAgendaDays || !$0.1.isEmpty || cal.isDateInToday($0.0) }

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                if occ.isEmpty {
                    ContentUnavailableView("Nothing planned", systemImage: "calendar.badge.checkmark",
                                           description: Text("No events in the next \(settings.agendaDays) days."))
                        .padding(.top, 60)
                }
                ForEach(grouped, id: \.0) { day, list in
                    Section {
                        VStack(spacing: 8) {
                            if list.isEmpty { Text("No events").font(settings.font(14)).foregroundStyle(.tertiary).frame(maxWidth: .infinity, alignment: .leading) }
                            ForEach(list) { e in Button { onOpen(e) } label: { EventRow(event: e, day: day) }.buttonStyle(.plain) }
                        }
                        .padding(.horizontal, 16).padding(.bottom, 14)
                    } header: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(cal.component(.day, from: day))").font(settings.font(22, .bold))
                                .foregroundStyle(cal.isDateInToday(day) ? settings.accent : .primary)
                            Text(day.formatted(.dateTime.weekday(.wide))).font(settings.font(15, .semibold))
                            Text(day.formatted(.dateTime.month(.abbreviated).year())).font(settings.font(13)).foregroundStyle(.secondary)
                            Spacer()
                            if cal.isDateInToday(day) { Text("TODAY").font(.caption2.weight(.bold)).foregroundStyle(settings.accent) }
                        }
                        .padding(.horizontal, 16).padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.bar)
                    }
                }
            }
            .padding(.bottom, 90)
        }
        .refreshable { await store.syncAll(manual: true) }
    }
}
