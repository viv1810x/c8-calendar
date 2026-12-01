import SwiftUI

/// Where the selected day's event list goes next to Month and Week:
/// underneath on narrow screens (iPhone, iPad portrait, folded iPhone Duo), beside on wide ones (iPad landscape, Mac, unfolded Duo).
enum DayPanel { case bottom, side }

private struct DayPanelKey: EnvironmentKey { static let defaultValue = DayPanel.bottom }

extension EnvironmentValues {
    var dayPanel: DayPanel {
        get { self[DayPanelKey.self] }
        set { self[DayPanelKey.self] = newValue }
    }
}

extension AppSettings {
    func showsDayList(for mode: ViewMode) -> Bool {
        switch mode {
        case .month: return showDayListInMonth
        case .week: return showDayListInWeek
        default: return false
        }
    }
}

/// The right-hand column on wide screens.
struct SideDayPanel: View {
    @EnvironmentObject var store: CalendarStore
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var device: DeviceCalendars
    var onOpen: (Occurrence) -> Void
    var onNew: (Date) -> Void

    var body: some View {
        let day = store.selectedDate
        let events = store.occurrences(on: day)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(day.formatted(.dateTime.weekday(.wide))).font(settings.font(13, .semibold)).foregroundStyle(.secondary)
                    Text(day.formatted(.dateTime.month(.wide).day())).font(settings.font(22, .bold))
                }
                Spacer()
                Button { onNew(store.calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day)!) } label: {
                    Image(systemName: "plus.circle.fill").font(.title2)
                }
                .accessibilityLabel("New event on this day")
            }
            .padding(.horizontal, 16).padding(.top, 14)
            Text(events.isEmpty ? "No events" : "\(events.count) event\(events.count == 1 ? "" : "s")")
                .font(settings.font(13)).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.top, 2)
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(events) { e in
                        Button { onOpen(e) } label: { EventRow(event: e, day: day) }.buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(.secondarySystemBackground).opacity(0.5))
    }
}
