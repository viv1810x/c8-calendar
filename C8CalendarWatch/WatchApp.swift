import SwiftUI

@main
struct C8CalendarWatchApp: App {
    @StateObject private var model = WatchModel.shared
    @StateObject private var settings = WatchSettings.shared
    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environmentObject(model)
                .environmentObject(settings)
        }
    }
}

struct WatchRootView: View {
    @EnvironmentObject var model: WatchModel
    @EnvironmentObject var settings: WatchSettings
    @State private var showAdd = false
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            TabView(selection: $model.page) {
                AgendaPage().tag(WatchPage.agenda)
                DayPage().tag(WatchPage.day)
                MonthPage().tag(WatchPage.month)
            }
            .tabViewStyle(.verticalPage)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape.fill").foregroundStyle(.white) }.accessibilityLabel("Settings")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAdd = true } label: { Image(systemName: "plus").fontWeight(.bold).foregroundStyle(.white) }
                        .accessibilityLabel("New event")
                }
            }
            .navigationDestination(for: WatchEvent.self) { WatchEventDetail(event: $0) }
            .sheet(isPresented: $showAdd) { WatchAddView() }
            .sheet(isPresented: $showSettings) { WatchSettingsView() }
        }
        .tint(model.accent)
        .onAppear {
            model.refresh()
            #if DEBUG
            let d = UserDefaults.standard
            if let p = d.string(forKey: "watchPage").flatMap(WatchPage.init(rawValue:)) { model.page = p }
            if d.string(forKey: "watchPage") == "add" { showAdd = true }
            if d.string(forKey: "watchPage") == "settings" { showSettings = true }
            if let t = d.string(forKey: "debugAddTitle") {
                let s = Calendar.current.date(bySettingHour: 16, minute: 0, second: 0, of: Date())!
                model.add(title: t, start: s, end: s.addingTimeInterval(3600), allDay: false, calendarID: model.defaultCalendarID, location: "")
            }
            #endif
        }
    }
}

// MARK: - Agenda

struct AgendaPage: View {
    @EnvironmentObject var model: WatchModel
    @EnvironmentObject var settings: WatchSettings

    var body: some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let days = (0..<settings.agendaDays).map { cal.date(byAdding: .day, value: $0, to: today)! }
        let all = model.events
        let upcoming = all.filter { settings.showEnded || $0.end > Date() || $0.allDay }

        List {
            if model.payload == nil {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Image(systemName: "iphone.and.arrow.forward").font(.title3).foregroundStyle(model.accent)
                        Text("Open C8 Calendar on your iPhone once to copy your calendar here.").font(.footnote)
                        Text("You can already add events. They're sent when your iPhone is nearby.").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            if model.pendingCount > 0 { PendingBanner() }
            if let next = upcoming.first(where: { !$0.allDay && $0.end > Date() }) {
                Section { NavigationLink(value: next) { NextUpCard(event: next) } }
                    .listRowBackground(RoundedRectangle(cornerRadius: 14).fill(Color(hex: next.colorHex).opacity(0.28)))
            }
            ForEach(days, id: \.self) { day in
                let list = upcoming.filter { $0.touches(day) }
                if !list.isEmpty || cal.isDateInToday(day) {
                    Section {
                        if list.isEmpty { Text("Nothing else today").font(.footnote).foregroundStyle(.secondary) }
                        ForEach(list) { e in NavigationLink(value: e) { WatchEventRow(event: e, day: day) } }
                    } header: {
                        Text(dayTitle(day)).font(.footnote.weight(.semibold))
                            .foregroundStyle(cal.isDateInToday(day) ? model.accent : .secondary)
                    }
                }
            }
            Section {
                Button("Show more days") { settings.agendaDays = min(settings.agendaDays + 14, 365) }.font(.footnote)
            }
        }
        .navigationTitle("Agenda")
    }

    private func dayTitle(_ d: Date) -> String {
        if Calendar.current.isDateInToday(d) { return "Today" }
        if Calendar.current.isDateInTomorrow(d) { return "Tomorrow" }
        return d.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
}

struct PendingBanner: View {
    @EnvironmentObject var model: WatchModel
    var body: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(model.pendingCount) waiting for iPhone").font(.footnote.weight(.semibold))
                    Text(model.phoneReachable ? "Sending now…" : "Saved on this watch. Sent when your iPhone is nearby.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            } icon: { Image(systemName: model.phoneReachable ? "arrow.triangle.2.circlepath" : "clock.arrow.circlepath").foregroundStyle(.orange) }
        }
    }
}

struct NextUpCard: View {
    @EnvironmentObject var model: WatchModel
    let event: WatchEvent
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(event.start <= Date() ? "NOW" : "UP NEXT").font(.caption2.weight(.bold)).foregroundStyle(Color(hex: event.colorHex))
            Text(event.title).font(.headline).lineLimit(2)
            Group {
                if event.start <= Date() { Text("Until \(model.time(event.end))") }
                else if Calendar.current.isDateInToday(event.start) { Text("\(model.time(event.start)) · ") + Text(event.start, style: .relative) }
                else { Text(event.start.formatted(.dateTime.weekday(.abbreviated)) + " " + model.time(event.start)) }
            }
            .font(.footnote).foregroundStyle(.secondary)
            if !event.location.isEmpty { Label(event.location, systemImage: "mappin").font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
        }
    }
}

struct WatchEventRow: View {
    @EnvironmentObject var model: WatchModel
    @EnvironmentObject var settings: WatchSettings
    let event: WatchEvent
    var day: Date?

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(Color(hex: event.colorHex)).frame(width: 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title).font(.body.weight(.medium)).lineLimit(2)
                Text(timeText).font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                if settings.showLocation && !event.location.isEmpty {
                    Text(event.location).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if event.pending { Image(systemName: "clock.arrow.circlepath").font(.caption2).foregroundStyle(.orange) }
            else if event.isRecurring { Image(systemName: "repeat").font(.caption2).foregroundStyle(.secondary) }
        }
        .opacity(event.end < Date() && !event.allDay ? 0.55 : 1)
    }

    private var timeText: String {
        if event.allDay { return "All day" }
        if let day, !Calendar.current.isDate(event.start, inSameDayAs: day) {
            return Calendar.current.isDate(event.end, inSameDayAs: day) ? "Until \(model.time(event.end))" : "All day"
        }
        return model.timeRange(event)
    }
}

// MARK: - Day timeline

struct DayPage: View {
    @EnvironmentObject var model: WatchModel
    @EnvironmentObject var settings: WatchSettings

    var body: some View {
        let cal = Calendar.current
        let day = model.selectedDay
        let list = model.events(on: day)
        let allDay = list.filter(\.isMultiDay)
        let timed = list.filter { !$0.isMultiDay }
        let hourH = CGFloat(settings.hourHeight)

        VStack(spacing: 2) {
        PagerRow(title: title(day), onPrev: { shift(-1) }, onToday: { model.selectedDay = cal.startOfDay(for: Date()) }, onNext: { shift(1) })
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(allDay) { e in
                        NavigationLink(value: e) {
                            Text(e.title).font(.caption2.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                                .padding(.horizontal, 6).padding(.vertical, 3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 5).fill(Color(hex: e.colorHex)))
                        }.buttonStyle(.plain)
                    }
                    ZStack(alignment: .topLeading) {
                        VStack(spacing: 0) {
                            ForEach(0..<24, id: \.self) { h in
                                HStack(alignment: .top, spacing: 3) {
                                    Text(hourLabel(h)).font(.system(size: 9).monospacedDigit()).foregroundStyle(.secondary)
                                        .frame(width: 26, alignment: .trailing).offset(y: -5).opacity(h == 0 ? 0 : 1)
                                    Rectangle().fill(.secondary.opacity(0.3)).frame(height: 0.5).frame(maxWidth: .infinity)
                                }
                                .frame(height: hourH, alignment: .top).id(h)
                            }
                        }
                        GeometryReader { geo in
                            let w = geo.size.width - 30
                            ForEach(layout(timed, day: day, hourH: hourH), id: \.event.id) { slot in
                                NavigationLink(value: slot.event) {
                                    WatchBlock(event: slot.event, height: slot.height)
                                }
                                .buttonStyle(.plain)
                                .frame(width: max(w / CGFloat(slot.columns) - 2, 16), height: max(slot.height, 16))
                                .offset(x: 30 + CGFloat(slot.column) * w / CGFloat(slot.columns), y: slot.y)
                            }
                            if cal.isDateInToday(day) {
                                let y = CGFloat(Date().timeIntervalSince(cal.startOfDay(for: day)) / 3600) * hourH
                                HStack(spacing: 0) { Circle().fill(.red).frame(width: 6, height: 6); Rectangle().fill(.red).frame(height: 1.2) }
                                    .frame(width: w + 3).offset(x: 27, y: y - 3).allowsHitTesting(false)
                            }
                        }
                    }
                    .frame(height: hourH * 24)
                    .padding(.top, 6)
                }
            }
            .onAppear { proxy.scrollTo(cal.isDateInToday(day) ? max(0, cal.component(.hour, from: Date()) - 1) : 8, anchor: .top) }
            .onChange(of: model.selectedDay) { _, _ in proxy.scrollTo(8, anchor: .top) }
        }
        }
        .navigationTitle("Day")
    }

    private func shift(_ n: Int) {
        withAnimation { model.selectedDay = Calendar.current.date(byAdding: .day, value: n, to: model.selectedDay)! }
    }
    private func title(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? "Today" : d.formatted(.dateTime.weekday(.abbreviated).day())
    }
    private func hourLabel(_ h: Int) -> String {
        if model.use24Hour { return String(format: "%02d", h) }
        return "\(h % 12 == 0 ? 12 : h % 12)\(h < 12 ? "a" : "p")"
    }

    struct Slot { var event: WatchEvent; var y: CGFloat; var height: CGFloat; var column: Int; var columns: Int }

    /// Overlapping events share the width side by side (same packing as the iPhone).
    private func layout(_ events: [WatchEvent], day: Date, hourH: CGFloat) -> [Slot] {
        let s0 = Calendar.current.startOfDay(for: day), e0 = Calendar.current.date(byAdding: .day, value: 1, to: s0)!
        var slots: [Slot] = [], cluster: [Int] = [], colEnds: [Date] = []
        var clusterEnd = Date.distantPast
        func flush() { for i in cluster { slots[i].columns = max(1, colEnds.count) }; cluster = []; colEnds = [] }
        for e in events.sorted(by: { $0.start < $1.start }) {
            let s = max(e.start, s0), en = min(max(e.end, e.start.addingTimeInterval(900)), e0)
            if s >= clusterEnd { flush() }
            let col: Int
            if let free = colEnds.firstIndex(where: { $0 <= s }) { col = free; colEnds[free] = en } else { col = colEnds.count; colEnds.append(en) }
            clusterEnd = max(clusterEnd, en)
            slots.append(Slot(event: e, y: CGFloat(s.timeIntervalSince(s0) / 3600) * hourH,
                              height: CGFloat(en.timeIntervalSince(s) / 3600) * hourH - 1, column: col, columns: 1))
            cluster.append(slots.count - 1)
        }
        flush()
        return slots
    }
}

struct WatchBlock: View {
    let event: WatchEvent
    var height: CGFloat
    var body: some View {
        HStack(spacing: 0) {
            Rectangle().fill(Color(hex: event.colorHex)).frame(width: 3)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 2) {
                    if event.pending { Image(systemName: "clock.arrow.circlepath").font(.system(size: 8)) }
                    Text(event.title).font(.system(size: 11, weight: .semibold)).lineLimit(height > 30 ? 2 : 1)
                }
                if height > 34 && !event.location.isEmpty { Text(event.location).font(.system(size: 9)).opacity(0.8).lineLimit(1) }
            }
            .padding(.horizontal, 4).padding(.vertical, 2)
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(hex: event.colorHex).opacity(0.35))
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(.black.opacity(0.5), lineWidth: 0.5))
    }
}

/// "‹  Mon 30  ›" row; tapping the title jumps back to today.
struct PagerRow: View {
    @EnvironmentObject var model: WatchModel
    let title: String
    var onPrev: () -> Void
    var onToday: () -> Void
    var onNext: () -> Void
    var body: some View {
        HStack {
            Button(action: onPrev) { Image(systemName: "chevron.left").font(.footnote.weight(.bold)).frame(width: 28, height: 24) }
                .accessibilityLabel("Previous")
            Spacer(minLength: 0)
            Button(action: onToday) { Text(title).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8) }
                .accessibilityHint("Go to today")
            Spacer(minLength: 0)
            Button(action: onNext) { Image(systemName: "chevron.right").font(.footnote.weight(.bold)).frame(width: 28, height: 24) }
                .accessibilityLabel("Next")
        }
        .buttonStyle(.plain)
        .foregroundStyle(model.accent)
        .padding(.horizontal, 4)
    }
}

// MARK: - Month

struct MonthPage: View {
    @EnvironmentObject var model: WatchModel
    @State private var month = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: Date()))!

    var body: some View {
        let cal = model.calendar
        let weeks = grid(cal)
        let all = model.events
        let order = (0..<7).map { (cal.firstWeekday - 1 + $0) % 7 }
        VStack(spacing: 2) {
            PagerRow(title: month.formatted(.dateTime.month(.wide).year()),
                     onPrev: { month = cal.date(byAdding: .month, value: -1, to: month)! },
                     onToday: { month = cal.date(from: cal.dateComponents([.year, .month], from: Date()))! },
                     onNext: { month = cal.date(byAdding: .month, value: 1, to: month)! })
            HStack(spacing: 0) {
                ForEach(order, id: \.self) { i in
                    Text(cal.veryShortStandaloneWeekdaySymbols[i]).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }
            ForEach(weeks, id: \.first) { week in
                HStack(spacing: 0) {
                    ForEach(week, id: \.self) { d in
                        let inMonth = cal.isDate(d, equalTo: month, toGranularity: .month)
                        let today = cal.isDateInToday(d)
                        let dots = all.filter { $0.touches(d) }.prefix(3)
                        Button {
                            model.selectedDay = cal.startOfDay(for: d)
                            withAnimation { model.page = .day }
                        } label: {
                            VStack(spacing: 1) {
                                Text("\(cal.component(.day, from: d))").font(.system(size: 12, weight: today ? .bold : .regular))
                                    .foregroundStyle(today ? .white : (inMonth ? .primary : .secondary))
                                    .frame(width: 20, height: 18)
                                    .background(Circle().fill(today ? model.accent : .clear))
                                HStack(spacing: 1) { ForEach(Array(dots.enumerated()), id: \.offset) { Circle().fill(Color(hex: $0.element.colorHex)).frame(width: 3, height: 3) } }
                                    .frame(height: 3)
                            }
                            .frame(maxWidth: .infinity)
                            .opacity(inMonth ? 1 : 0.45)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 2)
        .navigationTitle("Month")
    }

    private func grid(_ cal: Calendar) -> [[Date]] {
        let lead = (cal.component(.weekday, from: month) - cal.firstWeekday + 7) % 7
        let start = cal.date(byAdding: .day, value: -lead, to: month)!
        let days = cal.range(of: .day, in: .month, for: month)!.count
        let weeks = Int(ceil(Double(lead + days) / 7))
        return (0..<weeks).map { w in (0..<7).map { cal.date(byAdding: .day, value: w * 7 + $0, to: start)! } }
    }
}

// MARK: - Detail

struct WatchEventDetail: View {
    @EnvironmentObject var model: WatchModel
    @Environment(\.dismiss) private var dismiss
    let event: WatchEvent
    @State private var confirm = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(Color(hex: event.colorHex)).frame(width: 4)
                    Text(event.title).font(.headline)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.start.formatted(.dateTime.weekday(.wide).month().day())).font(.footnote)
                    Text(model.timeRange(event)).font(.footnote).foregroundStyle(.secondary)
                    if event.isRecurring { Label("Repeats", systemImage: "repeat").font(.caption2).foregroundStyle(.secondary) }
                }
                if !event.location.isEmpty { Label(event.location, systemImage: "mappin.and.ellipse").font(.footnote) }
                Label(event.calendarName, systemImage: "circle.fill").font(.footnote).foregroundStyle(Color(hex: event.colorHex))
                if !event.notes.isEmpty { Text(event.notes).font(.caption2).foregroundStyle(.secondary) }
                if event.pending {
                    Label("Saved on watch. Sent to iPhone when nearby.", systemImage: "clock.arrow.circlepath").font(.caption2).foregroundStyle(.orange)
                }
                if event.canDelete {
                    Button(role: .destructive) { confirm = true } label: { Label("Delete", systemImage: "trash") }.padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .confirmationDialog("Delete \(event.title)?", isPresented: $confirm, titleVisibility: .visible) {
            if event.isRecurring {
                Button("This Event Only", role: .destructive) { model.delete(event, wholeSeries: false); dismiss() }
                Button("All Events", role: .destructive) { model.delete(event, wholeSeries: true); dismiss() }
            } else {
                Button("Delete", role: .destructive) { model.delete(event, wholeSeries: true); dismiss() }
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}
