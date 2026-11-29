import AppKit
import ServiceManagement
import EyeLevelCore

private enum Key {
    static let tiltBaseline = "tiltBaseline"
    static let turnBaseline = "turnBaseline"
    static let tiltThreshold = "threshold"
    static let turnThreshold = "turnThreshold"
    static let delay = "delay"
    static let flip = "flipDirection"
    static let paused = "paused"
    static let showAngles = "showAngles"
    static let legacyBaseline = "baseline"
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let defaults = UserDefaults.standard
    private let camera = EyeCamera()
    private let banner = Banner()
    /// Lean towards a shoulder.
    private let tilt = TiltTracker()
    /// Head turned to the side.
    private let turn = TiltTracker()
    private let stats = StatsStore()
    private lazy var progressWindow = ProgressWindow(store: stats)
    private let todayItem = NSMenuItem(title: "Today: —", action: nil, keyEquivalent: "")
    private let mostlyItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private var lastSample: Date?
    private let menuBarHead = MenuBarHead()
    private let headView = MenuHeadView()
    private var wasWarning = false
    private var statusItem: NSStatusItem!
    private let tiltStateItem = NSMenuItem(title: "Starting…", action: nil, keyEquivalent: "")
    private let turnStateItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let pauseItem = NSMenuItem(title: "Pause", action: #selector(togglePause), keyEquivalent: "p")
    private let realStraightItem = NSMenuItem(title: "Use real straight", action: #selector(useRealStraight), keyEquivalent: "")
    private let calibrateItem = NSMenuItem(title: "Use my position as straight…", action: #selector(calibrate), keyEquivalent: "")
    private let flipItem = NSMenuItem(title: "Swap left / right", action: #selector(toggleFlip), keyEquivalent: "")
    private let showAnglesItem = NSMenuItem(title: "Show angles in menu bar", action: #selector(toggleShowAngles), keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Open at login", action: #selector(toggleLogin), keyEquivalent: "")
    private let tiltMenu = NSMenu()
    private let turnMenu = NSMenu()
    private let delayMenu = NSMenu()

    private var hasAccess = false
    private var suspended = false          // screen locked or asleep
    private var calibration: (tilt: [Double], turn: [Double])?
    private var noticeShowing = false
    private var noticeTimer: Timer?

    private var paused: Bool {
        get { defaults.bool(forKey: Key.paused) }
        set { defaults.set(newValue, forKey: Key.paused) }
    }

    private var calibrated: Bool {
        defaults.object(forKey: Key.tiltBaseline) != nil || defaults.object(forKey: Key.turnBaseline) != nil
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Version 0.1 calibrated tilt automatically; now "straight" is the real
        // straight unless the user chooses their own position.
        defaults.removeObject(forKey: Key.legacyBaseline)
        defaults.register(defaults: [Key.showAngles: true, Key.tiltThreshold: 6.0, Key.turnThreshold: 5.0, Key.delay: 3.0])
        tilt.config.threshold = defaults.double(forKey: Key.tiltThreshold)
        turn.config.threshold = defaults.double(forKey: Key.turnThreshold)
        tilt.config.delay = defaults.double(forKey: Key.delay)
        turn.config.delay = tilt.config.delay
        tilt.baseline = defaults.double(forKey: Key.tiltBaseline)
        turn.baseline = defaults.double(forKey: Key.turnBaseline)

        buildMenu()
        watchScreenLock()
        saveOnSignal()
        if CommandLine.arguments.contains("--progress") {
            DispatchQueue.main.async { self.showProgress() }
        }
        camera.onAngles = { [weak self] angles in DispatchQueue.main.async { self?.handle(angles) } }

        EyeCamera.requestAccess { [weak self] ok in
            guard let self else { return }
            hasAccess = ok
            refreshCamera()
            if !ok {
                notice("Camera access is off: System Settings → Privacy → Camera", symbol: "video.slash",
                       tint: .systemRed, seconds: 8)
            }
            refreshUI(nil, nil)
        }
    }

    // MARK: Readings

    private func handle(_ angles: FaceAngles) {
        guard !paused, !suspended else { return }
        if calibration != nil {
            if let t = angles.tilt { calibration!.tilt.append(t) }
            if let t = angles.turn { calibration!.turn.append(t) }
            return
        }
        let now = Date()
        let tiltReading = tilt.update(rawAngle: angles.tilt, at: now)
        let turnReading = turn.update(rawAngle: angles.turn, at: now)
        record(tiltReading, turnReading, at: now)

        var problems: [String] = []
        if tiltReading.warning, let rel = tiltReading.relative {
            problems.append("tilted \(tiltSide(rel)) \(Int(abs(rel).rounded()))°")
        }
        if turnReading.warning, let rel = turnReading.relative {
            problems.append("turned \(turnSide(rel)) \(Int(abs(rel).rounded()))°")
        }
        if !problems.isEmpty {
            let fix = turnReading.warning && !tiltReading.warning ? "face the screen" : "straighten up"
            banner.show("Head " + problems.joined(separator: " and ") + " — " + fix,
                        symbol: "exclamationmark.triangle.fill")
        } else if !noticeShowing {
            banner.hide()
        }
        refreshUI(tiltReading, turnReading)
    }

    /// Adds the time since the last frame to today's counts (only while a face is seen).
    private func record(_ t: TiltReading, _ n: TiltReading, at now: Date) {
        let elapsed = lastSample.map { min(now.timeIntervalSince($0), 1) } ?? 0
        lastSample = now
        let warning = t.warning || n.warning
        if warning && !wasWarning { stats.recordWarning() }
        wasWarning = warning
        guard let tiltRel = t.relative else { return }
        func side(_ rel: Double, _ limit: Double, _ name: (Double) -> String) -> Side? {
            abs(rel) >= limit ? (name(rel) == "right" ? .right : .left) : nil
        }
        stats.record(seconds: elapsed,
                     tilt: side(tiltRel, tilt.config.threshold, tiltSide),
                     turn: n.relative.flatMap { side($0, turn.config.threshold, turnSide) })
    }

    private var flipped: Bool { defaults.bool(forKey: Key.flip) }

    /// Unmirrored camera frame: positive tilt means the person's right eye is lower.
    private func tiltSide(_ rel: Double) -> String { (rel > 0) != flipped ? "right" : "left" }

    /// Unmirrored camera frame: positive turn means the nose points to the person's left.
    private func turnSide(_ rel: Double) -> String { (rel > 0) != flipped ? "left" : "right" }

    // MARK: Straight position

    @objc private func useRealStraight() {
        defaults.removeObject(forKey: Key.tiltBaseline)
        defaults.removeObject(forKey: Key.turnBaseline)
        tilt.baseline = 0
        turn.baseline = 0
        tilt.reset()
        turn.reset()
        notice("Using real straight: eyes level, facing the screen", symbol: "checkmark.circle.fill",
               tint: .systemGreen, seconds: 2.5)
    }

    @objc private func calibrate() {
        guard hasAccess else { return }
        if paused { paused = false; refreshCamera() }
        tilt.reset()
        turn.reset()
        calibration = ([], [])
        notice("Sit straight and face the screen…", symbol: "scope", tint: .systemBlue, seconds: nil)
        refreshUI(nil, nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in self?.finishCalibration() }
    }

    private func finishCalibration() {
        guard let samples = calibration else { return }
        calibration = nil
        // Drop the first readings while the person settles.
        func settled(_ xs: [Double]) -> Double? { calibrationBaseline(Array(xs.dropFirst(xs.count / 4))) }
        if let t = settled(samples.tilt), let n = settled(samples.turn) {
            tilt.baseline = t
            turn.baseline = n
            defaults.set(t, forKey: Key.tiltBaseline)
            defaults.set(n, forKey: Key.turnBaseline)
            notice("Saved — this is your straight position", symbol: "checkmark.circle.fill",
                   tint: .systemGreen, seconds: 2)
        } else {
            notice("Couldn't see your face — try again", symbol: "face.dashed", tint: .systemRed, seconds: 5)
        }
        refreshUI(nil, nil)
    }

    private func notice(_ text: String, symbol: String, tint: NSColor, seconds: TimeInterval?) {
        noticeTimer?.invalidate()
        noticeTimer = nil
        noticeShowing = true
        banner.show(text, symbol: symbol, tint: tint)
        guard let seconds else { return }   // stays until the next notice
        noticeTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            self?.clearNotice()
        }
    }

    private func clearNotice() {
        noticeTimer?.invalidate()
        noticeTimer = nil
        noticeShowing = false
        banner.hide()
    }

    // MARK: Camera on/off

    private func refreshCamera() {
        if hasAccess && !paused && !suspended {
            camera.start()
        } else {
            camera.stop()
            tilt.reset()
            turn.reset()
            lastSample = nil
            wasWarning = false
            stats.save()
            if !noticeShowing { banner.hide() }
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
        refreshUI(nil, nil)
    }

    // MARK: Menu

    private func choices(_ menu: NSMenu, _ values: [Double], _ label: (Double) -> String, _ action: Selector) {
        for v in values {
            let item = NSMenuItem(title: label(v), action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = v
            menu.addItem(item)
        }
    }

    private func submenu(_ title: String, _ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    private let degreeChoices: [Double] = [2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 15]

    private func buildMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        tiltStateItem.isEnabled = false
        turnStateItem.isEnabled = false
        let headItem = NSMenuItem()
        headItem.view = headView
        menu.addItem(headItem)
        menu.addItem(tiltStateItem)
        menu.addItem(turnStateItem)
        menu.addItem(.separator())
        todayItem.isEnabled = false
        mostlyItem.isEnabled = false
        menu.addItem(todayItem)
        menu.addItem(mostlyItem)
        let progress = NSMenuItem(title: "Show progress…", action: #selector(showProgress), keyEquivalent: "s")
        progress.target = self
        menu.addItem(progress)
        menu.addItem(.separator())
        pauseItem.target = self
        menu.addItem(pauseItem)
        menu.addItem(.separator())

        let straightMenu = NSMenu()
        realStraightItem.target = self
        calibrateItem.target = self
        straightMenu.addItem(realStraightItem)
        straightMenu.addItem(calibrateItem)
        menu.addItem(submenu("Straight means", straightMenu))

        choices(tiltMenu, degreeChoices, { "\(Int($0))°" }, #selector(pickTilt(_:)))
        menu.addItem(submenu("Warn when tilted more than", tiltMenu))
        choices(turnMenu, degreeChoices, { "\(Int($0))°" }, #selector(pickTurn(_:)))
        menu.addItem(submenu("Warn when turned more than", turnMenu))
        choices(delayMenu, [1, 3, 5, 10], { "\(Int($0)) s" }, #selector(pickDelay(_:)))
        menu.addItem(submenu("Warn after", delayMenu))

        flipItem.target = self
        menu.addItem(flipItem)
        showAnglesItem.target = self
        menu.addItem(showAnglesItem)
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit EyeLevel", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
        refreshUI(nil, nil)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        pauseItem.title = paused ? "Resume" : "Pause"
        let today = stats.today
        if let p = today.percentStraight {
            todayItem.title = "Today: \(Int(p.rounded()))% straight · \(today.totals.warnings) warning\(today.totals.warnings == 1 ? "" : "s")"
        } else {
            todayItem.title = "Today: not enough time yet"
        }
        mostlyItem.title = today.mostly.map { "Mostly \($0)" } ?? ""
        mostlyItem.isHidden = today.mostly == nil
        realStraightItem.state = calibrated ? .off : .on
        calibrateItem.state = calibrated ? .on : .off
        flipItem.state = flipped ? .on : .off
        showAnglesItem.state = defaults.bool(forKey: Key.showAngles) ? .on : .off
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        func mark(_ m: NSMenu, _ v: Double) { for i in m.items { i.state = (i.representedObject as? Double) == v ? .on : .off } }
        mark(tiltMenu, tilt.config.threshold)
        mark(turnMenu, turn.config.threshold)
        mark(delayMenu, tilt.config.delay)
    }

    private func refreshUI(_ tiltReading: TiltReading?, _ turnReading: TiltReading?) {
        var symbol = "face.dashed"
        var line1 = "No face in view"
        var line2: String?
        var barText = ""
        if !hasAccess {
            (symbol, line1) = ("video.slash", "No camera access")
        } else if paused {
            (symbol, line1) = ("pause.circle", "Paused")
        } else if suspended {
            (symbol, line1) = ("moon.zzz", "Screen locked — camera off")
        } else if calibration != nil {
            (symbol, line1) = ("scope", "Saving your straight position…")
        } else if let t = tiltReading?.relative {
            let warning = tiltReading!.warning || turnReading?.warning == true
            symbol = warning ? "exclamationmark.triangle.fill" : "face.smiling"
            line1 = abs(t) < 1 ? "Tilt: straight" : "Tilt: \(tiltSide(t)) \(String(format: "%.1f", abs(t)))°"
            if let n = turnReading?.relative {
                line2 = abs(n) < 1 ? "Turn: straight" : "Turn: \(turnSide(n)) \(String(format: "%.1f", abs(n)))°"
            }
            barText = " tilt " + short(t, tiltSide) + "  turn " + (turnReading?.relative.map { short($0, turnSide) } ?? "–")
            // Signed in the user's terms: right is positive.
            let tiltRight = tiltSide(t) == "right" ? abs(t) : -abs(t)
            let turnRight = turnReading?.relative.map { turnSide($0) == "right" ? abs($0) : -abs($0) } ?? 0
            headView.set(tilt: tiltRight, turn: turnRight, warning: warning)
            if let menuBarHead, let button = statusItem.button {
                let dark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                button.image = menuBarHead.image(tilt: tiltRight, turn: turnRight, warning: warning, dark: dark)
                symbol = ""
            }
        }
        if !symbol.isEmpty {
            statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "EyeLevel")
        }
        statusItem.button?.imagePosition = .imageLeft
        statusItem.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        statusItem.button?.title = defaults.bool(forKey: Key.showAngles) ? barText : ""
        tiltStateItem.title = line1
        turnStateItem.title = line2 ?? ""
        turnStateItem.isHidden = line2 == nil
    }

    @objc private func togglePause() {
        paused.toggle()
        if paused {
            calibration = nil
            clearNotice()
        }
        refreshCamera()
        refreshUI(nil, nil)
    }

    /// "R4°", "L2°", or "0°" for the menu bar.
    private func short(_ value: Double, _ side: (Double) -> String) -> String {
        let degrees = Int(abs(value).rounded())
        return degrees == 0 ? "0°" : "\(side(value) == "right" ? "R" : "L")\(degrees)°"
    }

    private var signalSources: [DispatchSourceSignal] = []

    /// A reinstall or logout ends the app with SIGTERM, which skips
    /// applicationWillTerminate; save the last minute of counts first.
    private func saveOnSignal() {
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in
                self?.stats.save()
                exit(0)
            }
            source.resume()
            signalSources.append(source)
        }
    }

    @objc private func showProgress() {
        progressWindow.show()
    }

    func applicationWillTerminate(_ notification: Notification) {
        stats.save()
    }

    @objc private func toggleShowAngles() {
        defaults.set(!defaults.bool(forKey: Key.showAngles), forKey: Key.showAngles)
        refreshUI(nil, nil)
    }

    @objc private func toggleFlip() {
        defaults.set(!flipped, forKey: Key.flip)
    }

    @objc private func pickTilt(_ sender: NSMenuItem) {
        guard let v = sender.representedObject as? Double else { return }
        tilt.config.threshold = v
        defaults.set(v, forKey: Key.tiltThreshold)
    }

    @objc private func pickTurn(_ sender: NSMenuItem) {
        guard let v = sender.representedObject as? Double else { return }
        turn.config.threshold = v
        defaults.set(v, forKey: Key.turnThreshold)
    }

    @objc private func pickDelay(_ sender: NSMenuItem) {
        guard let v = sender.representedObject as? Double else { return }
        tilt.config.delay = v
        turn.config.delay = v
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
