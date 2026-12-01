import SwiftUI

struct DayTimelineView: View {
    @EnvironmentObject var store: CalendarStore
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var device: DeviceCalendars
    @Environment(\.dayPanel) private var dayPanel
    let days: Int
    var onOpen: (Occurrence) -> Void
    var onNew: (Date) -> Void

    @GestureState private var pinch: CGFloat = 1
    private var hourHeight: CGFloat { min(140, max(30, CGFloat(settings.hourHeight) * pinch)) }
    private let gutter: CGFloat = 50

    var body: some View {
        let cal = store.calendar
        let dates = visibleDays(cal)
        let range = DateInterval(start: dates.first!, end: cal.date(byAdding: .day, value: 1, to: dates.last!)!)
        let occ = store.occurrences(in: range)
        let allDay = occ.filter { $0.isMultiDay }
        let timed = occ.filter { !$0.isMultiDay }

        VStack(spacing: 0) {
            if days > 1 { dayHeader(dates, cal) }
            allDayStrip(dates, events: allDay, cal: cal)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    ZStack(alignment: .topLeading) {
                        hourGrid(dates, cal)
                        GeometryReader { geo in
                            let colW = (geo.size.width - gutter) / CGFloat(dates.count)
                            // Double-tap empty space to create an event at that half hour.
                            Color.clear.contentShape(Rectangle())
                                .frame(width: max(0, geo.size.width - gutter), height: hourHeight * 24)
                                .offset(x: gutter)
                                .onTapGesture(count: 2, coordinateSpace: .local) { p in
                                    let i = min(dates.count - 1, max(0, Int(p.x / colW)))
                                    let mins = Int(p.y / hourHeight * 60) / 30 * 30
                                    onNew(cal.date(byAdding: .minute, value: mins, to: dates[i])!)
                                }
                            ForEach(Array(dates.enumerated()), id: \.offset) { i, day in
                                let dayEvents = timed.filter { $0.touches(day, cal: cal) }
                                ForEach(layout(dayEvents, day: day, cal: cal), id: \.event.id) { slot in
                                    // Wide columns split side by side; narrow ones (phone week view) stagger so titles stay readable.
                                    let split = colW / CGFloat(slot.columns) >= 60
                                    let x = split ? CGFloat(slot.column) * colW / CGFloat(slot.columns) : CGFloat(slot.column) * 10
                                    let w = split ? colW / CGFloat(slot.columns) - 2 : colW - x - 2
                                    TimedEventBlock(event: slot.event, compact: days > 2, height: slot.height)
                                        .frame(width: max(w, 4), height: max(slot.height, 18))
                                        .overlay { if !split && slot.column > 0 { RoundedRectangle(cornerRadius: settings.corner).stroke(Color(.systemBackground), lineWidth: 1) } }
                                        .offset(x: gutter + CGFloat(i) * colW + x + 1, y: slot.y)
                                        .zIndex(Double(slot.column))
                                        .onTapGesture { onOpen(slot.event) }
                                }
                                if cal.isDateInToday(day) {
                                    nowLine(width: colW).offset(x: gutter + CGFloat(i) * colW, y: yFor(Date(), day: day, cal: cal))
                                }
                            }
                        }
                    }
                    .frame(height: hourHeight * 24)
                    .padding(.top, 10)
                    .padding(.bottom, 80)
                }
                .simultaneousGesture(MagnificationGesture().updating($pinch) { v, s, _ in s = v }
                    .onEnded { v in settings.hourHeight = Double(min(140, max(30, CGFloat(settings.hourHeight) * v))) })
                .onAppear { proxy.scrollTo(scrollHour(cal), anchor: .top) }
                .onChange(of: store.selectedDate) { _, _ in if !dayListOn { proxy.scrollTo(scrollHour(cal), anchor: .top) } }
            }
            if showDayList {
                Divider()
                // The chosen day's events, like under the month grid. Tap a day above to switch.
                SelectedDayList(day: store.selectedDate, events: occ.filter { $0.touches(store.selectedDate, cal: cal) }, onOpen: onOpen)
                    .frame(height: 230)
            }
        }
    }

    /// Week view picks a day for the day list (under the timeline, or the side panel on wide screens).
    private var dayListOn: Bool { days > 1 && settings.showDayListInWeek }
    private var showDayList: Bool { dayListOn && dayPanel == .bottom }

    private func hourGrid(_ dates: [Date], _ cal: Calendar) -> some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { h in
                HStack(alignment: .top, spacing: 4) {
                    Text(settings.hourLabel(h)).font(settings.font(10.5, .medium).monospacedDigit()).foregroundStyle(.secondary)
                        .frame(width: gutter - 6, alignment: .trailing).offset(y: -7)
                        .opacity(h == 0 ? 0 : 1)
                    VStack(spacing: 0) {
                        Divider()
                        Spacer()
                        if hourHeight > 70 { Divider().opacity(0.35); Spacer() }
                    }
                }
                .frame(height: hourHeight)
                .id(h)
            }
        }
        .background(alignment: .topLeading) {
            if settings.shadeWeekends && dates.count > 1 {
                GeometryReader { geo in
                    let colW = (geo.size.width - gutter) / CGFloat(dates.count)
                    ForEach(Array(dates.enumerated()), id: \.offset) { i, d in
                        if cal.isDateInWeekend(d) {
                            Rectangle().fill(Color(.secondarySystemBackground).opacity(0.6))
                                .frame(width: colW).offset(x: gutter + CGFloat(i) * colW)
                        }
                    }
                }
            }
        }
    }

    private func dayHeader(_ dates: [Date], _ cal: Calendar) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: gutter, height: 1)
            ForEach(dates, id: \.self) { d in
                let today = cal.isDateInToday(d)
                VStack(spacing: 2) {
                    Text(d.formatted(.dateTime.weekday(.abbreviated))).font(settings.font(11, .semibold)).foregroundStyle(.secondary)
                    Text("\(cal.component(.day, from: d))").font(settings.font(16, today ? .bold : .medium))
                        .foregroundStyle(today ? .white : .primary)
                        .frame(width: 28, height: 28).background(Circle().fill(today ? settings.accent : .clear))
                        .overlay {
                            if dayListOn && !today && cal.isDate(d, inSameDayAs: store.selectedDate) {
                                Circle().stroke(settings.accent, lineWidth: 2)
                            }
                        }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 2)
                .background(dayListOn && cal.isDate(d, inSameDayAs: store.selectedDate) ? settings.accent.opacity(0.10) : .clear,
                            in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
                // Double-tap opens the day; single tap picks it for the list below (or opens it if the list is off).
                .onTapGesture(count: 2) { store.selectedDate = d; withAnimation(.snappy) { store.mode = .day } }
                .onTapGesture {
                    if dayListOn { withAnimation(.snappy(duration: 0.2)) { store.selectedDate = d } }
                    else { store.selectedDate = d; withAnimation(.snappy) { store.mode = .day } }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func allDayStrip(_ dates: [Date], events: [Occurrence], cal: Calendar) -> some View {
        let perDay = dates.map { d in events.filter { $0.touches(d, cal: cal) } }
        let rows = min(perDay.map(\.count).max() ?? 0, 3)
        return Group {
            if rows > 0 {
                HStack(alignment: .top, spacing: 0) {
                    Text("all-day").font(.system(size: 10)).foregroundStyle(.secondary).frame(width: gutter - 4, alignment: .trailing).padding(.trailing, 4)
                    ForEach(Array(perDay.enumerated()), id: \.offset) { _, list in
                        VStack(spacing: 2) {
                            ForEach(list.prefix(3)) { e in EventChip(event: e, compact: days > 1).onTapGesture { onOpen(e) } }
                            if list.count > 3 { Text("+\(list.count - 3)").font(.system(size: 9)).foregroundStyle(.secondary) }
                        }
                        .frame(maxWidth: .infinity, alignment: .top).padding(.horizontal, 1)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func nowLine(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            Circle().fill(.red).frame(width: 8, height: 8).offset(x: -4)
            Rectangle().fill(.red).frame(height: 1.5)
        }
        .frame(width: width, height: 8).offset(y: -4)
        .allowsHitTesting(false)
    }

    // MARK: Layout

    struct Slot { var event: Occurrence; var y: CGFloat; var height: CGFloat; var column: Int; var columns: Int }

    /// Column packing: overlapping events share the width side by side.
    private func layout(_ events: [Occurrence], day: Date, cal: Calendar) -> [Slot] {
        let dayStart = cal.startOfDay(for: day)
        let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart)!
        let sorted = events.sorted { ($0.start, $1.end) < ($1.start, $0.end) }
        var slots: [Slot] = []
        var cluster: [Int] = []
        var columnsEnd: [Date] = []
        var clusterEnd = Date.distantPast

        func flush() {
            for i in cluster { slots[i].columns = max(1, columnsEnd.count) }
            cluster = []; columnsEnd = []
        }
        for e in sorted {
            let s = max(e.start, dayStart)
            let en = min(max(e.end, e.start.addingTimeInterval(15 * 60)), dayEnd)
            if s >= clusterEnd { flush() }
            let col: Int
            if let free = columnsEnd.firstIndex(where: { $0 <= s }) { col = free; columnsEnd[free] = en } else { col = columnsEnd.count; columnsEnd.append(en) }
            clusterEnd = max(clusterEnd, en)
            slots.append(Slot(event: e, y: yFor(s, day: day, cal: cal), height: CGFloat(en.timeIntervalSince(s) / 3600) * hourHeight - 1, column: col, columns: 1))
            cluster.append(slots.count - 1)
        }
        flush()
        return slots
    }

    private func yFor(_ date: Date, day: Date, cal: Calendar) -> CGFloat {
        CGFloat(date.timeIntervalSince(cal.startOfDay(for: day)) / 3600) * hourHeight
    }

    private func visibleDays(_ cal: Calendar) -> [Date] {
        if days == 1 { return [cal.startOfDay(for: store.selectedDate)] }
        let start: Date
        if days == 7 || days == 5 {
            var c = cal
            if days == 5 { c.firstWeekday = 2 } // work week starts Monday
            start = c.dateInterval(of: .weekOfYear, for: store.selectedDate)!.start
        } else {
            start = cal.startOfDay(for: store.selectedDate)
        }
        return (0..<days).map { cal.date(byAdding: .day, value: $0, to: start)! }
    }

    private func scrollHour(_ cal: Calendar) -> Int {
        cal.isDateInToday(store.selectedDate) ? max(0, cal.component(.hour, from: Date()) - 1) : settings.dayStartHour
    }
}

struct TimedEventBlock: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.colorScheme) private var scheme
    let event: Occurrence
    var compact = false
    var height: CGFloat = 40

    var body: some View {
        let filled = settings.eventStyle == .filled
        VStack(alignment: .leading, spacing: 1) {
            Text(event.displayTitle).font(settings.font(compact ? 9.5 : 12.5, .semibold))
                .lineLimit(compact ? max(1, Int(height / 13)) : 2)
            if !compact && height > 34 {
                Text(settings.time(event.start) + (event.location.isEmpty ? "" : " · \(event.location)"))
                    .font(settings.font(11)).lineLimit(1).opacity(0.8)
            }
        }
        .foregroundStyle(filled ? Color.white : (scheme == .dark ? Color.white : Color.black.opacity(0.8)))
        .padding(.horizontal, 6).padding(.vertical, 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            switch settings.eventStyle {
            case .filled: RoundedRectangle(cornerRadius: settings.corner).fill(event.color)
            case .outlined: RoundedRectangle(cornerRadius: settings.corner).fill(Color(.systemBackground)).overlay(RoundedRectangle(cornerRadius: settings.corner).strokeBorder(event.color, lineWidth: 1.2))
            case .tinted: RoundedRectangle(cornerRadius: settings.corner).fill(event.color.opacity(scheme == .dark ? 0.35 : 0.22))
            }
        }
        .overlay(alignment: .leading) {
            if settings.eventStyle == .tinted { Rectangle().fill(event.color).frame(width: 3) }
        }
        .clipShape(RoundedRectangle(cornerRadius: settings.corner))
        .contentShape(Rectangle())
    }
}
