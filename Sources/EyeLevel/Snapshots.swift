import AppKit
import Metal
import SceneKit
import SwiftUI
import EyeLevelCore

/// Development aid: `EyeLevel --snapshots <dir>` draws every window offscreen with
/// sample data into PNGs and quits, so the UI can be checked without the camera.
enum Snapshots {
    static func run(into dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let model = AppModel()
        model.status = .drifting
        model.tilt = 7.4
        model.turn = -1.2
        model.pitch = -9
        model.calibrated = false
        model.nextCheck = Date().addingTimeInterval(42)
        model.today = StatsBook.summarize(sampleHour(), minimumWatched: 60)
        let cal = Calendar.current
        model.week = (0..<7).reversed().map { back in
            (cal.date(byAdding: .day, value: -back, to: Date())!, [72, 64, nil, 81, 88, 77, 83][6 - back])
        }
        let head = HeadScene(ghost: true, body: true)
        head.set(tilt: 7.4, turn: -1.2, pitch: -9, color: .systemOrange)
        save(PanelView(model: model, head: head), "panel", dir)
        model.status = .straight
        model.tilt = 0.4
        model.turn = 2
        save(PanelView(model: model, head: head), "panel-straight", dir)
        for (tab, name) in [(SettingsTab.general, "settings-general"), (.detection, "settings-detection"), (.about, "settings-about")] {
            save(SettingsView(model: model, tab: tab), name, dir)
        }
        save(OnboardingView(finish: {}), "welcome", dir)
        // The 3D head alone (SceneKit doesn't draw into the window snapshots above).
        if let device = MTLCreateSystemDefaultDevice() {
            let renderer = SCNRenderer(device: device, options: nil)
            renderer.scene = head.scene
            renderer.pointOfView = head.pointOfView
            for (name, pitch) in [("head-down", -20.0), ("head-level", 0), ("head-up", 20)] {
                head.set(tilt: 0, turn: 0, pitch: pitch, color: NSColor(red: 0.93, green: 0.80, blue: 0.68, alpha: 1))
                let image = renderer.snapshot(atTime: 0, with: CGSize(width: 260, height: 200), antialiasingMode: .multisampling4X)
                if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                    try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
                }
            }
        }
        let store = StatsStore()
        save(ProgressView(store: store).frame(width: 640, height: 900), "progress", dir)
    }

    private static func sampleHour() -> HourStats {
        var h = HourStats()
        h.straight = 3 * 3600
        h.off = 3600
        h.tiltRight = 2400
        h.turnLeft = 900
        h.tiltLeft = 300
        h.warnings = 14
        return h
    }

    private static func save<V: View>(_ view: V, _ name: String, _ dir: URL) {
        for dark in [false, true] {
            let host = NSHostingView(rootView: view)
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let size = host.fittingSize
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                                  backing: .buffered, defer: false)
            window.appearance = host.appearance
            window.backgroundColor = dark ? NSColor(white: 0.17, alpha: 1) : NSColor(white: 0.95, alpha: 1)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?
                .write(to: dir.appendingPathComponent("\(name)\(dark ? "-dark" : "").png"))
        }
    }
}
