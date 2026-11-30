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
    static let checkInterval = "checkInterval"
    static let legacyBaseline = "baseline"
}

/// How the camera is being used right now.
private enum Phase {
    /// No access, paused or screen locked.
    case off
    /// Burst mode, between checks: camera closed.
    case waiting
    /// Burst mode, a short check is running.
    case burst
    /// Burst mode, a check found the head off: camera stays on until it is straight again.
    case following
    /// Camera always on ("Check every → Live", or while saving the straight position).
    case live
}

/// Readings gathered during one short check.
private struct Burst {
    var firstFrame: Date?
    var tilts: [Double] = []
    var turns: [Double] = []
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
    private let intervalMenu = NSMenu()

    private var phase = Phase.off
    private var burst: Burst?
    private var burstTimer: Timer?
    private var burstTimeout: Timer?
    private var straightSince: Date?
    private var followingSince: Date?
    /// The warning outlived following and stays up while the camera is closed,
    /// until a check finds the head straight.
    private var stickyWarning = false
    /// Last readings shown, kept so the menu bar keeps them between checks.
    private var lastTilt: TiltReading?
    private var lastTurn: TiltReading?

    /// Frames right after the camera opens are dark while exposure settles.
    private let warmUp: TimeInterval = 0.8
    /// How long a check reads the face after warming up.
    private let collectFor: TimeInterval = 1.2
    /// Straight this long while following, then the camera closes again.
    private let straightToClose: TimeInterval = 2
    /// Still warned after this long: close the camera anyway, so the pill doesn't stay on
    /// all day for someone who sits turned.
    private let followAtMost: TimeInterval = 15
    /// Seconds until the next check while a warning is kept up with the camera closed.
    private let stickyRecheck: TimeInterval = 10

    /// Seconds between checks; 0 keeps the camera on all the time.
    private var checkInterval: Double { defaults.double(forKey: Key.checkInterval) }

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
        defaults.register(defaults: [Key.showAngles: true, Key.tiltThreshold: 6.0, Key.turnThreshold: 5.0, Key.delay: 3.0,
                                      Key.checkInterval: 60.0])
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
        switch phase {
        case .off, .waiting: return          // a late frame after the camera closed
        case .burst: collect(angles); return
        case .following, .live: break
        }
        let now = Date()
        let tiltReading = tilt.update(rawAngle: angles.tilt, at: now)
        let turnReading = turn.update(rawAngle: angles.turn, at: now)
        record(tiltReading, turnReading, at: now, maxElapsed: 1)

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
        } else if !noticeShowing && !stickyWarning {
            banner.hide()
        }
        lastTilt = tiltReading
        lastTurn = turnReading
        refreshUI(tiltReading, turnReading)
        if phase == .following { closeWhenStraight(tiltReading, turnReading, at: now) }
    }

    // MARK: Short checks

    /// Opens the camera for a couple of seconds to read the head.
    private func startBurst() {
        burstTimer?.invalidate()
        burstTimer = nil
        guard hasAccess, !paused, !suspended, calibration == nil else { return }
        phase = .burst
        burst = Burst()
        tilt.reset()
        turn.reset()
        wasWarning = stickyWarning   // the same warning isn't counted twice
        camera.start()
        // No frames at all (camera busy or broken): give up on this check.
        burstTimeout?.invalidate()
        burstTimeout = Timer.scheduledTimer(withTimeInterval: 6, repeats: false) { [weak self] _ in
            self?.finishBurst()
        }
    }

    private func collect(_ angles: FaceAngles) {
        guard var b = burst else { return }
        let now = Date()
        let first = b.firstFrame ?? now
        b.firstFrame = first
        let age = now.timeIntervalSince(first)
        if age >= warmUp {
            if let t = angles.tilt { b.tilts.append(t) }
            if let t = angles.turn { b.turns.append(t) }
        }
        burst = b
        if age >= warmUp + collectFor { finishBurst() }
    }

    /// Takes the middle reading of the check. If the head is off, the camera stays on so
    /// the usual warning can follow; otherwise it closes until the next check.
    private func finishBurst() {
        burstTimeout?.invalidate()
        burstTimeout = nil
        guard phase == .burst, let b = burst else { return }
        burst = nil
        let now = Date()
        let tiltRel = calibrationBaseline(b.tilts, minimum: 2).map { $0 - tilt.baseline }
        let turnRel = calibrationBaseline(b.turns, minimum: 2).map { $0 - turn.baseline }
        let t = TiltReading(relative: tiltRel, warning: false)
        let n = TiltReading(relative: turnRel, warning: false)
        // One check stands for the time since the previous one.
        record(t, n, at: now, maxElapsed: checkInterval * 1.5)
        lastTilt = t
        lastTurn = n
        refreshUI(t, n)

        let off = tiltRel.map { abs($0) >= tilt.config.threshold } == true
            || turnRel.map { abs($0) >= turn.config.threshold } == true
        if off {
            phase = .following
            followingSince = now
            straightSince = nil
            lastSample = now
        } else {
            closeUntilNextCheck(warning: false)
        }
    }

    private func closeWhenStraight(_ t: TiltReading, _ n: TiltReading, at now: Date) {
        if let since = followingSince, now.timeIntervalSince(since) >= followAtMost {
            closeUntilNextCheck(warning: t.warning || n.warning)
            return
        }
        func fine(_ r: TiltReading, _ limit: Double) -> Bool {
            !r.warning && (r.relative.map { abs($0) < limit } ?? true)   // no face counts as done
        }
        guard fine(t, tilt.config.threshold), fine(n, turn.config.threshold) else {
            straightSince = nil
            return
        }
        let since = straightSince ?? now
        straightSince = since
        if now.timeIntervalSince(since) >= straightToClose { closeUntilNextCheck(warning: false) }
    }

    /// `warning`: keep the warning banner up while the camera is closed.
    private func closeUntilNextCheck(warning: Bool) {
        phase = .waiting
        straightSince = nil
        followingSince = nil
        camera.stop()
        tilt.reset()
        turn.reset()
        wasWarning = false
        stickyWarning = warning
        if !warning && !noticeShowing { banner.hide() }
        burstTimer?.invalidate()
        // A kept-up warning is re-checked soon, so it clears shortly after the head is
        // straight again instead of staying stale for a whole interval.
        let wait = warning ? min(max(checkInterval, 5), stickyRecheck) : max(checkInterval, 5)
        burstTimer = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self] _ in
            self?.startBurst()
        }
    }

    /// Adds the time since the last reading to today's counts (only while a face is seen).
    private func record(_ t: TiltReading, _ n: TiltReading, at now: Date, maxElapsed: TimeInterval) {
        let elapsed = lastSample.map { min(now.timeIntervalSince($0), maxElapsed) } ?? 0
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
        refreshCamera()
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
        refreshCamera()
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
        burstTimer?.invalidate()
        burstTimer = nil
        burstTimeout?.invalidate()
        burstTimeout = nil
        burst = nil
        straightSince = nil
        followingSince = nil
        stickyWarning = false
        if hasAccess && !paused && !suspended {
            if calibration != nil || checkInterval == 0 {
                phase = .live
                camera.start()
            } else {
                startBurst()   // check right away, then on the interval
            }
        } else {
            phase = .off
            lastTilt = nil
            lastTurn = nil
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
        choices(intervalMenu, [0, 30, 60, 120, 300], intervalLabel, #selector(pickInterval(_:)))
        menu.addItem(submenu("Check every", intervalMenu))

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
        mark(intervalMenu, checkInterval)
    }

    /// Nil readings mean "redraw": the last readings are shown again.
    private func refreshUI(_ tiltReading: TiltReading?, _ turnReading: TiltReading?) {
        let tiltReading = tiltReading ?? lastTilt
        let turnReading = turnReading ?? lastTurn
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

    private func intervalLabel(_ seconds: Double) -> String {
        switch seconds {
        case 0: return "Live (camera always on)"
        case ..<60: return "\(Int(seconds)) s"
        default: return "\(Int(seconds / 60)) min"
        }
    }

    @objc private func pickInterval(_ sender: NSMenuItem) {
        guard let v = sender.representedObject as? Double else { return }
        defaults.set(v, forKey: Key.checkInterval)
        refreshCamera()
        refreshUI(nil, nil)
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
