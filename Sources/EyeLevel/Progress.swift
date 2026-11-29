import AppKit
import Charts
import SwiftUI
import EyeLevelCore

/// Keeps the daily counts in ~/Library/Application Support/EyeLevel/stats.json.
final class StatsStore: ObservableObject {
    @Published private(set) var book = StatsBook()
    private var pending = StatsBook()
    private var dirty = false
    private let url: URL

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EyeLevel", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("stats.json")
        if let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode(StatsBook.self, from: data) {
            pending = saved
            book = saved
        }
        // Publish to the window every few seconds, write to disk every minute.
        Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.publish() }
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.save() }
    }

    var today: DaySummary { pending.summary(of: StatsBook.dayKey(Date())) }

    func record(seconds: Double, tilt: Side?, turn: Side?) {
        pending.record(seconds: seconds, tilt: tilt, turn: turn, at: Date())
        dirty = true
    }

    func recordWarning() {
        pending.recordWarning(at: Date())
        dirty = true
    }

    func publish() {
        if book != pending { book = pending }
    }

    func save() {
        publish()
        guard dirty else { return }
        pending.prune(before: Date())
        if let data = try? JSONEncoder().encode(pending) {
            try? data.write(to: url, options: .atomic)
            dirty = false
        }
    }
}

/// The "Progress" window.
final class ProgressWindow {
    private var window: NSWindow?
    private let store: StatsStore

    init(store: StatsStore) { self.store = store }

    func show() {
        store.publish()
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 820),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
            w.title = "EyeLevel — Progress"
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: ProgressView(store: store))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct DayPoint: Identifiable {
    let date: Date
    let key: String
    let summary: DaySummary
    var id: String { key }
}

private struct HourPoint: Identifiable {
    let hour: Int
    let percent: Double
    let minutes: Double
    var id: Int { hour }
}

struct ProgressView: View {
    @ObservedObject var store: StatsStore
    @State private var range = 7
    @State private var selected: Date?

    private var calendar: Calendar { .current }

    private var days: [DayPoint] {
        let today = calendar.startOfDay(for: Date())
        return (0..<range).reversed().compactMap { back in
            guard let d = calendar.date(byAdding: .day, value: -back, to: today) else { return nil }
            let key = StatsBook.dayKey(d)
            return DayPoint(date: d, key: key, summary: store.book.summary(of: key))
        }
    }

    /// Always the whole range, so a single day of data is not one giant bar.
    private var dayDomain: ClosedRange<Date> {
        let first = days.first!.date
        let end = calendar.date(byAdding: .day, value: 1, to: days.last!.date)!
        return first...end
    }

    private var chosenDay: Date {
        calendar.startOfDay(for: selected ?? Date())
    }

    private var chosenKey: String { StatsBook.dayKey(chosenDay) }

    private var hours: [HourPoint] {
        store.book.hours(of: chosenKey).enumerated().compactMap { hour, h in
            guard h.watched >= 30 else { return nil }
            return HourPoint(hour: hour, percent: h.straight / h.watched * 100, minutes: h.watched / 60)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                dailyChart
                hourlyChart
                breakdown
            }
            .padding(24)
        }
        .frame(minWidth: 560, minHeight: 560)
    }

    private var header: some View {
        let s = store.book.summary(of: StatsBook.dayKey(Date()))
        let yesterday = calendar.date(byAdding: .day, value: -1, to: Date()).map {
            store.book.summary(of: StatsBook.dayKey($0)).percentStraight
        } ?? nil
        return VStack(alignment: .leading, spacing: 6) {
            Text("Today").font(.headline).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(s.percentStraight.map { "\(Int($0.rounded()))%" } ?? "—")
                    .font(.system(size: 48, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text("straight").font(.title2).foregroundStyle(.secondary)
                if let t = s.percentStraight, let y = yesterday {
                    let diff = Int((t - y).rounded())
                    Text(diff == 0 ? "same as yesterday" : "\(diff > 0 ? "+" : "")\(diff) vs yesterday")
                        .font(.callout)
                        .foregroundStyle(diff > 0 ? .green : diff < 0 ? .orange : .secondary)
                }
            }
            Text(detail(s)).foregroundStyle(.secondary)
        }
    }

    private var dailyChart: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Every day").font(.headline)
                Spacer()
                Picker("", selection: $range) {
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                }
                .pickerStyle(.segmented)
                .frame(width: 160)
            }
            Chart(days) { day in
                if let p = day.summary.percentStraight {
                    BarMark(x: .value("Day", day.date, unit: .day), y: .value("% straight", p))
                        .foregroundStyle(calendar.isDate(day.date, inSameDayAs: chosenDay) ? Color.accentColor : Color.accentColor.opacity(0.45))
                        .annotation(position: .top) {
                            if range == 7 { Text("\(Int(p.rounded()))%").font(.caption2).foregroundStyle(.secondary) }
                        }
                }
            }
            .chartXScale(domain: dayDomain)
            .chartYScale(domain: 0...100)
            .chartYAxis { AxisMarks(values: [0, 25, 50, 75, 100]) { value in AxisGridLine(); AxisValueLabel { Text("\(value.as(Int.self) ?? 0)%") } } }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: range == 7 ? 1 : 5)) { _ in
                    AxisValueLabel(format: range == 7 ? .dateTime.weekday(.abbreviated) : .dateTime.day().month(.abbreviated), centered: true)
                }
            }
            .chartXSelection(value: $selected)
            .frame(height: 180)
            Text("Click a day to see its hours below.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var hourlyChart: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(calendar.isDateInToday(chosenDay) ? "Today, hour by hour"
                 : chosenDay.formatted(.dateTime.weekday(.wide).day().month(.wide)) + ", hour by hour")
                .font(.headline)
            if hours.isEmpty {
                Text("Nothing recorded on this day.").foregroundStyle(.secondary).frame(height: 60)
            } else {
                Chart(hours) { h in
                    BarMark(x: .value("Hour", h.hour), y: .value("% straight", h.percent), width: .ratio(0.8))
                        .foregroundStyle(h.percent >= 80 ? Color.green : h.percent >= 60 ? Color.yellow : Color.orange)
                }
                .chartXScale(domain: -0.5...23.5)
                .chartXAxis { AxisMarks(values: Array(stride(from: 0, through: 23, by: 3))) { value in AxisValueLabel { Text("\(value.as(Int.self) ?? 0):00") } } }
                .chartYScale(domain: 0...100)
                .chartYAxis { AxisMarks(values: [0, 50, 100]) { value in AxisGridLine(); AxisValueLabel { Text("\(value.as(Int.self) ?? 0)%") } } }
                .frame(height: 150)
                if let worst = hours.filter({ $0.minutes >= 10 }).min(by: { $0.percent < $1.percent }), worst.percent < 80 {
                    Text("Worst hour: \(worst.hour):00–\(worst.hour + 1):00, \(Int(worst.percent.rounded()))% straight.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var breakdown: some View {
        let s = store.book.summary(of: chosenKey)
        let t = s.totals
        return VStack(alignment: .leading, spacing: 8) {
            Text("Where the time went").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                row("At the laptop", t.watched)
                row("Straight", t.straight)
                row("Tilted right", t.tiltRight)
                row("Tilted left", t.tiltLeft)
                row("Turned right", t.turnRight)
                row("Turned left", t.turnLeft)
                GridRow {
                    Text("Warnings").foregroundStyle(.secondary)
                    Text("\(t.warnings)").monospacedDigit()
                }
            }
            Text("Tilt and turn can happen at the same time, so they can add up to more than the time off-straight.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func row(_ label: String, _ seconds: Double) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(duration(seconds)).monospacedDigit()
        }
    }

    private func detail(_ s: DaySummary) -> String {
        guard s.percentStraight != nil else { return "Not enough time at the laptop yet today." }
        var parts = ["\(duration(s.totals.watched)) at the laptop", "\(s.totals.warnings) warning\(s.totals.warnings == 1 ? "" : "s")"]
        if let m = s.mostly { parts.append("mostly \(m)") }
        return parts.joined(separator: " · ")
    }
}

func duration(_ seconds: Double) -> String {
    let minutes = Int((seconds / 60).rounded())
    if minutes < 60 { return "\(minutes) min" }
    return "\(minutes / 60) h \(minutes % 60) min"
}
