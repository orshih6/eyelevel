import AppKit
import ServiceManagement
import SwiftUI

/// The Settings window (⌘, from the panel's gear).
final class SettingsWindow {
    private var window: NSWindow?
    private let model: AppModel

    init(model: AppModel) { self.model = model }

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView(model: model))
            host.sizingOptions = .preferredContentSize
            let w = NSWindow(contentViewController: host)
            w.title = "EyeLevel Settings"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

enum SettingsTab: Hashable { case general, detection, about }

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State var tab = SettingsTab.general

    var body: some View {
        TabView(selection: $tab) {
            GeneralPane(model: model)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)
            DetectionPane(model: model)
                .tabItem { Label("Detection", systemImage: "face.smiling") }
                .tag(SettingsTab.detection)
            AboutPane()
                .tabItem { Label("About", systemImage: "info.circle") }
                .tag(SettingsTab.about)
        }
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A row title with a coloured icon tile, like System Settings.
struct SettingLabel: View {
    let title: String
    var subtitle: String?
    let symbol: String
    let color: Color

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(color.gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

private struct GeneralPane: View {
    @ObservedObject var model: AppModel
    @AppStorage(Key.checkInterval) private var interval = 60.0
    @AppStorage(Key.showAngles) private var showAngles = true
    @AppStorage(Key.paused) private var paused = false
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { openAtLogin }, set: setLogin)) {
                    SettingLabel(title: "Open at login", symbol: "power", color: .gray)
                }
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
                Toggle(isOn: $showAngles) {
                    SettingLabel(title: "Show angles in the menu bar", subtitle: "e.g. “tilt R3°  turn L1°” next to the head",
                                 symbol: "menubar.rectangle", color: .blue)
                }
            }
            Section {
                Picker(selection: $interval) {
                    Text("Every 30 seconds").tag(30.0)
                    Text("Every minute").tag(60.0)
                    Text("Every 2 minutes").tag(120.0)
                    Text("Every 5 minutes").tag(300.0)
                    Divider()
                    Text("Live (camera always on)").tag(0.0)
                } label: {
                    SettingLabel(title: "Check", subtitle: interval == 0
                                 ? "The green camera light stays on; uses about 25% of one core."
                                 : "The camera opens for about 2 seconds, then closes.",
                                 symbol: "camera.fill", color: .green)
                }
                Toggle(isOn: Binding(get: { paused }, set: { _ in model.togglePause() })) {
                    SettingLabel(title: "Pause", subtitle: "Camera stays off until you resume.",
                                 symbol: "pause.fill", color: .orange)
                }
            } header: {
                Text("Camera")
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = error.localizedDescription
        }
        openAtLogin = SMAppService.mainApp.status == .enabled
    }
}

private struct DetectionPane: View {
    @ObservedObject var model: AppModel
    @AppStorage(Key.tiltThreshold) private var tiltLimit = 6.0
    @AppStorage(Key.turnThreshold) private var turnLimit = 5.0
    @AppStorage(Key.delay) private var delay = 3.0
    @AppStorage(Key.flip) private var flipped = false

    var body: some View {
        Form {
            Section {
                LimitRow(title: "Tilt", subtitle: "Head leaning toward a shoulder", symbol: "level",
                         color: .teal, value: $tiltLimit)
                LimitRow(title: "Turn", subtitle: "Head pointing to one side", symbol: "arrow.left.and.right",
                         color: .indigo, value: $turnLimit)
                Picker(selection: $delay) {
                    Text("1 second").tag(1.0)
                    Text("3 seconds").tag(3.0)
                    Text("5 seconds").tag(5.0)
                    Text("10 seconds").tag(10.0)
                } label: {
                    SettingLabel(title: "Warn after", subtitle: "How long it has to last before the banner shows.",
                                 symbol: "timer", color: .orange)
                }
            } header: {
                Text("Warn when")
            }
            Section {
                HStack {
                    SettingLabel(title: model.calibrated ? "Your own position" : "Real straight",
                                 subtitle: model.calibrated
                                     ? "Saved from how you sat. Use this if the Mac sits off to your side."
                                     : "Eyes level and nose pointing at the camera.",
                                 symbol: "scope", color: .blue)
                    Spacer()
                    if model.calibrated {
                        Button("Use real straight", action: model.useRealStraight)
                    }
                    Button(model.calibrated ? "Save again…" : "Use my position…", action: model.calibrate)
                }
                Toggle(isOn: $flipped) {
                    SettingLabel(title: "Swap left and right", subtitle: "If the banner names the wrong side.",
                                 symbol: "arrow.left.arrow.right", color: .gray)
                }
            } header: {
                Text("Straight means")
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }
}

private struct LimitRow: View {
    let title: String
    let subtitle: String
    let symbol: String
    let color: Color
    @Binding var value: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SettingLabel(title: title, subtitle: subtitle, symbol: symbol, color: color)
                Spacer()
                Text("\(Int(value))°")
                    .font(.system(.body, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .frame(width: 40, alignment: .trailing)
            }
            Slider(value: $value, in: 2...15, step: 1) {
                EmptyView()
            } minimumValueLabel: {
                Text("Strict").font(.caption2).foregroundStyle(.secondary)
            } maximumValueLabel: {
                Text("Relaxed").font(.caption2).foregroundStyle(.secondary)
            }
            .labelsHidden()
            .padding(.leading, 34)
        }
    }
}

private struct AboutPane: View {
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            VStack(spacing: 2) {
                Text("EyeLevel").font(.title2.weight(.semibold))
                Text("Version \(version)").font(.callout).foregroundStyle(.secondary)
            }
            Text("Keeps your head level while you work. A short look through the camera once a minute, a quiet banner when your head stays tilted or turned.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 360)
            VStack(alignment: .leading, spacing: 8) {
                PrivacyRow(symbol: "cpu", text: "Analysed on this Mac with Apple’s Vision framework")
                PrivacyRow(symbol: "photo.badge.checkmark", text: "No picture is ever saved or sent")
                PrivacyRow(symbol: "chart.bar", text: "Only numbers are kept, for a year")
            }
            .padding(14)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
            HStack(spacing: 16) {
                Link("GitHub", destination: URL(string: "https://github.com/orshih6/eyelevel")!)
                Text("MIT License").foregroundStyle(.secondary)
            }
            .font(.callout)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }
}

struct PrivacyRow: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.tint).frame(width: 20)
            Text(text)
        }
    }
}
