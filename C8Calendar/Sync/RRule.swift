import Foundation

/// RRULE support covering what real calendars use: DAILY/WEEKLY/MONTHLY/YEARLY with
/// INTERVAL, COUNT, UNTIL, BYDAY (incl. ordinals like 2TU / -1FR), BYMONTHDAY, BYMONTH, BYSETPOS.
struct RRule: Equatable {
    enum Freq: String, CaseIterable { case daily = "DAILY", weekly = "WEEKLY", monthly = "MONTHLY", yearly = "YEARLY" }
    struct Day: Equatable { var ordinal: Int?; var weekday: Int } // weekday: 1 = Sunday … 7 = Saturday

    var freq: Freq
    var interval = 1
    var count: Int?
    var until: Date?
    var byDay: [Day] = []
    var byMonthDay: [Int] = []
    var byMonth: [Int] = []
    var bySetPos: [Int] = []
    var weekStart = 2
    /// Parts we don't model are kept so the rule round-trips.
    var extra: [String] = []

    static let dayCodes = ["SU": 1, "MO": 2, "TU": 3, "WE": 4, "TH": 5, "FR": 6, "SA": 7]
    static func code(_ weekday: Int) -> String { dayCodes.first { $0.value == weekday }!.key }

    init(freq: Freq, interval: Int = 1, count: Int? = nil, until: Date? = nil, byDay: [Day] = []) {
        self.freq = freq; self.interval = interval; self.count = count; self.until = until; self.byDay = byDay
    }

    init?(_ s: String, timeZone: TimeZone = .current) {
        var freq: Freq?
        for part in s.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count == 2 else { continue }
            let (k, v) = (kv[0].uppercased(), kv[1])
            switch k {
            case "FREQ": freq = Freq(rawValue: v.uppercased())
            case "INTERVAL": interval = max(1, Int(v) ?? 1)
            case "COUNT": count = Int(v)
            case "UNTIL": until = ICS.date(v, tzid: timeZone.identifier, isDate: v.count == 8).map {
                // A date-only UNTIL includes that whole day.
                v.count == 8 ? Calendar.current.date(byAdding: .day, value: 1, to: $0.date)!.addingTimeInterval(-1) : $0.date
            }
            case "BYDAY":
                byDay = v.split(separator: ",").compactMap { tok in
                    let t = tok.trimmingCharacters(in: .whitespaces).uppercased()
                    guard t.count >= 2, let wd = RRule.dayCodes[String(t.suffix(2))] else { return nil }
                    let ord = t.dropLast(2)
                    return Day(ordinal: ord.isEmpty ? nil : Int(ord), weekday: wd)
                }
            case "BYMONTHDAY": byMonthDay = v.split(separator: ",").compactMap { Int($0) }
            case "BYMONTH": byMonth = v.split(separator: ",").compactMap { Int($0) }
            case "BYSETPOS": bySetPos = v.split(separator: ",").compactMap { Int($0) }
            case "WKST": weekStart = RRule.dayCodes[v.uppercased()] ?? 2
            default: extra.append(String(part))
            }
        }
        guard let freq else { return nil }
        self.freq = freq
    }

    var string: String {
        var parts = ["FREQ=\(freq.rawValue)"]
        if interval > 1 { parts.append("INTERVAL=\(interval)") }
        if let count { parts.append("COUNT=\(count)") }
        if let until { parts.append("UNTIL=\(ICS.format(until))") }
        if !byMonth.isEmpty { parts.append("BYMONTH=" + byMonth.map(String.init).joined(separator: ",")) }
        if !byMonthDay.isEmpty { parts.append("BYMONTHDAY=" + byMonthDay.map(String.init).joined(separator: ",")) }
        if !byDay.isEmpty { parts.append("BYDAY=" + byDay.map { ($0.ordinal.map(String.init) ?? "") + RRule.code($0.weekday) }.joined(separator: ",")) }
        if !bySetPos.isEmpty { parts.append("BYSETPOS=" + bySetPos.map(String.init).joined(separator: ",")) }
        if weekStart != 2 { parts.append("WKST=" + RRule.code(weekStart)) }
        return (parts + extra).joined(separator: ";")
    }

    /// Start dates of every occurrence that falls inside `range` (DTSTART counts as the first one).
    func occurrences(from dtstart: Date, in range: DateInterval, timeZone: TimeZone = .current) -> [Date] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        cal.firstWeekday = weekStart
        let time = cal.dateComponents([.hour, .minute, .second], from: dtstart)
        var results: [Date] = []
        var produced = 0
        let hardStop = until.map { min($0, range.end) } ?? range.end

        func at(_ day: Date) -> Date? {
            cal.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: time.second ?? 0, of: day)
        }

        // Candidates for one period, in order.
        func candidates(period: Int) -> [Date] {
            var days: [Date] = []
            switch freq {
            case .daily:
                guard let d = cal.date(byAdding: .day, value: period * interval, to: dtstart) else { return [] }
                days = [d]
                if !byDay.isEmpty && !byDay.contains(where: { $0.weekday == cal.component(.weekday, from: d) }) { days = [] }
                if !byMonth.isEmpty && !byMonth.contains(cal.component(.month, from: d)) { days = [] }
                if !byMonthDay.isEmpty && !matchesMonthDay(d) { days = [] }
                return days
            case .weekly:
                guard let anchor = cal.date(byAdding: .weekOfYear, value: period * interval, to: dtstart),
                      let week = cal.dateInterval(of: .weekOfYear, for: anchor) else { return [] }
                let wds = byDay.isEmpty ? [cal.component(.weekday, from: dtstart)] : byDay.map(\.weekday)
                for i in 0..<7 {
                    guard let d = cal.date(byAdding: .day, value: i, to: week.start) else { continue }
                    if wds.contains(cal.component(.weekday, from: d)) { days.append(d) }
                }
                if !byMonth.isEmpty { days = days.filter { byMonth.contains(cal.component(.month, from: $0)) } }
            case .monthly:
                guard let anchor = cal.date(byAdding: .month, value: period * interval, to: firstOfMonth(dtstart)) else { return [] }
                if !byMonth.isEmpty && !byMonth.contains(cal.component(.month, from: anchor)) { return [] }
                days = daysInMonth(anchor, defaultDay: cal.component(.day, from: dtstart))
            case .yearly:
                guard let yearStart = cal.date(byAdding: .year, value: period * interval, to: firstOfYear(dtstart)) else { return [] }
                let months = byMonth.isEmpty ? [cal.component(.month, from: dtstart)] : byMonth
                for m in months.sorted() {
                    guard let ms = cal.date(byAdding: .month, value: m - 1, to: yearStart) else { continue }
                    days += daysInMonth(ms, defaultDay: cal.component(.day, from: dtstart))
                }
            }
            days.sort()
            if !bySetPos.isEmpty {
                let n = days.count
                days = bySetPos.compactMap { p in
                    let i = p > 0 ? p - 1 : n + p
                    return (0..<n).contains(i) ? days[i] : nil
                }.sorted()
            }
            return days
        }

        func matchesMonthDay(_ d: Date) -> Bool {
            let day = cal.component(.day, from: d)
            let len = cal.range(of: .day, in: .month, for: d)!.count
            return byMonthDay.contains { $0 > 0 ? $0 == day : len + $0 + 1 == day }
        }
        func firstOfMonth(_ d: Date) -> Date { cal.date(from: cal.dateComponents([.year, .month], from: d))! }
        func firstOfYear(_ d: Date) -> Date { cal.date(from: cal.dateComponents([.year], from: d))! }

        func daysInMonth(_ monthStart: Date, defaultDay: Int) -> [Date] {
            let first = firstOfMonth(monthStart)
            let len = cal.range(of: .day, in: .month, for: first)!.count
            let all = (0..<len).compactMap { cal.date(byAdding: .day, value: $0, to: first) }
            if !byMonthDay.isEmpty {
                var picked = all.filter(matchesMonthDay)
                if !byDay.isEmpty { picked = picked.filter { d in byDay.contains { $0.weekday == cal.component(.weekday, from: d) } } }
                return picked
            }
            if !byDay.isEmpty {
                var picked: [Date] = []
                for rule in byDay {
                    let matching = all.filter { cal.component(.weekday, from: $0) == rule.weekday }
                    if let o = rule.ordinal {
                        let i = o > 0 ? o - 1 : matching.count + o
                        if (0..<matching.count).contains(i) { picked.append(matching[i]) }
                    } else { picked += matching }
                }
                return picked
            }
            return defaultDay <= len ? [all[defaultDay - 1]] : []
        }

        var period = 0
        var emptyStreak = 0
        while period < 50_000 {
            let list = candidates(period: period)
            emptyStreak = list.isEmpty ? emptyStreak + 1 : 0
            if emptyStreak > 2_000 { break }
            for day in list {
                guard let d = at(day) else { continue }
                if d < dtstart { continue }
                if d > hardStop { return results }
                produced += 1
                if let count, produced > count { return results }
                if d >= range.start { results.append(d) }
            }
            if let count, produced >= count { break }
            period += 1
        }
        return results
    }
}
