import AppKit
import Charts
import SwiftUI
import EyeLevelCore

/// Keeps the daily counts in ~/Library/Application Support/EyeLevel/stats.json.
final class StatsStore: ObservableObject {
    @Published private(set) var book = StatsBook()
    private var pending = StatsBook()
    private var dirty = false
    private let url: URL?

    /// Fixed numbers, never read from or written to disk (for `--snapshots`).
    init(sample: StatsBook) {
        url = nil
        book = sample
        pending = sample
    }

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EyeLevel", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("stats.json")
        self.url = url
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
        guard dirty, let url else { return }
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
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Progress"
            w.titlebarAppearsTransparent = true
            w.toolbarStyle = .unified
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
            VStack(alignment: .leading, spacing: 16) {
                header
                Card { dailyChart }
                Card { hourlyChart }
                Card { breakdown }
            }
            .padding(.horizontal, 24)
            .padding(.top, 36)
            .padding(.bottom, 24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 560, minHeight: 560)
    }

    private var header: some View {
        let s = store.book.summary(of: StatsBook.dayKey(Date()))
        let yesterday = calendar.date(byAdding: .day, value: -1, to: Date()).map {
            store.book.summary(of: StatsBook.dayKey($0)).percentStraight
        } ?? nil
        return HStack(spacing: 20) {
            ScoreRing(percent: s.percentStraight, lineWidth: 12, fontSize: 38)
                .frame(width: 124, height: 124)
                .padding(4)
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Today").font(.title2.weight(.bold))
                    Text(s.percentStraight == nil ? "Not enough time at the laptop yet." : "of your time with the head straight")
                        .foregroundStyle(.secondary)
                }
                if let t = s.percentStraight, let y = yesterday {
                    let diff = Int((t - y).rounded())
                    Label(diff == 0 ? "Same as yesterday" : "\(diff > 0 ? "+" : "")\(diff) points vs yesterday",
                          systemImage: diff > 0 ? "arrow.up.right" : diff < 0 ? "arrow.down.right" : "equal")
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background((diff > 0 ? Color.green : diff < 0 ? Color.orange : Color.secondary).opacity(0.15), in: Capsule())
                        .foregroundStyle(diff > 0 ? Color.green : diff < 0 ? Color.orange : Color.secondary)
                }
                HStack(spacing: 10) {
                    Tile(symbol: "clock", color: .blue, value: duration(s.totals.watched), label: "at the laptop")
                    Tile(symbol: "bell.badge", color: .orange, value: "\(s.totals.warnings)", label: "warnings")
                    Tile(symbol: "figure.stand", color: .purple, value: s.mostly.map { $0.capitalized } ?? "—", label: "habit")
                }
            }
        }
    }

    private var dailyChart: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Every day", systemImage: "calendar").font(.headline)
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
                        .foregroundStyle((p >= 80 ? Color.green : p >= 60 ? Color.yellow : Color.orange)
                            .opacity(calendar.isDate(day.date, inSameDayAs: chosenDay) ? 1 : 0.45).gradient)
                        .cornerRadius(4)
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
            Label(calendar.isDateInToday(chosenDay) ? "Today, hour by hour"
                 : chosenDay.formatted(.dateTime.weekday(.wide).day().month(.wide)) + ", hour by hour",
                  systemImage: "clock")
                .font(.headline)
            if hours.isEmpty {
                Text("Nothing recorded on this day.").foregroundStyle(.secondary).frame(height: 60)
            } else {
                Chart(hours) { h in
                    BarMark(x: .value("Hour", h.hour), y: .value("% straight", h.percent), width: .fixed(14))
                        .foregroundStyle((h.percent >= 80 ? Color.green : h.percent >= 60 ? Color.yellow : Color.orange).gradient)
                        .cornerRadius(3)
                }
                .chartXScale(domain: -0.5...23.5)
                .chartXAxis { AxisMarks(values: Array(stride(from: 3, through: 21, by: 3))) { value in AxisValueLabel(anchor: .top) { Text("\(value.as(Int.self) ?? 0):00") } } }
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
        return VStack(alignment: .leading, spacing: 10) {
            Label("Where the time went", systemImage: "chart.pie").font(.headline)
            BreakdownRow(symbol: "checkmark.circle.fill", color: .green, label: "Straight", seconds: t.straight, of: t.watched)
            BreakdownRow(symbol: "arrow.up.right", color: .orange, label: "Tilted right", seconds: t.tiltRight, of: t.watched)
            BreakdownRow(symbol: "arrow.up.left", color: .orange, label: "Tilted left", seconds: t.tiltLeft, of: t.watched)
            BreakdownRow(symbol: "arrow.turn.up.right", color: .indigo, label: "Turned right", seconds: t.turnRight, of: t.watched)
            BreakdownRow(symbol: "arrow.turn.up.left", color: .indigo, label: "Turned left", seconds: t.turnLeft, of: t.watched)
            Divider()
            HStack {
                Label("At the laptop", systemImage: "laptopcomputer").foregroundStyle(.secondary)
                Spacer()
                Text(duration(t.watched)).monospacedDigit()
            }
            HStack {
                Label("Warnings", systemImage: "bell.badge").foregroundStyle(.secondary)
                Spacer()
                Text("\(t.warnings)").monospacedDigit()
            }
            Text("Tilt and turn can happen at the same time, so they can add up to more than the time off-straight.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

func duration(_ seconds: Double) -> String {
    let minutes = Int((seconds / 60).rounded())
    if minutes < 60 { return "\(minutes) min" }
    return "\(minutes / 60) h \(minutes % 60) min"
}

private struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
    }
}

private struct Tile: View {
    let symbol: String
    let color: Color
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: symbol).foregroundStyle(color).font(.system(size: 13, weight: .semibold))
            Text(value).font(.system(.body, design: .rounded).weight(.semibold)).monospacedDigit().lineLimit(1)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(width: 118, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
    }
}

private struct BreakdownRow: View {
    let symbol: String
    let color: Color
    let label: String
    let seconds: Double
    let of: Double

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(color.gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            Text(label).frame(width: 96, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.07))
                    Capsule().fill(color.gradient)
                        .frame(width: of > 0 ? max(seconds > 0 ? 4 : 0, geo.size.width * seconds / of) : 0)
                }
            }
            .frame(height: 8)
            Text(duration(seconds)).monospacedDigit().foregroundStyle(.secondary).frame(width: 84, alignment: .trailing)
        }
    }
}
