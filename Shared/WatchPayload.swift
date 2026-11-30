import Foundation

/// What the iPhone sends to the Watch: a flat list of upcoming occurrences plus a few display prefs.
struct WatchEvent: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var colorHex: String
    var location: String
    var calendarName: String
}

struct WatchPayload: Codable {
    var events: [WatchEvent]
    var accentHex: String
    var use24Hour: Bool
    var generated: Date
}
