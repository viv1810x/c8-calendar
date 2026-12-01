import SwiftUI

/// Every user preference in one place. Views observe it, so changes apply instantly everywhere.
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private let d = UserDefaults.standard

    enum Theme: String, CaseIterable, Identifiable { case system, light, dark; var id: String { rawValue }
        var scheme: ColorScheme? { self == .light ? .light : self == .dark ? .dark : nil } }
    enum EventStyle: String, CaseIterable, Identifiable { case tinted, filled, outlined; var id: String { rawValue } }
    enum TextSize: String, CaseIterable, Identifiable { case small, medium, large, extraLarge
        var id: String { rawValue }
        var scale: CGFloat { switch self { case .small: 0.9; case .medium: 1; case .large: 1.12; case .extraLarge: 1.25 } }
        var title: String { self == .extraLarge ? "Extra Large" : rawValue.capitalized } }

    static let accents: [(String, String)] = [("Blue", "#2F6FED"), ("Indigo", "#5B5BD6"), ("Purple", "#8E4EC6"), ("Pink", "#E93D82"),
                                              ("Red", "#E5484D"), ("Orange", "#F76B15"), ("Amber", "#E2A100"), ("Green", "#30A46C"),
                                              ("Teal", "#12A594"), ("Cyan", "#0091C7"), ("Brown", "#8D6E4F"), ("Graphite", "#5A6169")]

    // Appearance
    @Published var theme: Theme { didSet { d.set(theme.rawValue, forKey: "theme") } }
    @Published var accentHex: String { didSet { d.set(accentHex, forKey: "accent") } }
    @Published var eventStyle: EventStyle { didSet { d.set(eventStyle.rawValue, forKey: "eventStyle") } }
    @Published var textSize: TextSize { didSet { d.set(textSize.rawValue, forKey: "textSize") } }
    @Published var shadeWeekends: Bool { didSet { d.set(shadeWeekends, forKey: "shadeWeekends") } }
    @Published var showWeekNumbers: Bool { didSet { d.set(showWeekNumbers, forKey: "showWeekNumbers") } }
    @Published var showDayListInMonth: Bool { didSet { d.set(showDayListInMonth, forKey: "showDayListInMonth") } }
    @Published var showDayListInWeek: Bool { didSet { d.set(showDayListInWeek, forKey: "showDayListInWeek") } }
    @Published var showEventTimesInMonth: Bool { didSet { d.set(showEventTimesInMonth, forKey: "showEventTimesInMonth") } }
    @Published var roundedCorners: Double { didSet { d.set(roundedCorners, forKey: "roundedCorners") } }

    // Calendar behaviour
    @Published var firstWeekday: Int { didSet { d.set(firstWeekday, forKey: "firstWeekday") } }
    @Published var defaultMode: ViewMode { didSet { d.set(defaultMode.rawValue, forKey: "defaultMode") } }
    @Published var defaultDuration: Int { didSet { d.set(defaultDuration, forKey: "defaultDuration") } }
    @Published var hourHeight: Double { didSet { d.set(hourHeight, forKey: "hourHeight") } }
    @Published var dayStartHour: Int { didSet { d.set(dayStartHour, forKey: "dayStartHour") } }
    @Published var use24Hour: Bool { didSet { d.set(use24Hour, forKey: "use24Hour") } }
    @Published var agendaDays: Int { didSet { d.set(agendaDays, forKey: "agendaDays") } }
    @Published var weekDays: Int { didSet { d.set(weekDays, forKey: "weekDays") } }
    @Published var hideEmptyAgendaDays: Bool { didSet { d.set(hideEmptyAgendaDays, forKey: "hideEmptyAgendaDays") } }
    @Published var swipeToNavigate: Bool { didSet { d.set(swipeToNavigate, forKey: "swipeToNavigate") } }
    @Published var showFloatingButton: Bool { didSet { d.set(showFloatingButton, forKey: "showFloatingButton") } }
    @Published var syncMinutes: Int { didSet { d.set(syncMinutes, forKey: "syncMinutes") } }

    // Special calendars (moon, sky, photography…): all off until turned on in Settings.
    @Published var specialCalendars: Set<String> { didSet { d.set(Array(specialCalendars), forKey: "specialCalendars") } }
    @Published var specialPlace: String { didSet { d.set(specialPlace, forKey: "specialPlace") } }
    @Published var specialLatitude: Double? { didSet { d.set(specialLatitude, forKey: "specialLatitude") } }
    @Published var specialLongitude: Double? { didSet { d.set(specialLongitude, forKey: "specialLongitude") } }

    var specialKinds: Set<SpecialKind> { Set(specialCalendars.compactMap(SpecialKind.init(rawValue:))) }
    var specialLocation: SpecialCalendars.Location? {
        guard let la = specialLatitude, let lo = specialLongitude else { return nil }
        return .init(latitude: la, longitude: lo)
    }

    private init() {
        theme = Theme(rawValue: d.string(forKey: "theme") ?? "") ?? .system
        accentHex = d.string(forKey: "accent") ?? "#2F6FED"
        eventStyle = EventStyle(rawValue: d.string(forKey: "eventStyle") ?? "") ?? .tinted
        textSize = TextSize(rawValue: d.string(forKey: "textSize") ?? "") ?? .medium
        shadeWeekends = d.object(forKey: "shadeWeekends") as? Bool ?? true
        showWeekNumbers = d.bool(forKey: "showWeekNumbers")
        showDayListInMonth = d.object(forKey: "showDayListInMonth") as? Bool ?? true
        showDayListInWeek = d.object(forKey: "showDayListInWeek") as? Bool ?? true
        showEventTimesInMonth = d.bool(forKey: "showEventTimesInMonth")
        roundedCorners = d.object(forKey: "roundedCorners") as? Double ?? 5
        firstWeekday = d.object(forKey: "firstWeekday") as? Int ?? Calendar.current.firstWeekday
        defaultMode = ViewMode(rawValue: d.string(forKey: "defaultMode") ?? "") ?? .month
        defaultDuration = d.object(forKey: "defaultDuration") as? Int ?? 60
        hourHeight = d.object(forKey: "hourHeight") as? Double ?? 54
        dayStartHour = d.object(forKey: "dayStartHour") as? Int ?? 7
        use24Hour = d.object(forKey: "use24Hour") as? Bool ?? !(DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? "").contains("a")
        agendaDays = d.object(forKey: "agendaDays") as? Int ?? 60
        weekDays = d.object(forKey: "weekDays") as? Int ?? 7
        hideEmptyAgendaDays = d.object(forKey: "hideEmptyAgendaDays") as? Bool ?? true
        swipeToNavigate = d.object(forKey: "swipeToNavigate") as? Bool ?? true
        showFloatingButton = d.object(forKey: "showFloatingButton") as? Bool ?? true
        syncMinutes = d.object(forKey: "syncMinutes") as? Int ?? 10
        specialCalendars = Set(d.stringArray(forKey: "specialCalendars") ?? [])
        specialPlace = d.string(forKey: "specialPlace") ?? ""
        specialLatitude = d.object(forKey: "specialLatitude") as? Double
        specialLongitude = d.object(forKey: "specialLongitude") as? Double
    }

    var accent: Color { Color(hex: accentHex) }
    var corner: CGFloat { CGFloat(roundedCorners) }

    func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size * textSize.scale, weight: weight)
    }

    func time(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = use24Hour ? "HH:mm" : (Calendar.current.component(.minute, from: date) == 0 ? "h a" : "h:mm a")
        return f.string(from: date)
    }
    func hourLabel(_ h: Int) -> String {
        if use24Hour { return String(format: "%02d:00", h) }
        let suffix = h < 12 ? "AM" : "PM"
        let hh = h % 12 == 0 ? 12 : h % 12
        return "\(hh) \(suffix)"
    }

    func resetAppearance() {
        theme = .system; accentHex = "#2F6FED"; eventStyle = .tinted; textSize = .medium
        shadeWeekends = true; showWeekNumbers = false; showDayListInMonth = true; showEventTimesInMonth = false; roundedCorners = 5
    }
}
