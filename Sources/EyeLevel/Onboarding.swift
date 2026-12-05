import AppKit
import AVFoundation
import ServiceManagement
import SwiftUI

/// Shown on first launch: what the app does, why it needs the camera, then the
/// camera prompt.
final class OnboardingWindow {
    private var window: NSWindow?

    /// `done` is called once, after the camera question was answered.
    func show(done: @escaping () -> Void) {
        let view = OnboardingView { [weak self] in
            self?.window?.close()
            self?.window = nil
            done()
        }
        let host = NSHostingController(rootView: view)
        host.sizingOptions = .preferredContentSize
        let w = NSWindow(contentViewController: host)
        w.styleMask = [.titled, .closable, .fullSizeContentView]
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.center()
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }
}

struct OnboardingView: View {
    let finish: () -> Void
    @State private var openAtLogin = true

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 104, height: 104)
                .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
                .padding(.top, 34)
            Text("Welcome to EyeLevel")
                .font(.system(size: 26, weight: .bold))
                .padding(.top, 10)
            Text("Break the habit of working with your head crooked.")
                .font(.title3)
                .foregroundStyle(.secondary)
                .padding(.top, 4)

            VStack(alignment: .leading, spacing: 18) {
                Feature(symbol: "camera.aperture", color: .green, title: "A quick look, not a camera that's always on",
                        text: "Once a minute the camera opens for about 2 seconds. The green light shows only then.")
                Feature(symbol: "level", color: .teal, title: "Tilt and turn",
                        text: "It notices when your head leans toward a shoulder or points to one side.")
                Feature(symbol: "bell.badge", color: .orange, title: "A quiet banner",
                        text: "No sound, no pop-up to click. It goes away as soon as you sit straight.")
                Feature(symbol: "lock.shield", color: .blue, title: "Private by design",
                        text: "Frames are read on this Mac and dropped. Only daily numbers are kept.")
            }
            .padding(.horizontal, 44)
            .padding(.top, 28)

            Spacer(minLength: 24)

            VStack(spacing: 12) {
                Toggle("Open EyeLevel at login", isOn: $openAtLogin)
                    .toggleStyle(.checkbox)
                Button(action: start) {
                    Text("Allow Camera & Start")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 240)
                        .padding(.vertical, 4)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                Text("EyeLevel lives in the menu bar — look for the little head at the top right.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.bottom, 28)
        }
        .frame(width: 520, height: 640)
    }

    private func start() {
        if openAtLogin { try? SMAppService.mainApp.register() }
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { _ in DispatchQueue.main.async(execute: finish) }
        } else {
            finish()
        }
    }
}

private struct Feature: View {
    let symbol: String
    let color: Color
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(color.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
