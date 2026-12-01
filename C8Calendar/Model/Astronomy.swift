import Foundation

/// Astronomical calculations for the special calendars, after Jean Meeus, "Astronomical Algorithms" (2nd ed.).
/// Everything runs on the device: no network, any year. Accuracy: moon phases, seasons and eclipses to about a
/// minute; sun times to a couple of minutes (more at very high latitudes); perihelion/aphelion to an hour or so.
/// The same formulas are in Server/web/astro.js so every C8 Calendar shows the same results.
enum Astronomy {
    static let rad = Double.pi / 180
    @inline(__always) static func sinD(_ x: Double) -> Double { sin(x * rad) }
    @inline(__always) static func cosD(_ x: Double) -> Double { cos(x * rad) }

    /// Julian Ephemeris Day (TT) → Date. ΔT ≈ 69 s for the 2020s–2030s.
    static func date(jde: Double) -> Date {
        Date(timeIntervalSince1970: (jde - 2440587.5) * 86400 - 69)
    }
    static func jd(_ d: Date) -> Double { d.timeIntervalSince1970 / 86400 + 2440587.5 }

    // MARK: Moon phases (Meeus ch. 49)

    enum Phase: Int, CaseIterable { case new = 0, firstQuarter, full, lastQuarter
        var title: String { ["New Moon", "First Quarter", "Full Moon", "Last Quarter"][rawValue] }
        var symbol: String { ["🌑", "🌓", "🌕", "🌗"][rawValue] }
    }

    struct PhaseEvent { var phase: Phase; var date: Date; var k: Double }

    /// Mean lunar elements for phase index k.
    private struct LunarArgs { var T, E, M, Mp, F, Om: Double }
    private static func args(_ k: Double) -> LunarArgs {
        let T = k / 1236.85, T2 = T * T, T3 = T2 * T, T4 = T3 * T
        return LunarArgs(
            T: T, E: 1 - 0.002516 * T - 0.0000074 * T2,
            M: 2.5534 + 29.10535670 * k - 0.0000014 * T2 - 0.00000011 * T3,
            Mp: 201.5643 + 385.81693528 * k + 0.0107582 * T2 + 0.00001238 * T3 - 0.000000058 * T4,
            F: 160.7108 + 390.67050284 * k - 0.0016118 * T2 - 0.00000227 * T3 + 0.000000011 * T4,
            Om: 124.7746 - 1.56375588 * k + 0.0020672 * T2 + 0.00000215 * T3)
    }
    private static func meanPhase(_ k: Double) -> Double {
        let T = k / 1236.85, T2 = T * T
        return 2451550.09766 + 29.530588861 * k + 0.00015437 * T2 - 0.000000150 * T2 * T + 0.00000000073 * T2 * T2
    }

    static func phaseJDE(_ k: Double, _ phase: Phase) -> Double {
        let a = args(k), E = a.E, M = a.M, Mp = a.Mp, F = a.F, Om = a.Om
        var c: Double
        switch phase {
        case .new, .full:
            let n = phase == .new
            c = (n ? -0.40720 : -0.40614) * sinD(Mp) + (n ? 0.17241 : 0.17302) * E * sinD(M)
                + (n ? 0.01608 : 0.01614) * sinD(2 * Mp) + (n ? 0.01039 : 0.01043) * sinD(2 * F)
                + (n ? 0.00739 : 0.00734) * E * sinD(Mp - M) - (n ? 0.00514 : 0.00515) * E * sinD(Mp + M)
                + (n ? 0.00208 : 0.00209) * E * E * sinD(2 * M) - 0.00111 * sinD(Mp - 2 * F) - 0.00057 * sinD(Mp + 2 * F)
                + 0.00056 * E * sinD(2 * Mp + M) - 0.00042 * sinD(3 * Mp) + 0.00042 * E * sinD(M + 2 * F)
                + 0.00038 * E * sinD(M - 2 * F) - 0.00024 * E * sinD(2 * Mp - M) - 0.00017 * sinD(Om)
                - 0.00007 * sinD(Mp + 2 * M) + 0.00004 * sinD(2 * Mp - 2 * F) + 0.00004 * sinD(3 * M)
                + 0.00003 * sinD(Mp + M - 2 * F) + 0.00003 * sinD(2 * Mp + 2 * F) - 0.00003 * sinD(Mp + M + 2 * F)
                + 0.00003 * sinD(Mp - M + 2 * F) - 0.00002 * sinD(Mp - M - 2 * F) - 0.00002 * sinD(3 * Mp + M)
                + 0.00002 * sinD(4 * Mp)
        case .firstQuarter, .lastQuarter:
            c = -0.62801 * sinD(Mp) + 0.17172 * E * sinD(M) - 0.01183 * E * sinD(Mp + M) + 0.00862 * sinD(2 * Mp)
                + 0.00804 * sinD(2 * F) + 0.00454 * E * sinD(Mp - M) + 0.00204 * E * E * sinD(2 * M) - 0.00180 * sinD(Mp - 2 * F)
                - 0.00070 * sinD(Mp + 2 * F) - 0.00040 * sinD(3 * Mp) - 0.00034 * E * sinD(2 * Mp - M) + 0.00032 * E * sinD(M + 2 * F)
                + 0.00032 * E * sinD(M - 2 * F) - 0.00028 * E * E * sinD(Mp + 2 * M) + 0.00027 * E * sinD(2 * Mp + M)
                - 0.00017 * sinD(Om) - 0.00005 * sinD(Mp - M - 2 * F) + 0.00004 * sinD(2 * Mp + 2 * F) - 0.00004 * sinD(Mp + M + 2 * F)
                + 0.00004 * sinD(Mp - 2 * M) + 0.00003 * sinD(Mp + M - 2 * F) + 0.00003 * sinD(3 * M) + 0.00002 * sinD(2 * Mp - 2 * F)
                + 0.00002 * sinD(Mp - M + 2 * F) - 0.00002 * sinD(3 * Mp + M)
            let W = 0.00306 - 0.00038 * E * cosD(M) + 0.00026 * cosD(Mp) - 0.00002 * cosD(Mp - M) + 0.00002 * cosD(Mp + M) + 0.00002 * cosD(2 * F)
            c += phase == .firstQuarter ? W : -W
        }
        return meanPhase(k) + c
    }

    /// All main moon phases between two dates.
    static func phases(from: Date, to: Date) -> [PhaseEvent] {
        let years = (jd(from) - 2451545) / 365.25
        var k = (years * 12.3685).rounded(.down) - 1
        var out: [PhaseEvent] = []
        while true {
            for p in Phase.allCases {
                let kk = k + Double(p.rawValue) * 0.25
                let d = date(jde: phaseJDE(kk, p))
                if d >= to { return out }
                if d >= from { out.append(PhaseEvent(phase: p, date: d, k: kk)) }
            }
            k += 1
        }
    }

    // MARK: Eclipses (Meeus ch. 54)

    enum EclipseKind: String { case totalSolar = "Total Solar Eclipse", annularSolar = "Annular Solar Eclipse",
        hybridSolar = "Hybrid Solar Eclipse", partialSolar = "Partial Solar Eclipse", totalLunar = "Total Lunar Eclipse",
        partialLunar = "Partial Lunar Eclipse", penumbralLunar = "Penumbral Lunar Eclipse" }

    /// Eclipse at new moon (k integer) or full moon (k + 0.5), if any, with the time of greatest eclipse.
    static func eclipse(k: Double) -> (EclipseKind, Date)? {
        let a = args(k), E = a.E, M = a.M, Mp = a.Mp, Om = a.Om
        let F = a.F
        if abs(sinD(F)) > 0.36 { return nil }
        let solar = k.truncatingRemainder(dividingBy: 1) == 0
        let F1 = F - 0.02665 * sinD(Om)
        let A1 = 299.77 + 0.107408 * k - 0.009173 * a.T * a.T
        var t = solar ? (-0.4075 * sinD(Mp) + 0.1721 * E * sinD(M)) : (-0.4065 * sinD(Mp) + 0.1727 * E * sinD(M))
        t += 0.0161 * sinD(2 * Mp) - 0.0097 * sinD(2 * F1) + 0.0073 * E * sinD(Mp - M) - 0.0050 * E * sinD(Mp + M)
            - 0.0023 * sinD(Mp - 2 * F1) + 0.0021 * E * sinD(2 * M) + 0.0012 * sinD(Mp + 2 * F1) + 0.0006 * E * sinD(2 * Mp + M)
            - 0.0004 * sinD(3 * Mp) - 0.0003 * E * sinD(M + 2 * F1) + 0.0003 * sinD(A1) - 0.0002 * E * sinD(M - 2 * F1)
            - 0.0002 * E * sinD(2 * Mp - M) - 0.0002 * sinD(Om)
        let P = 0.2070 * E * sinD(M) + 0.0024 * E * sinD(2 * M) - 0.0392 * sinD(Mp) + 0.0116 * sinD(2 * Mp)
            - 0.0073 * E * sinD(Mp + M) + 0.0067 * E * sinD(Mp - M) + 0.0118 * sinD(2 * F1)
        let Q = 5.2207 - 0.0048 * E * cosD(M) + 0.0020 * E * cosD(2 * M) - 0.3299 * cosD(Mp)
            - 0.0060 * E * cosD(Mp + M) + 0.0041 * E * cosD(Mp - M)
        let W = abs(cosD(F1))
        let g = (P * cosD(F1) + Q * sinD(F1)) * (1 - 0.0048 * W)
        let u = 0.0059 + 0.0046 * E * cosD(M) - 0.0182 * cosD(Mp) + 0.0004 * cosD(2 * Mp) - 0.0005 * cosD(M + Mp)
        let when = date(jde: meanPhase(k) + t)
        if solar {
            let ag = abs(g)
            if ag > 1.5433 + u { return nil }
            if ag < 0.9972 {
                if u < 0 { return (.totalSolar, when) }
                if u > 0.0047 { return (.annularSolar, when) }
                return (u < 0.00464 * sqrt(1 - g * g) ? .hybridSolar : .annularSolar, when)
            }
            return (.partialSolar, when)
        } else {
            let umbral = (1.0128 - u - abs(g)) / 0.5450
            let penumbral = (1.5573 + u - abs(g)) / 0.5450
            if umbral >= 1 { return (.totalLunar, when) }
            if umbral > 0 { return (.partialLunar, when) }
            if penumbral > 0 { return (.penumbralLunar, when) }
            return nil
        }
    }

    // MARK: Moon distance (Meeus ch. 47, main terms) — for supermoons

    static func moonDistanceKm(_ d: Date) -> Double {
        let T = (jd(d) + 69.0 / 86400 - 2451545) / 36525, T2 = T * T, T3 = T2 * T, T4 = T3 * T
        let D = 297.8501921 + 445267.1114034 * T - 0.0018819 * T2 + T3 / 545868 - T4 / 113065000
        let M = 357.5291092 + 35999.0502909 * T - 0.0001536 * T2 + T3 / 24490000
        let Mp = 134.9633964 + 477198.8675055 * T + 0.0087414 * T2 + T3 / 69699 - T4 / 14712000
        let F = 93.2720950 + 483202.0175233 * T - 0.0036539 * T2 - T3 / 3526000 + T4 / 863310000
        let E = 1 - 0.002516 * T - 0.0000074 * T2
        var s = -20905355 * cosD(Mp) - 3699111 * cosD(2 * D - Mp) - 2955968 * cosD(2 * D) - 569925 * cosD(2 * Mp)
        s += 48888 * E * cosD(M) - 3149 * cosD(2 * F) + 246158 * cosD(2 * D - 2 * Mp) - 152138 * E * cosD(2 * D - M - Mp)
        s += -170733 * cosD(2 * D + Mp) - 204586 * E * cosD(2 * D - M) - 129620 * E * cosD(M - Mp) + 108743 * cosD(D)
        s += 104755 * E * cosD(M + Mp) + 10321 * cosD(2 * D - 2 * F) + 79661 * cosD(Mp - 2 * F) - 34782 * cosD(4 * D - Mp)
        s += -23210 * cosD(3 * Mp) - 21636 * cosD(4 * D - 2 * Mp) + 24208 * E * cosD(2 * D + M - Mp) + 30824 * E * cosD(2 * D + M)
        s += -8379 * cosD(D - Mp) - 16675 * E * cosD(D + M) - 12831 * E * cosD(2 * D - M + Mp) - 10445 * cosD(2 * D + 2 * Mp)
        s += -11650 * cosD(4 * D) + 14403 * cosD(2 * D - 3 * Mp) - 7003 * E * cosD(M - 2 * Mp) + 10056 * E * cosD(2 * D - M - 2 * Mp)
        s += 6322 * cosD(D + Mp) - 9884 * E * E * cosD(2 * D - 2 * M)
        return 385000.56 + s / 1000
    }

    // MARK: Equinoxes & solstices (Meeus ch. 27)

    enum Season: Int, CaseIterable { case marchEquinox, juneSolstice, septemberEquinox, decemberSolstice
        var title: String { ["March Equinox", "June Solstice", "September Equinox", "December Solstice"][rawValue] }
    }

    static func season(_ s: Season, year: Int) -> Date {
        let Y = Double(year - 2000) / 1000, Y2 = Y * Y, Y3 = Y2 * Y, Y4 = Y3 * Y
        let jde0: Double
        switch s {
        case .marchEquinox: jde0 = 2451623.80984 + 365242.37404 * Y + 0.05169 * Y2 - 0.00411 * Y3 - 0.00057 * Y4
        case .juneSolstice: jde0 = 2451716.56767 + 365241.62603 * Y + 0.00325 * Y2 + 0.00888 * Y3 - 0.00030 * Y4
        case .septemberEquinox: jde0 = 2451810.21715 + 365242.01767 * Y - 0.11575 * Y2 + 0.00337 * Y3 + 0.00078 * Y4
        case .decemberSolstice: jde0 = 2451900.05952 + 365242.74049 * Y - 0.06223 * Y2 - 0.00823 * Y3 + 0.00032 * Y4
        }
        let T = (jde0 - 2451545.0) / 36525
        let W = 35999.373 * T - 2.47
        let dl = 1 + 0.0334 * cosD(W) + 0.0007 * cosD(2 * W)
        let terms: [(Double, Double, Double)] = [
            (485, 324.96, 1934.136), (203, 337.23, 32964.467), (199, 342.08, 20.186), (182, 27.85, 445267.112),
            (156, 73.14, 45036.886), (136, 171.52, 22518.443), (77, 222.54, 65928.934), (74, 296.72, 3034.906),
            (70, 243.58, 9037.513), (58, 119.81, 33718.147), (52, 297.17, 150.678), (50, 21.02, 2281.226),
            (45, 247.54, 29929.562), (44, 325.15, 31555.956), (29, 60.93, 4443.417), (18, 155.12, 67555.328),
            (17, 288.79, 4562.452), (16, 198.04, 62894.029), (14, 199.76, 31436.921), (12, 95.39, 14577.848),
            (12, 287.11, 31931.756), (12, 320.81, 34777.259), (9, 227.73, 1222.114), (8, 15.45, 16859.074)]
        let S = terms.reduce(0) { $0 + $1.0 * cosD($1.1 + $1.2 * T) }
        return date(jde: jde0 + 0.00001 * S / dl)
    }

    // MARK: Earth perihelion / aphelion (Meeus ch. 38)

    static func perihelion(year: Int, aphelion: Bool) -> Date {
        var k = (0.99997 * (Double(year) - 2000.01)).rounded()
        if aphelion { k += 0.5 }
        var jde = 2451547.507 + 365.2596358 * k + 0.0000000156 * k * k
        let A1 = 328.41 + 132.788585 * k, A2 = 316.13 + 584.903153 * k, A3 = 346.20 + 450.380738 * k
        let A4 = 136.95 + 659.306737 * k, A5 = 249.52 + 329.653368 * k
        jde += aphelion
            ? (-1.352 * sinD(A1) + 0.061 * sinD(A2) + 0.062 * sinD(A3) + 0.029 * sinD(A4) + 0.031 * sinD(A5))
            : (1.278 * sinD(A1) - 0.055 * sinD(A2) - 0.091 * sinD(A3) - 0.056 * sinD(A4) - 0.045 * sinD(A5))
        return date(jde: jde)
    }

    // MARK: Sun times (NOAA/Meeus low-precision solar position)

    /// The two moments on a local day when the sun's centre is at `altitude` degrees (rising, setting), in UTC.
    /// nil when the sun never reaches that altitude that day (polar day/night).
    static func sunCrossings(day: Date, latitude: Double, longitude: Double, altitude: Double, calendar: Calendar = .current) -> (rise: Date, set: Date)? {
        // UTC midnight of this calendar date; solar noon is (720 − 4·longitude − equation of time) minutes later.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        guard let midnight = utc.date(from: calendar.dateComponents([.year, .month, .day], from: day)) else { return nil }
        var noonMinutes = 720 - 4 * longitude
        var decl = 0.0
        for _ in 0..<3 {
            let n = jd(midnight.addingTimeInterval(noonMinutes * 60)) - 2451545.0
            let g = (357.529 + 0.98560028 * n).truncatingRemainder(dividingBy: 360)
            let q = (280.459 + 0.98564736 * n).truncatingRemainder(dividingBy: 360)
            let L = q + 1.915 * sinD(g) + 0.020 * sinD(2 * g)
            let e = 23.439 - 0.00000036 * n
            let ra = atan2(cosD(e) * sinD(L), cosD(L)) / rad
            decl = asin(sinD(e) * sinD(L)) / rad
            var eq = (q - ra).truncatingRemainder(dividingBy: 360)
            if eq > 180 { eq -= 360 } else if eq < -180 { eq += 360 }
            noonMinutes = 720 - 4 * longitude - eq * 4
        }
        let cosH = (sinD(altitude) - sinD(latitude) * sinD(decl)) / (cosD(latitude) * cosD(decl))
        if cosH < -1 || cosH > 1 { return nil }
        let H = acos(cosH) / rad // degrees; 1° of hour angle = 4 minutes
        let noon = midnight.addingTimeInterval(noonMinutes * 60)
        return (noon.addingTimeInterval(-H * 240), noon.addingTimeInterval(H * 240))
    }
}
