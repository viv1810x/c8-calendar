import SwiftUI

struct RootView: View {
    @EnvironmentObject var store: CalendarStore
    @EnvironmentObject var settings: AppSettings
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var showSidebar = false
    @State private var showDatePicker = false
    @State private var showSettings = false
    @State private var editing: EditorRequest?
    @State private var detail: Occurrence?
    @State private var dragOffset: CGFloat = 0
    @State private var debugAdd: AccountKind?
    @State private var debugSpecial = false
    #if DEBUG
    static let forceWide = UserDefaults.standard.bool(forKey: "testWide")
    #else
    static let forceWide = false
    #endif

    var body: some View {
        GeometryReader { geo in
            let wide = hSize == .regular && (geo.size.width >= 1080 || Self.forceWide)
            let panel: DayPanel = wide ? .side : .bottom
            HStack(spacing: 0) {
                if hSize == .regular {
                    SidebarView(onSettings: { showSettings = true })
                        .frame(width: geo.size.width >= 900 ? 280 : 250)
                        .background(Color(.secondarySystemBackground))
                    Divider()
                }
                main
                if wide && settings.showsDayList(for: store.mode) {
                    Divider()
                    SideDayPanel(onOpen: { detail = $0 }, onNew: { editing = .new(start: $0) })
                        .frame(width: min(340, geo.size.width * 0.26))
                }
            }
            .environment(\.dayPanel, panel)
        }
        .tint(settings.accent)
        .preferredColorScheme(settings.theme.scheme)
        .sheet(isPresented: $showSidebar) {
            NavigationStack {
                SidebarView(onSettings: { showSidebar = false; showSettings = true })
                    .navigationTitle("Calendars").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showSidebar = false } } }
            }
            .presentationDetents([.medium, .large])
            .tint(settings.accent)
        }
        .sheet(isPresented: $showSettings) { SettingsView().tint(settings.accent).preferredColorScheme(settings.theme.scheme) }
        .sheet(item: $debugAdd) { k in AddAccountView(kind: k).tint(settings.accent) }
        .sheet(isPresented: $debugSpecial) { NavigationStack { SpecialCalendarsView() }.tint(settings.accent) }
        .onAppear {
            #if DEBUG
            if let k = UserDefaults.standard.string(forKey: "testAddAccount").flatMap(AccountKind.init(rawValue:)) { debugAdd = k }
            if UserDefaults.standard.bool(forKey: "testSpecialSettings") { debugSpecial = true }
            #endif
        }
        .sheet(item: $editing) { req in EventEditorView(request: req).tint(settings.accent).preferredColorScheme(settings.theme.scheme) }
        .sheet(item: $detail) { occ in
            EventDetailView(occurrence: occ, onEdit: {
                detail = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { editing = .edit(occ) }
            })
            .presentationDetents([.medium, .large])
            .tint(settings.accent)
            .preferredColorScheme(settings.theme.scheme)
        }
    }

    private var main: some View {
        VStack(spacing: 0) {
            header
            modePicker
            Divider()
            content
                .offset(x: dragOffset)
                .simultaneousGesture(settings.swipeToNavigate ? swipe : nil)
        }
        .overlay(alignment: .bottomTrailing) {
            if settings.showFloatingButton {
                Button { editing = .new(start: suggestedStart()) } label: {
                    Image(systemName: "plus").font(.title2.weight(.semibold)).foregroundStyle(.white)
                        .frame(width: 58, height: 58)
                        .background(Circle().fill(settings.accent))
                        .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
                }
                .padding(20)
                .accessibilityLabel("New event")
            }
        }
        .background(Color(.systemBackground))
    }

    private var header: some View {
        HStack(spacing: 12) {
            if hSize != .regular {
                Button { showSidebar = true } label: { Image(systemName: "line.3.horizontal").font(.title3) }
                    .accessibilityLabel("Calendars")
            }
            Button { showDatePicker.toggle() } label: {
                HStack(spacing: 4) {
                    Text(title).font(settings.font(22, .bold)).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.7)
                    Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showDatePicker) {
                DatePicker("Go to", selection: Binding(get: { store.selectedDate },
                                                       set: { store.selectedDate = store.calendar.startOfDay(for: $0); showDatePicker = false }),
                           displayedComponents: .date)
                    .datePickerStyle(.graphical).padding().frame(minWidth: 320)
                    .presentationCompactAdaptation(.popover)
                    .tint(settings.accent)
            }
            Spacer()
            if store.isSyncing { ProgressView().controlSize(.small) }
            if hSize == .regular {
                HStack(spacing: 14) {
                    Button { step(-1) } label: { Image(systemName: "chevron.left") }.keyboardShortcut(.leftArrow, modifiers: .command)
                    Button { step(1) } label: { Image(systemName: "chevron.right") }.keyboardShortcut(.rightArrow, modifiers: .command)
                }
                .font(.body.weight(.semibold))
            }
            Button { withAnimation(.snappy) { store.selectedDate = store.calendar.startOfDay(for: Date()) } } label: { TodayIcon() }
                .accessibilityLabel("Today")
                .keyboardShortcut("t", modifiers: .command)
            if !settings.showFloatingButton {
                Button { editing = .new(start: suggestedStart()) } label: { Image(systemName: "plus").font(.title3) }
                    .accessibilityLabel("New event")
            }
            if hSize != .regular {
                Button { showSettings = true } label: { Image(systemName: "gearshape").font(.title3) }.accessibilityLabel("Settings")
            }
        }
        .background {
            // Keyboard shortcuts (Mac, iPad with keyboard): ⌘N new event, ⌘1–4 switch views.
            Group {
                Button("") { editing = .new(start: suggestedStart()) }.keyboardShortcut("n", modifiers: .command)
                ForEach(Array(ViewMode.allCases.enumerated()), id: \.offset) { i, m in
                    Button("") { withAnimation(.snappy) { store.mode = m } }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                }
            }
            .hidden()
        }
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 6)
    }

    private var modePicker: some View {
        Picker("View", selection: $store.mode) {
            ForEach(ViewMode.allCases) { m in Text(m == .week && settings.weekDays != 7 ? "\(settings.weekDays) Days" : m.title).tag(m) }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    @ViewBuilder private var content: some View {
        switch store.mode {
        case .month: MonthView(onOpen: { detail = $0 }, onNew: { editing = .new(start: $0) })
        case .week: DayTimelineView(days: settings.weekDays, onOpen: { detail = $0 }, onNew: { editing = .new(start: $0) })
        case .day: DayTimelineView(days: 1, onOpen: { detail = $0 }, onNew: { editing = .new(start: $0) })
        case .agenda: AgendaView(onOpen: { detail = $0 })
        }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 30)
            .onChanged { v in
                guard abs(v.translation.width) > abs(v.translation.height) * 1.5 else { return }
                dragOffset = v.translation.width * 0.35
            }
            .onEnded { v in
                let w = v.translation.width
                if abs(w) > 80 && abs(w) > abs(v.translation.height) * 1.5 { step(w < 0 ? 1 : -1) }
                withAnimation(.snappy) { dragOffset = 0 }
            }
    }

    private func step(_ dir: Int) {
        let cal = store.calendar
        var d: Date
        switch store.mode {
        case .day: d = cal.date(byAdding: .day, value: dir, to: store.selectedDate)!
        case .week: d = cal.date(byAdding: .day, value: dir * (settings.weekDays == 7 || settings.weekDays == 5 ? 7 : settings.weekDays), to: store.selectedDate)!
        case .agenda: d = cal.date(byAdding: .day, value: dir * 7, to: store.selectedDate)!
        case .month:
            d = cal.date(byAdding: .month, value: dir, to: store.selectedDate)!
            d = cal.date(from: cal.dateComponents([.year, .month], from: d)) ?? d
        }
        withAnimation(.snappy) { store.selectedDate = d }
    }

    private var title: String {
        let f = DateFormatter()
        switch store.mode {
        case .day: f.setLocalizedDateFormatFromTemplate(hSize == .regular ? "EEEEMMMMdyyyy" : "EEEMMMd")
        default: f.setLocalizedDateFormatFromTemplate(hSize == .regular ? "MMMMyyyy" : "MMMyyyy")
        }
        return f.string(from: store.selectedDate)
    }

    private func suggestedStart() -> Date {
        let cal = store.calendar
        let now = Date()
        if cal.isDate(store.selectedDate, inSameDayAs: now) {
            return cal.date(bySettingHour: min(cal.component(.hour, from: now) + 1, 23), minute: 0, second: 0, of: now)!
        }
        return cal.date(bySettingHour: 9, minute: 0, second: 0, of: store.selectedDate)!
    }
}

/// The little calendar-page icon with today's day number.
struct TodayIcon: View {
    @EnvironmentObject var settings: AppSettings
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).stroke(settings.accent, lineWidth: 1.6).frame(width: 28, height: 26)
            Text("\(Calendar.current.component(.day, from: Date()))").font(.system(size: 13, weight: .bold)).foregroundStyle(settings.accent)
        }
    }
}

enum EditorRequest: Identifiable {
    case new(start: Date, allDay: Bool = false)
    case edit(Occurrence)
    var id: String {
        switch self {
        case .new(let s, let a): return "new-\(s.timeIntervalSince1970)-\(a)"
        case .edit(let o): return "edit-\(o.id)"
        }
    }
}
