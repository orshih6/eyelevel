import AppKit
import Metal
import SceneKit
import SwiftUI
import EyeLevelCore

/// Development aid: `EyeLevel --snapshots <dir>` draws every window offscreen with
/// made-up sample data into PNGs (light and dark) and quits, so the UI can be checked
/// without the camera. Also the source of the screenshots on the project page.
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
        let book = sampleBook()
        model.today = book.summary(of: StatsBook.dayKey(Date()))
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        model.week = (0..<7).reversed().map { back in
            let d = cal.date(byAdding: .day, value: -back, to: today)!
            return (d, book.summary(of: StatsBook.dayKey(d)).percentStraight)
        }

        // SceneKit doesn't draw into the window snapshots, so the head is rendered
        // separately and shown as a picture.
        let head = HeadScene(ghost: true, body: true)
        let renderer = MTLCreateSystemDefaultDevice().map { SCNRenderer(device: $0, options: nil) }
        renderer?.scene = head.scene
        renderer?.pointOfView = head.pointOfView
        func headPicture(tilt: Double, turn: Double, pitch: Double, color: NSColor) -> NSImage? {
            head.set(tilt: tilt, turn: turn, pitch: pitch, color: color)
            guard let image = renderer?.snapshot(atTime: 0, with: CGSize(width: 624, height: 352),
                                                 antialiasingMode: .multisampling4X) else { return nil }
            image.size = NSSize(width: 312, height: 176)
            return image
        }
        let skin = NSColor(red: 0.93, green: 0.80, blue: 0.68, alpha: 1)
        let drifting = NSColor(red: 0.96, green: 0.80, blue: 0.45, alpha: 1)

        save(PanelView(model: model, head: head, headImage: headPicture(tilt: 7.4, turn: -1.2, pitch: -9, color: drifting)),
             "panel", dir)
        model.status = .straight
        model.tilt = 0.4
        model.turn = 2
        model.pitch = 1
        save(PanelView(model: model, head: head, headImage: headPicture(tilt: 0.4, turn: 2, pitch: 1, color: skin)),
             "panel-straight", dir)
        model.status = .warning
        model.cameraOn = true
        model.tilt = 9.6
        model.turn = 0.5
        model.pitch = -6
        save(PanelView(model: model, head: head, headImage: headPicture(tilt: 9.6, turn: 0.5, pitch: -6, color: .systemOrange)),
             "panel-warning", dir)
        // Settings show the defaults, not this Mac's own choices.
        let suite = UserDefaults(suiteName: "app.pagecare.eyelevel.snapshots")!
        suite.removePersistentDomain(forName: "app.pagecare.eyelevel.snapshots")
        suite.register(defaults: [Key.showAngles: true, Key.tiltThreshold: 6.0, Key.turnThreshold: 5.0,
                                  Key.delay: 3.0, Key.checkInterval: 60.0])
        for (tab, name) in [(SettingsTab.general, "settings-general"), (.detection, "settings-detection"), (.about, "settings-about")] {
            save(SettingsView(model: model, tab: tab).defaultAppStorage(suite), name, dir)
        }
        save(OnboardingView(finish: {}), "welcome", dir)
        save(ProgressView(store: StatsStore(sample: book)).frame(width: 640, height: 1060), "progress", dir)
        if let small = MenuBarHead() {
            for (name, tilt, warning, dark) in [("menubar-head", 3.0, false, true), ("menubar-head-light", 3.0, false, false),
                                                ("menubar-head-warning", 9.0, true, true)] {
                let image = small.image(tilt: tilt, turn: -1, warning: warning, dark: dark)
                if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                    try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
                }
            }
        }
        for (name, pitch) in [("head-down", -20.0), ("head-level", 0), ("head-up", 20)] {
            if let image = headPicture(tilt: 0, turn: 0, pitch: pitch, color: skin),
               let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
            }
        }
    }

    /// Four weeks that slowly get better, office hours only. Made up, not anyone's data.
    private static func sampleBook() -> StatsBook {
        var book = StatsBook()
        let cal = Calendar.current
        var seed: UInt64 = 42
        func random() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 33) / Double(UInt64(1) << 31)
        }
        let today = cal.startOfDay(for: Date())
        for back in 0..<30 {
            guard let day = cal.date(byAdding: .day, value: -back, to: today) else { continue }
            let weekday = cal.component(.weekday, from: day)
            if (weekday == 1 || weekday == 7) && back > 0 && back % 3 != 0 { continue }
            let base = 0.88 - Double(back) * 0.009
            for hour in 9..<18 where hour != 13 {
                guard let at = cal.date(bySettingHour: hour, minute: 30, second: 0, of: day) else { continue }
                let afternoonSlump = hour >= 15 ? 0.12 : 0
                let share = max(0.3, min(0.97, base - afternoonSlump + (random() - 0.5) * 0.12))
                let watched = 2400 + random() * 900
                book.record(seconds: watched * share, tilt: nil, turn: nil, at: at)
                let off = watched * (1 - share)
                book.record(seconds: off * 0.55, tilt: .right, turn: nil, at: at)
                book.record(seconds: off * 0.15, tilt: .left, turn: nil, at: at)
                book.record(seconds: off * 0.30, tilt: nil, turn: .left, at: at)
                for _ in 0..<Int(off / 400) { book.recordWarning(at: at) }
            }
        }
        return book
    }

    private static func save<V: View>(_ view: V, _ name: String, _ dir: URL) {
        for dark in [false, true] {
            let host = NSHostingView(rootView: view)
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            host.wantsLayer = true
            host.layer?.backgroundColor = (dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.97, alpha: 1)).cgColor
            let size = host.fittingSize
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                                  backing: .buffered, defer: false)
            window.appearance = host.appearance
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
