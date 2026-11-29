import AppKit
import ServiceManagement
import EyeLevelCore

private enum Key {
    static let baseline = "baseline"
    static let threshold = "threshold"
    static let delay = "delay"
    static let flip = "flipDirection"
    static let paused = "paused"
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let defaults = UserDefaults.standard
    private let camera = EyeCamera()
    private let banner = Banner()
    private let tracker = TiltTracker()
    private var statusItem: NSStatusItem!
    private let stateItem = NSMenuItem(title: "Starting…", action: nil, keyEquivalent: "")
    private let pauseItem = NSMenuItem(title: "Pause", action: #selector(togglePause), keyEquivalent: "p")
    private let flipItem = NSMenuItem(title: "Swap left / right", action: #selector(toggleFlip), keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Open at login", action: #selector(toggleLogin), keyEquivalent: "")
    private let thresholdMenu = NSMenu()
    private let delayMenu = NSMenu()

    private var hasAccess = false
    private var suspended = false          // screen locked or asleep
    private var calibrationSamples: [Double]?
    private var noticeTimer: Timer?

    private var paused: Bool {
        get { defaults.bool(forKey: Key.paused) }
        set { defaults.set(newValue, forKey: Key.paused) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: [Key.threshold: 6.0, Key.delay: 3.0])
        tracker.config.threshold = defaults.double(forKey: Key.threshold)
        tracker.config.delay = defaults.double(forKey: Key.delay)
        tracker.baseline = defaults.double(forKey: Key.baseline)

        buildMenu()
        watchScreenLock()
        camera.onAngle = { [weak self] angle in DispatchQueue.main.async { self?.handle(angle) } }

        EyeCamera.requestAccess { [weak self] ok in
            guard let self else { return }
            hasAccess = ok
            refreshCamera()
            if !ok {
                notice("Camera access is off: System Settings → Privacy → Camera", symbol: "video.slash",
                       tint: .systemRed, seconds: 8)
            } else if defaults.object(forKey: Key.baseline) == nil && !paused {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.calibrate() }
            }
            refreshUI(nil)
        }
    }

    // MARK: Readings

    private func handle(_ angle: Double?) {
        guard !paused, !suspended else { return }
        if calibrationSamples != nil {
            if let angle { calibrationSamples!.append(angle) }
            return
        }
        let reading = tracker.update(rawAngle: angle, at: Date())
        if reading.warning, let rel = reading.relative {
            banner.show("Head tilted \(direction(rel)) \(Int(abs(rel).rounded()))° — straighten up",
                        symbol: "exclamationmark.triangle.fill")
        } else if noticeTimer == nil {
            banner.hide()
        }
        refreshUI(reading)
    }

    private func direction(_ rel: Double) -> String {
        // Unmirrored camera frame: positive means the person's right eye is lower.
        let right = rel > 0
        return (right != defaults.bool(forKey: Key.flip)) ? "right" : "left"
    }

    // MARK: Calibration

    @objc private func calibrate() {
        guard hasAccess else { return }
        if paused { paused = false; refreshCamera() }
        tracker.reset()
        calibrationSamples = []
        notice("Sit straight and look at the screen…", symbol: "scope", tint: .systemBlue, seconds: nil)
        refreshUI(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in self?.finishCalibration() }
    }

    private func finishCalibration() {
        guard let samples = calibrationSamples else { return }
        calibrationSamples = nil
        // Drop the first readings while the person settles.
        if let baseline = calibrationBaseline(Array(samples.dropFirst(samples.count / 4))) {
            tracker.baseline = baseline
            defaults.set(baseline, forKey: Key.baseline)
            notice("Calibrated — this is your straight position", symbol: "checkmark.circle.fill",
                   tint: .systemGreen, seconds: 2)
        } else {
            notice("Couldn't see your face — try Recalibrate from the menu", symbol: "face.dashed",
                   tint: .systemRed, seconds: 5)
        }
        refreshUI(nil)
    }

    private func notice(_ text: String, symbol: String, tint: NSColor, seconds: TimeInterval?) {
        noticeTimer?.invalidate()
        noticeTimer = nil
        banner.show(text, symbol: symbol, tint: tint)
        guard let seconds else {
            noticeTimer = Timer(timeInterval: 3600, repeats: false) { _ in }  // held until replaced
            return
        }
        noticeTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            self?.noticeTimer = nil
            self?.banner.hide()
        }
    }

    // MARK: Camera on/off

    private func refreshCamera() {
        if hasAccess && !paused && !suspended {
            camera.start()
        } else {
            camera.stop()
            tracker.reset()
            if noticeTimer == nil { banner.hide() }
        }
    }

    private func watchScreenLock() {
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            self?.setSuspended(true)
        }
        dnc.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            self?.setSuspended(false)
        }
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.setSuspended(true) }
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.setSuspended(false) }
        }
    }

    private func setSuspended(_ value: Bool) {
        guard suspended != value else { return }
        suspended = value
        refreshCamera()
        refreshUI(nil)
    }

    // MARK: Menu

    private func buildMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        stateItem.isEnabled = false
        menu.addItem(stateItem)
        menu.addItem(.separator())
        pauseItem.target = self
        menu.addItem(pauseItem)
        let cal = NSMenuItem(title: "Recalibrate (sit straight)", action: #selector(calibrate), keyEquivalent: "r")
        cal.target = self
        menu.addItem(cal)
        menu.addItem(.separator())

        for degrees in [4.0, 6.0, 8.0, 10.0] {
            let item = NSMenuItem(title: "\(Int(degrees))°", action: #selector(pickThreshold(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = degrees
            thresholdMenu.addItem(item)
        }
        let thresholdItem = NSMenuItem(title: "Warn when tilted more than", action: nil, keyEquivalent: "")
        thresholdItem.submenu = thresholdMenu
        menu.addItem(thresholdItem)

        for seconds in [1.0, 3.0, 5.0, 10.0] {
            let item = NSMenuItem(title: "\(Int(seconds)) s", action: #selector(pickDelay(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = seconds
            delayMenu.addItem(item)
        }
        let delayItem = NSMenuItem(title: "Warn after", action: nil, keyEquivalent: "")
        delayItem.submenu = delayMenu
        menu.addItem(delayItem)

        flipItem.target = self
        menu.addItem(flipItem)
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit EyeLevel", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
        refreshUI(nil)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        pauseItem.title = paused ? "Resume" : "Pause"
        flipItem.state = defaults.bool(forKey: Key.flip) ? .on : .off
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        for item in thresholdMenu.items { item.state = (item.representedObject as? Double) == tracker.config.threshold ? .on : .off }
        for item in delayMenu.items { item.state = (item.representedObject as? Double) == tracker.config.delay ? .on : .off }
    }

    private func refreshUI(_ reading: TiltReading?) {
        let symbol: String
        let text: String
        if !hasAccess {
            (symbol, text) = ("video.slash", "No camera access")
        } else if paused {
            (symbol, text) = ("pause.circle", "Paused")
        } else if suspended {
            (symbol, text) = ("moon.zzz", "Screen locked — camera off")
        } else if calibrationSamples != nil {
            (symbol, text) = ("scope", "Calibrating…")
        } else if let reading, let rel = reading.relative {
            symbol = reading.warning ? "exclamationmark.triangle.fill" : "face.smiling"
            text = abs(rel) < 1 ? "Straight" : "Tilted \(direction(rel)) \(String(format: "%.1f", abs(rel)))°"
        } else {
            (symbol, text) = ("face.dashed", "No face in view")
        }
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "EyeLevel")
        stateItem.title = text
    }

    @objc private func togglePause() {
        paused.toggle()
        if paused { calibrationSamples = nil; noticeTimer?.invalidate(); noticeTimer = nil }
        refreshCamera()
        refreshUI(nil)
    }

    @objc private func toggleFlip() {
        defaults.set(!defaults.bool(forKey: Key.flip), forKey: Key.flip)
    }

    @objc private func pickThreshold(_ sender: NSMenuItem) {
        guard let v = sender.representedObject as? Double else { return }
        tracker.config.threshold = v
        defaults.set(v, forKey: Key.threshold)
    }

    @objc private func pickDelay(_ sender: NSMenuItem) {
        guard let v = sender.representedObject as? Double else { return }
        tracker.config.delay = v
        defaults.set(v, forKey: Key.delay)
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            notice("Couldn't change login item: \(error.localizedDescription)", symbol: "xmark.octagon",
                   tint: .systemRed, seconds: 5)
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
