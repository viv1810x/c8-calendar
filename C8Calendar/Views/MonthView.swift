import SwiftUI

struct MonthView: View {
    @EnvironmentObject var store: CalendarStore
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var device: DeviceCalendars
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.dayPanel) private var dayPanel
    var onOpen: (Occurrence) -> Void
    var onNew: (Date) -> Void

    var body: some View {
        let cal = store.calendar
        let weeks = monthWeeks(cal)
        let range = DateInterval(start: weeks.first!.first!, end: cal.date(byAdding: .day, value: 1, to: weeks.last!.last!)!)
        let occ = store.occurrences(in: range)
        let compact = hSize != .regular
        let showList = dayPanel == .bottom && settings.showDayListInMonth

        VStack(spacing: 0) {
            weekdayHeader(cal)
            GeometryReader { geo in
                let rowH = geo.size.height / CGFloat(weeks.count)
                VStack(spacing: 0) {
                    ForEach(weeks, id: \.first) { week in
                        HStack(spacing: 0) {
                            if settings.showWeekNumbers {
                                Text("\(cal.component(.weekOfYear, from: week[0]))")
                                    .font(.caption2.monospacedDigit()).foregroundStyle(.tertiary).frame(width: 22)
                                    .frame(maxHeight: .infinity, alignment: .top).padding(.top, 6)
                            }
                            ForEach(week, id: \.self) { day in
                                DayCell(day: day, events: occ.filter { $0.touches(day, cal: cal) && !$0.isDailySunTime }, height: rowH,
                                        compact: compact, inMonth: cal.isDate(day, equalTo: store.selectedDate, toGranularity: .month),
                                        selected: cal.isDate(day, inSameDayAs: store.selectedDate),
                                        weekend: cal.isDateInWeekend(day))
                                    .contentShape(Rectangle())
                                    .onTapGesture(count: 2) {
                                        store.selectedDate = day
                                        withAnimation(.snappy) { store.mode = .day }
                                    }
                                    .onTapGesture { withAnimation(.snappy(duration: 0.2)) { store.selectedDate = day } }
                                    .contextMenu {
                                        Button { onNew(cal.date(bySettingHour: 9, minute: 0, second: 0, of: day)!) } label: { Label("New Event", systemImage: "plus") }
                                        Button { store.selectedDate = day; store.mode = .day } label: { Label("Open Day", systemImage: "calendar.day.timeline.left") }
                                    }
                            }
                        }
                        .frame(height: rowH)
                        Divider().opacity(0.5)
                    }
                }
            }
            .frame(maxHeight: showList ? 380 : .infinity)
            if showList {
                Divider()
                SelectedDayList(day: store.selectedDate, events: occ.filter { $0.touches(store.selectedDate, cal: cal) }, onOpen: onOpen)
            }
        }
    }

    private func weekdayHeader(_ cal: Calendar) -> some View {
        let order = (0..<7).map { (cal.firstWeekday - 1 + $0) % 7 }
        return HStack(spacing: 0) {
            if settings.showWeekNumbers { Color.clear.frame(width: 22, height: 1) }
            ForEach(order, id: \.self) { i in
                Text(hSize == .regular ? cal.shortStandaloneWeekdaySymbols[i].uppercased() : cal.veryShortStandaloneWeekdaySymbols[i])
                    .font(settings.font(11, .semibold))
                    .foregroundStyle(i == 0 || i == 6 ? .secondary : .primary)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 6)
    }

    private func monthWeeks(_ cal: Calendar) -> [[Date]] {
        let monthStart = cal.date(from: cal.dateComponents([.year, .month], from: store.selectedDate))!
        let weekday = cal.component(.weekday, from: monthStart)
        let lead = (weekday - cal.firstWeekday + 7) % 7
        let gridStart = cal.date(byAdding: .day, value: -lead, to: monthStart)!
        let days = cal.range(of: .day, in: .month, for: monthStart)!.count
        let weeks = Int(ceil(Double(lead + days) / 7.0))
        return (0..<weeks).map { w in (0..<7).map { cal.date(byAdding: .day, value: w * 7 + $0, to: gridStart)! } }
    }
}

private struct DayCell: View {
    @EnvironmentObject var settings: AppSettings
    let day: Date
    let events: [Occurrence]
    let height: CGFloat
    let compact: Bool
    let inMonth: Bool
    let selected: Bool
    let weekend: Bool

    var body: some View {
        let isToday = Calendar.current.isDateInToday(day)
        let chipH = (compact ? 15 : 18) * settings.textSize.scale
        let maxChips = max(0, Int((height - 28) / chipH))
        VStack(alignment: .leading, spacing: 2) {
            Text("\(Calendar.current.component(.day, from: day))")
                .font(settings.font(compact ? 13 : 14, isToday ? .bold : .medium))
                .foregroundStyle(isToday ? .white : (inMonth ? .primary : .secondary))
                .frame(width: 24, height: 24)
                .background(Circle().fill(isToday ? settings.accent : .clear))
                .frame(maxWidth: compact ? .infinity : nil, alignment: compact ? .center : .leading)
                .padding(.top, 2)
            // With room for one line only, show the first event and put "+N" beside the day number.
            let tight = maxChips == 1 && events.count > 1
            let shown = tight ? 1 : (events.count > maxChips ? max(0, maxChips - 1) : maxChips)
            ForEach(events.prefix(shown)) { e in EventChip(event: e, compact: compact, showTime: settings.showEventTimesInMonth) }
            if events.count > maxChips && maxChips > 1 {
                Text("+\(events.count - shown)").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 3)
            } else if maxChips == 0 && !events.isEmpty {
                HStack(spacing: 2) { ForEach(events.prefix(4)) { Circle().fill($0.color).frame(width: 5, height: 5) } }.frame(maxWidth: .infinity)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .topTrailing) {
            if maxChips == 1 && events.count > 1 {
                Text("+\(events.count - 1)").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary).padding(.top, 4).padding(.trailing, 3)
            }
        }
        .background(background)
        .overlay(alignment: .leading) { Rectangle().fill(Color(.separator).opacity(0.35)).frame(width: 0.5) }
        .accessibilityElement(children: .combine)
    }

    private var background: Color {
        if selected { return settings.accent.opacity(0.12) }
        if !inMonth { return Color(.secondarySystemBackground).opacity(0.6) }
        if weekend && settings.shadeWeekends { return Color(.secondarySystemBackground).opacity(0.45) }
        return .clear
    }
}

struct EventChip: View {
    @EnvironmentObject var settings: AppSettings
    let event: Occurrence
    var compact = false
    var showTime = false

    var body: some View {
        let r = min(settings.corner, 6)
        let filled = event.isMultiDay || settings.eventStyle == .filled
        HStack(spacing: 2) {
            if !filled && settings.eventStyle == .tinted { RoundedRectangle(cornerRadius: 1).fill(event.color).frame(width: 3) }
            if showTime && !event.allDay && !compact { Text(settings.time(event.start)).foregroundStyle(filled ? .white.opacity(0.85) : .secondary) }
            Text(event.displayTitle).foregroundStyle(filled ? .white : .primary)
        }
        .padding(.horizontal, filled ? 3 : 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            switch (filled, settings.eventStyle) {
            case (true, _): RoundedRectangle(cornerRadius: r).fill(event.color)
            case (false, .outlined): RoundedRectangle(cornerRadius: r).strokeBorder(event.color, lineWidth: 1)
            default: RoundedRectangle(cornerRadius: r).fill(event.color.opacity(0.16))
            }
        }
        .font(settings.font(compact ? 10 : 11.5, .medium))
        .lineLimit(1)
        .frame(height: (compact ? 13 : 16) * settings.textSize.scale)
    }
}

struct SelectedDayList: View {
    @EnvironmentObject var settings: AppSettings
    let day: Date
    let events: [Occurrence]
    var onOpen: (Occurrence) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                Text(day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                    .font(settings.font(15, .semibold)).foregroundStyle(.secondary)
                    .padding(.top, 10)
                if events.isEmpty {
                    Text("No events").font(settings.font(15)).foregroundStyle(.tertiary).padding(.vertical, 8)
                }
                ForEach(events) { e in
                    Button { onOpen(e) } label: { EventRow(event: e, day: day) }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 90)
        }
    }
}

struct EventRow: View {
    @EnvironmentObject var settings: AppSettings
    let event: Occurrence
    var day: Date?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 2).fill(event.color).frame(width: 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.displayTitle).font(settings.font(16, .medium)).foregroundStyle(.primary).lineLimit(2)
                // Time and place on one line when they fit, otherwise stacked (narrow side panel, big text).
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        Text(timeText).monospacedDigit().fixedSize()
                        if !event.location.isEmpty { Text("·"); Text(event.location).lineLimit(1).fixedSize() }
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(timeText).monospacedDigit().lineLimit(1)
                        if !event.location.isEmpty { Text(event.location).lineLimit(1) }
                    }
                }
                .font(settings.font(13)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if event.isRecurring { Image(systemName: "repeat").font(.caption2).foregroundStyle(.tertiary) }
        }
        .padding(10)
        .background {
            if settings.eventStyle == .outlined {
                RoundedRectangle(cornerRadius: settings.corner * 2).strokeBorder(event.color.opacity(0.5), lineWidth: 1)
            } else {
                RoundedRectangle(cornerRadius: settings.corner * 2).fill(event.color.opacity(settings.eventStyle == .filled ? 0.2 : 0.09))
            }
        }
        .contentShape(Rectangle())
    }

    private var timeText: String {
        if event.allDay { return "All day" }
        if let day, !Calendar.current.isDate(event.start, inSameDayAs: day) {
            return Calendar.current.isDate(event.end, inSameDayAs: day) ? "Until \(settings.time(event.end))" : "All day"
        }
        if event.end == event.start { return settings.time(event.start) } // a moment, like sunrise
        return "\(settings.time(event.start)) – \(settings.time(event.end))"
    }
}
