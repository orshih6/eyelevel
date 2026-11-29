import Foundation

public enum Side: String, Codable { case left, right }

/// Seconds counted in one hour of one day. Only numbers: no images are kept.
public struct HourStats: Codable, Equatable {
    /// Face in view, head within both limits.
    public var straight: Double = 0
    /// Face in view, tilt or turn (or both) past its limit.
    public var off: Double = 0
    public var tiltLeft: Double = 0
    public var tiltRight: Double = 0
    public var turnLeft: Double = 0
    public var turnRight: Double = 0
    public var warnings: Int = 0

    public init() {}

    public var watched: Double { straight + off }

    public static func + (a: HourStats, b: HourStats) -> HourStats {
        var r = HourStats()
        r.straight = a.straight + b.straight
        r.off = a.off + b.off
        r.tiltLeft = a.tiltLeft + b.tiltLeft
        r.tiltRight = a.tiltRight + b.tiltRight
        r.turnLeft = a.turnLeft + b.turnLeft
        r.turnRight = a.turnRight + b.turnRight
        r.warnings = a.warnings + b.warnings
        return r
    }
}

public struct DaySummary: Equatable {
    public var totals: HourStats
    /// 0...100, nil when there was too little time at the laptop to say.
    public var percentStraight: Double?
    /// e.g. "tilted right", when one habit takes a noticeable share of the time.
    public var mostly: String?
}

/// Per-day, per-hour counts, kept for a year.
public struct StatsBook: Codable, Equatable {
    /// "yyyy-MM-dd" (local) → "0"..."23" → counts.
    public var days: [String: [String: HourStats]] = [:]

    public init() {}

    public static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    public mutating func record(seconds: Double, tilt: Side?, turn: Side?, at date: Date,
                                calendar: Calendar = .current) {
        guard seconds > 0 else { return }
        update(date, calendar) { h in
            if tilt == nil && turn == nil { h.straight += seconds } else { h.off += seconds }
            switch tilt {
            case .left: h.tiltLeft += seconds
            case .right: h.tiltRight += seconds
            case nil: break
            }
            switch turn {
            case .left: h.turnLeft += seconds
            case .right: h.turnRight += seconds
            case nil: break
            }
        }
    }

    public mutating func recordWarning(at date: Date, calendar: Calendar = .current) {
        update(date, calendar) { $0.warnings += 1 }
    }

    private mutating func update(_ date: Date, _ calendar: Calendar, _ change: (inout HourStats) -> Void) {
        let day = Self.dayKey(date, calendar: calendar)
        let hour = String(calendar.component(.hour, from: date))
        var hours = days[day] ?? [:]
        var h = hours[hour] ?? HourStats()
        change(&h)
        hours[hour] = h
        days[day] = hours
    }

    /// Counts for each hour 0...23 of a day (zeros where nothing was recorded).
    public func hours(of day: String) -> [HourStats] {
        let hours = days[day] ?? [:]
        return (0..<24).map { hours[String($0)] ?? HourStats() }
    }

    public func summary(of day: String, minimumWatched: Double = 60) -> DaySummary {
        let totals = hours(of: day).reduce(HourStats(), +)
        return Self.summarize(totals, minimumWatched: minimumWatched)
    }

    public static func summarize(_ totals: HourStats, minimumWatched: Double = 60) -> DaySummary {
        guard totals.watched >= minimumWatched else {
            return DaySummary(totals: totals, percentStraight: nil, mostly: nil)
        }
        let percent = totals.straight / totals.watched * 100
        let habits: [(String, Double)] = [
            ("tilted left", totals.tiltLeft), ("tilted right", totals.tiltRight),
            ("turned left", totals.turnLeft), ("turned right", totals.turnRight),
        ]
        let top = habits.max { $0.1 < $1.1 }!
        let mostly = top.1 >= totals.watched * 0.05 ? top.0 : nil
        return DaySummary(totals: totals, percentStraight: percent, mostly: mostly)
    }

    /// Drops days older than `keepDays`.
    public mutating func prune(before date: Date, keepDays: Int = 366, calendar: Calendar = .current) {
        guard let cutoff = calendar.date(byAdding: .day, value: -keepDays, to: date) else { return }
        let cutoffKey = Self.dayKey(cutoff, calendar: calendar)
        days = days.filter { $0.key >= cutoffKey }
    }
}
