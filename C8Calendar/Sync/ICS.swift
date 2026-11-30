import Foundation

// Minimal, round-trip-safe iCalendar (RFC 5545) model.
// Unknown properties and components are kept verbatim so editing an event made
// by another app (alarms, attendees, …) never throws data away.

struct ICSProperty: Equatable {
    var name: String
    var params: [(String, String)]
    var value: String

    init(_ name: String, _ value: String, params: [(String, String)] = []) {
        self.name = name.uppercased(); self.value = value; self.params = params
    }

    func param(_ key: String) -> String? {
        params.first { $0.0.caseInsensitiveCompare(key) == .orderedSame }?.1
    }

    static func == (a: ICSProperty, b: ICSProperty) -> Bool {
        a.name == b.name && a.value == b.value && a.params.map { "\($0.0)=\($0.1)" } == b.params.map { "\($0.0)=\($0.1)" }
    }

    var line: String {
        var s = name
        for (k, v) in params {
            let needsQuote = v.contains(where: { ":;,".contains($0) })
            s += ";\(k)=" + (needsQuote ? "\"\(v)\"" : v)
        }
        return s + ":" + value
    }
}

struct ICSComponent: Equatable {
    var name: String
    var properties: [ICSProperty] = []
    var children: [ICSComponent] = []

    func first(_ name: String) -> ICSProperty? { properties.first { $0.name == name } }
    func all(_ name: String) -> [ICSProperty] { properties.filter { $0.name == name } }
    func text(_ name: String) -> String? { first(name).map { ICS.unescape($0.value) } }

    mutating func set(_ prop: ICSProperty) {
        if let i = properties.firstIndex(where: { $0.name == prop.name }) {
            properties[i] = prop
            var j = properties.count - 1
            while j > i { if properties[j].name == prop.name { properties.remove(at: j) }; j -= 1 }
        } else {
            properties.append(prop)
        }
    }
    mutating func remove(_ name: String) { properties.removeAll { $0.name == name } }
    mutating func setText(_ name: String, _ value: String?) {
        if let value, !value.isEmpty { set(ICSProperty(name, ICS.escape(value))) } else { remove(name) }
    }

    func serialized() -> String {
        var out = "BEGIN:\(name)\r\n"
        for p in properties { out += ICS.fold(p.line) }
        for c in children { out += c.serialized() }
        out += "END:\(name)\r\n"
        return out
    }
}

enum ICS {
    static func parse(_ text: String) -> [ICSComponent] {
        var roots: [ICSComponent] = []
        var stack: [ICSComponent] = []
        for line in unfold(text) {
            guard let prop = parseLine(line) else { continue }
            if prop.name == "BEGIN" {
                stack.append(ICSComponent(name: prop.value.uppercased()))
            } else if prop.name == "END" {
                guard let done = stack.popLast() else { continue }
                if stack.isEmpty { roots.append(done) } else { stack[stack.count - 1].children.append(done) }
            } else if !stack.isEmpty {
                stack[stack.count - 1].properties.append(prop)
            }
        }
        return roots
    }

    static func unfold(_ text: String) -> [String] {
        var lines: [String] = []
        let raw = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        for l in raw.split(separator: "\n", omittingEmptySubsequences: false) {
            if let f = l.first, (f == " " || f == "\t"), !lines.isEmpty {
                lines[lines.count - 1] += l.dropFirst()
            } else if !l.isEmpty {
                lines.append(String(l))
            }
        }
        return lines
    }

    static func parseLine(_ line: String) -> ICSProperty? {
        // Find the first ':' that is not inside a quoted parameter value.
        var inQuote = false
        var colon: String.Index?
        for i in line.indices {
            let c = line[i]
            if c == "\"" { inQuote.toggle() } else if c == ":" && !inQuote { colon = i; break }
        }
        guard let colon else { return nil }
        let head = line[..<colon]
        let value = String(line[line.index(after: colon)...])
        var parts: [String] = []
        var cur = ""; inQuote = false
        for c in head {
            if c == "\"" { inQuote.toggle(); continue }
            if c == ";" && !inQuote { parts.append(cur); cur = "" } else { cur.append(c) }
        }
        parts.append(cur)
        guard let name = parts.first, !name.isEmpty else { return nil }
        let params: [(String, String)] = parts.dropFirst().compactMap { p in
            guard let eq = p.firstIndex(of: "=") else { return nil }
            return (String(p[..<eq]).uppercased(), String(p[p.index(after: eq)...]))
        }
        return ICSProperty(name, value, params: params)
    }

    /// Folds a content line to 75 octets as RFC 5545 requires, without splitting UTF-8 sequences.
    static func fold(_ line: String) -> String {
        var out = ""
        var current = ""
        var bytes = 0
        var limit = 75
        for ch in line {
            let n = String(ch).utf8.count
            if bytes + n > limit {
                out += current + "\r\n "
                current = ""; bytes = 0; limit = 74
            }
            current.append(ch); bytes += n
        }
        return out + current + "\r\n"
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,")
            .replacingOccurrences(of: "\r\n", with: "\\n")
            .replacingOccurrences(of: "\n", with: "\\n")
    }

    static func unescape(_ s: String) -> String {
        var out = ""; var it = s.makeIterator()
        while let c = it.next() {
            if c == "\\", let n = it.next() {
                switch n {
                case "n", "N": out.append("\n")
                default: out.append(n)
                }
            } else { out.append(c) }
        }
        return out
    }

    // MARK: Dates

    static let utc = TimeZone(identifier: "UTC")!

    /// Common Windows/Exchange zone names that are not IANA identifiers.
    static let windowsZones: [String: String] = [
        "Eastern Standard Time": "America/New_York", "Central Standard Time": "America/Chicago",
        "Mountain Standard Time": "America/Denver", "Pacific Standard Time": "America/Los_Angeles",
        "US Mountain Standard Time": "America/Phoenix", "Alaskan Standard Time": "America/Anchorage",
        "Hawaiian Standard Time": "Pacific/Honolulu", "Atlantic Standard Time": "America/Halifax",
        "GMT Standard Time": "Europe/London", "W. Europe Standard Time": "Europe/Berlin",
        "Romance Standard Time": "Europe/Paris", "Central Europe Standard Time": "Europe/Budapest",
        "Central European Standard Time": "Europe/Warsaw", "E. Europe Standard Time": "Europe/Bucharest",
        "GTB Standard Time": "Europe/Bucharest", "FLE Standard Time": "Europe/Kiev",
        "Russian Standard Time": "Europe/Moscow", "India Standard Time": "Asia/Kolkata",
        "China Standard Time": "Asia/Shanghai", "Tokyo Standard Time": "Asia/Tokyo",
        "AUS Eastern Standard Time": "Australia/Sydney", "UTC": "UTC",
    ]

    static func timeZone(_ tzid: String?) -> TimeZone {
        guard var id = tzid, !id.isEmpty else { return .current }
        if id.hasPrefix("/") { id.removeFirst() }
        if let tz = TimeZone(identifier: id) { return tz }
        if let mapped = windowsZones[id], let tz = TimeZone(identifier: mapped) { return tz }
        // Some servers prefix IANA names, e.g. "/mozilla.org/20050126_1/America/New_York".
        let comps = id.split(separator: "/")
        if comps.count >= 2, let tz = TimeZone(identifier: comps.suffix(2).joined(separator: "/")) { return tz }
        return .current
    }

    struct DateValue { var date: Date; var allDay: Bool; var timeZone: TimeZone }

    static func date(_ prop: ICSProperty?) -> DateValue? {
        guard let prop else { return nil }
        let v = prop.value.split(separator: ",").first.map(String.init) ?? prop.value
        return date(v, tzid: prop.param("TZID"), isDate: prop.param("VALUE")?.uppercased() == "DATE")
    }

    static func dates(_ prop: ICSProperty) -> [Date] {
        prop.value.split(separator: ",").compactMap {
            date(String($0), tzid: prop.param("TZID"), isDate: prop.param("VALUE")?.uppercased() == "DATE")?.date
        }
    }

    static func date(_ raw: String, tzid: String?, isDate: Bool) -> DateValue? {
        let v = raw.trimmingCharacters(in: .whitespaces)
        var cal = Calendar(identifier: .gregorian)
        func int(_ s: Substring) -> Int? { Int(s) }
        let chars = Array(v)
        guard chars.count >= 8, let y = int(v.prefix(4)), let mo = int(v.dropFirst(4).prefix(2)), let d = int(v.dropFirst(6).prefix(2)) else { return nil }
        if isDate || chars.count == 8 {
            cal.timeZone = .current
            guard let date = cal.date(from: DateComponents(year: y, month: mo, day: d)) else { return nil }
            return DateValue(date: date, allDay: true, timeZone: .current)
        }
        guard chars.count >= 15, chars[8] == "T",
              let h = int(v.dropFirst(9).prefix(2)), let mi = int(v.dropFirst(11).prefix(2)), let s = int(v.dropFirst(13).prefix(2)) else { return nil }
        let tz: TimeZone = v.hasSuffix("Z") ? utc : timeZone(tzid)
        cal.timeZone = tz
        guard let date = cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s)) else { return nil }
        return DateValue(date: date, allDay: false, timeZone: v.hasSuffix("Z") ? .current : tz)
    }

    static func format(_ date: Date, allDay: Bool = false, timeZone: TimeZone = utc) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = allDay ? .current : timeZone
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let day = String(format: "%04d%02d%02d", c.year!, c.month!, c.day!)
        if allDay { return day }
        let time = String(format: "T%02d%02d%02d", c.hour!, c.minute!, c.second!)
        return day + time + (timeZone.identifier == "UTC" || timeZone.identifier == "GMT" ? "Z" : "")
    }

    static func dateProperty(_ name: String, _ date: Date, allDay: Bool, timeZone: TimeZone?) -> ICSProperty {
        if allDay { return ICSProperty(name, format(date, allDay: true), params: [("VALUE", "DATE")]) }
        if let tz = timeZone, tz.identifier != "UTC", tz.identifier != "GMT" {
            return ICSProperty(name, format(date, timeZone: tz), params: [("TZID", tz.identifier)])
        }
        return ICSProperty(name, format(date))
    }

    /// Parses an iCalendar DURATION like "PT1H30M", "P1D", "-P1W".
    static func duration(_ s: String) -> TimeInterval? {
        var str = Substring(s.uppercased()); var sign = 1.0
        if str.hasPrefix("-") { sign = -1; str = str.dropFirst() } else if str.hasPrefix("+") { str = str.dropFirst() }
        guard str.hasPrefix("P") else { return nil }
        str = str.dropFirst()
        var total = 0.0; var num = ""; var inTime = false
        for c in str {
            if c == "T" { inTime = true; continue }
            if c.isNumber { num.append(c); continue }
            guard let n = Double(num) else { return nil }
            num = ""
            switch (c, inTime) {
            case ("W", _): total += n * 604800
            case ("D", _): total += n * 86400
            case ("H", true): total += n * 3600
            case ("M", true): total += n * 60
            case ("S", true): total += n
            default: return nil
            }
        }
        return sign * total
    }

    /// A VTIMEZONE built from the zone's real transitions, so servers that insist on one are happy.
    static func vtimezone(_ tz: TimeZone, around date: Date) -> ICSComponent {
        var comp = ICSComponent(name: "VTIMEZONE")
        comp.properties.append(ICSProperty("TZID", tz.identifier))
        func offset(_ seconds: Int) -> String {
            let sign = seconds < 0 ? "-" : "+"; let a = abs(seconds)
            return String(format: "%@%02d%02d", sign, a / 3600, (a % 3600) / 60)
        }
        var cursor = Calendar(identifier: .gregorian).date(byAdding: .year, value: -1, to: date)!
        let stop = Calendar(identifier: .gregorian).date(byAdding: .year, value: 15, to: date)!
        var transitions: [Date] = []
        while let next = tz.nextDaylightSavingTimeTransition(after: cursor), next < stop {
            transitions.append(next); cursor = next
        }
        func localString(_ d: Date, offsetSeconds: Int) -> String {
            format(d.addingTimeInterval(TimeInterval(offsetSeconds)), timeZone: utc).replacingOccurrences(of: "Z", with: "")
        }
        if transitions.isEmpty {
            let o = tz.secondsFromGMT(for: date)
            var std = ICSComponent(name: "STANDARD")
            std.properties = [ICSProperty("DTSTART", "19700101T000000"), ICSProperty("TZOFFSETFROM", offset(o)), ICSProperty("TZOFFSETTO", offset(o))]
            comp.children.append(std)
            return comp
        }
        for t in transitions {
            let before = tz.secondsFromGMT(for: t.addingTimeInterval(-1))
            let after = tz.secondsFromGMT(for: t)
            var c = ICSComponent(name: tz.isDaylightSavingTime(for: t) ? "DAYLIGHT" : "STANDARD")
            c.properties = [ICSProperty("DTSTART", localString(t, offsetSeconds: before)),
                            ICSProperty("TZOFFSETFROM", offset(before)), ICSProperty("TZOFFSETTO", offset(after))]
            comp.children.append(c)
        }
        return comp
    }
}
