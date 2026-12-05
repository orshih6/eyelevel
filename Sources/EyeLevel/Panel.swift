import AppKit
import SceneKit
import SwiftUI
import EyeLevelCore

/// The window that opens from the menu-bar icon.
struct PanelView: View {
    @ObservedObject var model: AppModel
    let head: HeadScene
    /// A still picture in place of the live head (for `--snapshots`).
    var headImage: NSImage?

    var body: some View {
        VStack(spacing: 12) {
            header
            headCard
            HStack(spacing: 10) {
                MeterCard(title: "Tilt", symbol: "level",
                          value: model.tilt, limit: model.tiltLimit, live: model.status.hasReading)
                MeterCard(title: "Turn", symbol: "arrow.left.and.right",
                          value: model.turn, limit: model.turnLimit, live: model.status.hasReading)
            }
            TodayCard(model: model)
            actions
            footer
        }
        .padding(14)
        .frame(width: 340)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text("EyeLevel").font(.system(size: 14, weight: .semibold))
                CheckLine(model: model)
            }
            Spacer()
            IconButton(symbol: model.status == .paused ? "play.fill" : "pause.fill",
                       help: model.status == .paused ? "Resume" : "Pause", action: model.togglePause)
            IconButton(symbol: "gearshape.fill", help: "Settings…", action: model.showSettings)
        }
    }

    // MARK: Head

    private var headCard: some View {
        ZStack(alignment: .bottom) {
            Group {
                if let headImage {
                    Image(nsImage: headImage).resizable().scaledToFit()
                } else {
                    HeadSceneView(head: head)
                }
            }
                .frame(height: 176)
                .opacity(model.status.hasReading ? 1 : 0.45)
                .saturation(model.status.hasReading ? 1 : 0)
            StatusChip(model: model).padding(.bottom, 10)
        }
        .overlay(alignment: .topTrailing) {
            if model.status.hasReading, let p = model.pitch {
                NodBadge(pitch: p).padding(10)
            }
        }
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LinearGradient(colors: [Color(nsColor: model.tint).opacity(0.16), Color.primary.opacity(0.03)],
                                     startPoint: .top, endPoint: .bottom))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(nsColor: model.tint).opacity(0.25), lineWidth: 1)
        )
        .animation(.easeInOut(duration: 0.3), value: model.status)
    }

    // MARK: Actions

    private var actions: some View {
        HStack(spacing: 8) {
            if model.calibrated {
                ActionButton(title: "Real straight", symbol: "arrow.uturn.backward", action: model.useRealStraight)
                    .help("Go back to eyes level and facing the camera")
            } else {
                ActionButton(title: "Set my straight", symbol: "scope", action: model.calibrate)
                    .help("Sit straight, then save that as your straight position (3 s)")
            }
            ActionButton(title: "Progress", symbol: "chart.bar.xaxis", action: model.showProgress)
        }
    }

    private var footer: some View {
        HStack {
            Label("On this Mac only · nothing saved", systemImage: "lock.shield")
                .font(.caption)
                .foregroundStyle(.tertiary)
            Spacer()
            Button("Quit", action: model.quit)
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
                .keyboardShortcut("q")
        }
        .padding(.horizontal, 2)
    }
}

private extension Status {
    var hasReading: Bool { [.straight, .drifting, .warning].contains(self) }
}

/// "Next check in 0:42" / "Camera on" with a coloured dot.
private struct CheckLine: View {
    @ObservedObject var model: AppModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 5) {
                Circle()
                    .fill(model.cameraOn ? Color.green : Color.secondary.opacity(0.5))
                    .frame(width: 6, height: 6)
                Text(text(context.date))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }

    private func text(_ now: Date) -> String {
        switch model.status {
        case .paused: return "Paused — camera off"
        case .noAccess: return "Allow the camera in System Settings"
        case .locked: return "Camera off while locked"
        case .calibrating: return "Saving your straight position"
        default: break
        }
        if model.liveMode { return "Live — camera always on" }
        if model.cameraOn { return "Checking now…" }
        guard let next = model.nextCheck else { return "Waiting" }
        let s = max(0, Int(next.timeIntervalSince(now).rounded()))
        return "Next check in \(s / 60):" + String(format: "%02d", s % 60)
    }
}

/// Head up/down, for information only: neutral colours, no limit, no warning.
private struct NodBadge: View {
    let pitch: Double

    var body: some View {
        let level = abs(pitch) < 2
        HStack(spacing: 4) {
            Image(systemName: level ? "equal" : pitch > 0 ? "arrow.up" : "arrow.down")
                .font(.system(size: 9, weight: .bold))
            Text(level ? "Level" : "\(pitch > 0 ? "Up" : "Down") \(Int(abs(pitch).rounded()))°")
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .contentTransition(.numericText())
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.regularMaterial, in: Capsule())
        .help("Head up / down. Shown only: it never warns and isn't counted in your score.")
        .animation(.snappy, value: Int(pitch.rounded()))
    }
}

private struct StatusChip: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: model.symbol)
                .foregroundStyle(Color(nsColor: model.tint))
            Text(model.headline)
                .font(.system(size: 12, weight: .semibold))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
    }
}

/// One angle: the value, and a bar with a green zone where it counts as straight.
private struct MeterCard: View {
    let title: String
    let symbol: String
    let value: Double?
    let limit: Double
    let live: Bool

    private var off: Bool { (value.map { abs($0) >= limit }) ?? false }
    private var color: Color { !live ? .secondary : off ? .orange : .green }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.5)
                Spacer()
                Text("limit \(Int(limit))°").font(.system(size: 10)).foregroundStyle(.tertiary)
            }
            .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(valueText)
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(live ? Color.primary : Color.secondary)
                    .contentTransition(.numericText())
                if let side = sideText {
                    Text(side).font(.caption).foregroundStyle(.secondary)
                }
            }
            meter
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(.snappy, value: value)
    }

    private var valueText: String {
        guard live, let v = value else { return "–" }
        return abs(v) < 1 ? "0°" : String(format: "%.0f°", abs(v))
    }

    private var sideText: String? {
        guard live, let v = value, abs(v) >= 1 else { return live && value != nil ? "level" : nil }
        return v > 0 ? "right" : "left"
    }

    private var meter: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let span = limit * 2.5
            let zone = w * limit / span
            let x = w / 2 + w / 2 * CGFloat(max(-span, min(span, value ?? 0)) / span)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule().fill(Color.green.opacity(0.35))
                    .frame(width: zone)
                    .offset(x: w / 2 - zone / 2)
                Rectangle().fill(Color.primary.opacity(0.25)).frame(width: 1, height: 10).offset(x: w / 2)
                if live && value != nil {
                    Circle()
                        .fill(color)
                        .overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: 1.5))
                        .frame(width: 11, height: 11)
                        .offset(x: x - 5.5)
                        .shadow(color: .black.opacity(0.2), radius: 1.5, y: 0.5)
                }
            }
            .frame(height: 10)
            .frame(maxHeight: .infinity)
        }
        .frame(height: 12)
    }
}

/// Today's score ring, the habit, and a small week chart.
private struct TodayCard: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 14) {
            ScoreRing(percent: model.today.percentStraight)
                .frame(width: 58, height: 58)
            VStack(alignment: .leading, spacing: 4) {
                Text("Today").font(.system(size: 13, weight: .semibold))
                Label(warningsText, systemImage: "bell.badge")
                    .font(.caption).foregroundStyle(.secondary)
                Label(habitText, systemImage: "figure.stand")
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .labelStyle(SmallIconLabel())
            Spacer(minLength: 0)
            WeekBars(week: model.week)
        }
        .padding(12)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture(perform: model.showProgress)
        .help("Show progress")
    }

    private var warningsText: String {
        let n = model.today.totals.warnings
        return "\(n) warning\(n == 1 ? "" : "s")"
    }

    private var habitText: String {
        if model.today.percentStraight == nil { return "Score after 1 min" }
        return model.today.mostly.map { "Mostly \($0)" } ?? "No strong habit"
    }
}

private struct SmallIconLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.font(.system(size: 10)).frame(width: 13)
            configuration.title
        }
    }
}

struct ScoreRing: View {
    let percent: Double?
    var lineWidth: CGFloat = 6
    var fontSize: CGFloat = 17

    private var color: Color {
        guard let p = percent else { return .secondary }
        return p >= 80 ? .green : p >= 60 ? .yellow : .orange
    }

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.08), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: CGFloat((percent ?? 0) / 100))
                .stroke(color.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: -2) {
                Text(percent.map { "\(Int($0.rounded()))" } ?? "–")
                    .font(.system(size: fontSize, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text("%").font(.system(size: fontSize * 0.53, weight: .medium)).foregroundStyle(.secondary)
            }
        }
        .animation(.easeOut(duration: 0.6), value: percent)
    }
}

private struct WeekBars: View {
    let week: [(day: Date, percent: Double?)]

    var body: some View {
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(Array(week.enumerated()), id: \.offset) { i, d in
                VStack(spacing: 3) {
                    ZStack(alignment: .bottom) {
                        Capsule().fill(Color.primary.opacity(0.07)).frame(width: 7, height: 34)
                        if let p = d.percent {
                            Capsule()
                                .fill(p >= 80 ? Color.green : p >= 60 ? Color.yellow : Color.orange)
                                .opacity(i == week.count - 1 ? 1 : 0.7)
                                .frame(width: 7, height: max(4, 34 * p / 100))
                        }
                    }
                    Text(d.day.formatted(.dateTime.weekday(.narrow)))
                        .font(.system(size: 8, weight: i == week.count - 1 ? .bold : .regular))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct IconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 28, height: 28)
                .background(Color.primary.opacity(hover ? 0.12 : 0.06), in: Circle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
    }
}

private struct ActionButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(hover ? 0.1 : 0.05),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// A SceneKit head inside SwiftUI.
struct HeadSceneView: NSViewRepresentable {
    let head: HeadScene

    func makeNSView(context: Context) -> SCNView {
        let v = SCNView()
        v.scene = head.scene
        v.pointOfView = head.pointOfView
        v.backgroundColor = .clear
        v.antialiasingMode = .multisampling4X
        v.isPlaying = true
        v.allowsCameraControl = false
        return v
    }

    func updateNSView(_ nsView: SCNView, context: Context) {}
}
