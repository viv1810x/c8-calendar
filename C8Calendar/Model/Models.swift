import Foundation
import SwiftData
import SwiftUI

enum AccountKind: String, Codable, CaseIterable, Identifiable {
    case local, c8server, icloud, nextcloud, caldav
    var id: String { rawValue }

    var title: String {
        switch self {
        case .local: return "On My Device"
        case .c8server: return "C8 Calendar Server"
        case .icloud: return "iCloud"
        case .nextcloud: return "Nextcloud"
        case .caldav: return "Other CalDAV Server"
        }
    }
    var subtitle: String {
        switch self {
        case .local: return "Calendars stored only on this device"
        case .c8server: return "Our own free server: run it at home in one command"
        case .icloud: return "Apple ID with an app-specific password"
        case .nextcloud: return "Already have Nextcloud? Use its calendars"
        case .caldav: return "Radicale, Baïkal, SOGo, Fastmail, Zimbra, company servers…"
        }
    }
    var symbol: String {
        switch self {
        case .local: return "iphone"
        case .c8server: return "server.rack"
        case .icloud: return "icloud"
        case .nextcloud: return "cloud"
        case .caldav: return "building.2"
        }
    }
    var isRemote: Bool { self != .local }

    /// Addresses to try for what someone typed, best first. Without "http(s)://" we try https and then http,
    /// because home servers often run plain http on a custom port (e.g. Nextcloud on 192.168.1.10:8080).
    func candidateURLs(typed: String) -> [String] {
        if self == .icloud { return [AccountKind.icloud.defaultURL] }
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return [] }
        var bases: [String]
        if t.contains("://") {
            bases = [t]
        } else if self == .c8server {
            var u = "http://" + t
            if let c = URLComponents(string: u), c.port == nil, let host = c.host, !host.contains(".ts.net") {
                u = u.replacingOccurrences(of: host, with: host + ":5232")
            }
            bases = [u, "https://" + t]
        } else {
            bases = ["https://" + t, "http://" + t]
        }
        if self == .nextcloud {
            bases = bases.map { $0.contains("/remote.php") ? $0 : ($0.hasSuffix("/") ? $0 + "remote.php/dav/" : $0 + "/remote.php/dav/") }
        }
        return bases
    }
    var defaultURL: String {
        switch self {
        case .icloud: return "https://caldav.icloud.com/"
        default: return ""
        }
    }
}

@Model
final class Account {
    var id: UUID = UUID()
    var name: String = ""
    var kindRaw: String = AccountKind.local.rawValue
    var serverURL: String = ""
    var username: String = ""
    var allowSelfSigned: Bool = false
    var lastSync: Date?
    var lastError: String?
    /// Set when the server rejected the saved login (or paused this device). Background sync then leaves
    /// the account alone, so an old password can't keep hammering the server until the user fixes it.
    var needsPassword: Bool = false
    var createdAt: Date = Date()
    @Relationship(deleteRule: .cascade, inverse: \CalendarSource.account) var calendars: [CalendarSource]? = []

    init(name: String, kind: AccountKind, serverURL: String = "", username: String = "", allowSelfSigned: Bool = false) {
        self.name = name; self.kindRaw = kind.rawValue; self.serverURL = serverURL
        self.username = username; self.allowSelfSigned = allowSelfSigned
    }

    var kind: AccountKind { AccountKind(rawValue: kindRaw) ?? .local }
    var sortedCalendars: [CalendarSource] { (calendars ?? []).sorted { ($0.sortOrder, $0.name) < ($1.sortOrder, $1.name) } }
}

@Model
final class CalendarSource {
    var id: UUID = UUID()
    var name: String = ""
    var colorHex: String = "#2F6FED"
    var remoteURL: String?
    var ctag: String?
    var isVisible: Bool = true
    var isReadOnly: Bool = false
    var sortOrder: Int = 0
    var account: Account?
    @Relationship(deleteRule: .cascade, inverse: \EventResource.calendar) var events: [EventResource]? = []

    init(name: String, colorHex: String, remoteURL: String? = nil, account: Account? = nil) {
        self.name = name; self.colorHex = colorHex; self.remoteURL = remoteURL; self.account = account
    }

    var color: Color { Color(hex: colorHex) }
    var isRemote: Bool { remoteURL != nil }
}

/// One calendar object (an .ics resource). Kept as raw ICS so nothing another app wrote is lost;
/// a few fields are copied out so date-range queries stay fast.
@Model
final class EventResource {
    var id: UUID = UUID()
    var uid: String = ""
    var remoteURL: String?
    var etag: String?
    var ics: String = ""
    var title: String = ""
    var start: Date = Date()
    var end: Date = Date()
    var isAllDay: Bool = false
    var isRecurring: Bool = false
    var needsUpload: Bool = false
    var pendingDelete: Bool = false
    var calendar: CalendarSource?

    init(ics: String, calendar: CalendarSource?) {
        self.calendar = calendar
        self.ics = ics
        refreshIndex()
    }

    func refreshIndex() {
        let s = EventSeries(ics: ics)
        guard let m = s.master else {
            // Only edited occurrences (no master): index by their span so they still show up.
            guard let first = s.overrides.min(by: { $0.start < $1.start }) else { return }
            uid = first.uid; title = first.title; start = first.start; isAllDay = first.allDay
            isRecurring = true
            end = s.overrides.map(\.end).max() ?? first.end
            return
        }
        uid = m.uid; title = m.title; start = m.start; isAllDay = m.allDay
        isRecurring = m.rrule != nil || !s.overrides.isEmpty
        // For recurring events the index end is "forever" so range queries always include them.
        end = isRecurring ? .distantFuture : m.end
    }
}

// MARK: - Colors

enum Palette {
    static let colors = ["#2F6FED", "#E5484D", "#30A46C", "#F76B15", "#8E4EC6", "#0091FF", "#E93D82", "#FFB224", "#12A594", "#6E56CF", "#978365", "#687076"]
    static func next(after used: [String]) -> String { colors.first { !used.contains($0) } ?? colors.randomElement()! }
}
