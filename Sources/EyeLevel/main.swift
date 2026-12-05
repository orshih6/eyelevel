import AppKit
import SwiftUI
import EyeLevelCore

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
    var pitches: [Double] = []
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let defaults = UserDefaults.standard
    private let camera = EyeCamera()
    private let banner = Banner()
    /// Lean towards a shoulder.
    private let tilt = TiltTracker()
    /// Head turned to the side.
    private let turn = TiltTracker()
    /// Head up/down: smoothed and shown on the panel's head only. Never warns, never counted.
    private let nod = TiltTracker(config: TiltConfig(threshold: .infinity))
    private let stats = StatsStore()
    private lazy var progressWindow = ProgressWindow(store: stats)
    private var lastSample: Date?
    private let menuBarHead = MenuBarHead()
    /// The big head in the panel, with a green "straight" ghost behind it.
    private let panelHead = HeadScene(ghost: true, body: true)
    private let model = AppModel()
    private lazy var settingsWindow = SettingsWindow(model: model)
    private let onboarding = OnboardingWindow()
    private let popover = NSPopover()
    private var wasWarning = false
    private var statusItem: NSStatusItem!
    /// Settings last applied, to tell what a defaults change touched.
    private var appliedInterval: Double?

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
    /// Nod relative to straight, positive = head down (Vision's sign).
    private var lastPitch: Double?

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
    /// The camera question was answered (until then the panel says "Starting…").
    private var accessKnown = false
    private var suspended = false          // screen locked or asleep
    private var calibration: (tilt: [Double], turn: [Double], pitch: [Double])?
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
        nod.baseline = defaults.double(forKey: Key.pitchBaseline)

        appliedInterval = checkInterval
        buildStatusItem()
        wireModel()
        watchScreenLock()
        saveOnSignal()
        NotificationCenter.default.addObserver(self, selector: #selector(defaultsChanged),
                                               name: UserDefaults.didChangeNotification, object: nil)
        let args = CommandLine.arguments
        if args.contains("--progress") { DispatchQueue.main.async { self.showProgress() } }
        if args.contains("--settings") { DispatchQueue.main.async { self.settingsWindow.show() } }
        if args.contains("--panel") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.togglePopover() }
        }
        camera.onAngles = { [weak self] angles in DispatchQueue.main.async { self?.handle(angles) } }

        if !defaults.bool(forKey: Key.onboarded) || args.contains("--welcome") {
            onboarding.show { [weak self] in
                self?.defaults.set(true, forKey: Key.onboarded)
                self?.startCamera()
                if let self, !self.popover.isShown { self.togglePopover() }
            }
        } else {
            startCamera()
        }
    }

    private func startCamera() {
        EyeCamera.requestAccess { [weak self] ok in
            guard let self else { return }
            hasAccess = ok
            accessKnown = true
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
            if let p = angles.pitch { calibration!.pitch.append(p) }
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
        lastPitch = nod.update(rawAngle: angles.pitch, at: now).relative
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
        nod.reset()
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
            if let p = angles.pitch { b.pitches.append(p) }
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
        lastPitch = calibrationBaseline(b.pitches, minimum: 2).map { $0 - nod.baseline }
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
        nod.reset()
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
        model.nextCheck = Date().addingTimeInterval(wait)
        refreshUI(nil, nil)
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
        defaults.removeObject(forKey: Key.pitchBaseline)
        tilt.baseline = 0
        turn.baseline = 0
        nod.baseline = 0
        tilt.reset()
        turn.reset()
        nod.reset()
        notice("Using real straight: eyes level, facing the screen", symbol: "checkmark.circle.fill",
               tint: .systemGreen, seconds: 2.5)
    }

    @objc private func calibrate() {
        guard hasAccess else { return }
        if paused { paused = false; refreshCamera() }
        tilt.reset()
        turn.reset()
        nod.reset()
        calibration = ([], [], [])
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
            // Up/down is saved too when Vision gave it, so the panel's head shows level
            // in this position; it is never warned on.
            let p = settled(samples.pitch) ?? 0
            nod.baseline = p
            defaults.set(p, forKey: Key.pitchBaseline)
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
            lastPitch = nil
            camera.stop()
            tilt.reset()
            turn.reset()
            nod.reset()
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

    // MARK: Menu bar and panel

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusItemClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        let host = NSHostingController(rootView: PanelView(model: model, head: panelHead))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        refreshUI(nil, nil)
    }

    private func wireModel() {
        model.togglePause = { [weak self] in self?.togglePause() }
        model.calibrate = { [weak self] in self?.popover.performClose(nil); self?.calibrate() }
        model.useRealStraight = { [weak self] in self?.useRealStraight() }
        model.showProgress = { [weak self] in self?.popover.performClose(nil); self?.showProgress() }
        model.showSettings = { [weak self] in self?.popover.performClose(nil); self?.settingsWindow.show() }
        model.quit = { NSApp.terminate(nil) }
    }

    @objc private func statusItemClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            refreshStats()
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    /// Right-click: the few things people reach for without opening the panel.
    private func showContextMenu() {
        let menu = NSMenu()
        func add(_ title: String, _ symbol: String, _ action: Selector, _ key: String = "") {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(item)
        }
        add(paused ? "Resume" : "Pause", paused ? "play.fill" : "pause.fill", #selector(togglePause), "p")
        add("Show Progress…", "chart.bar.xaxis", #selector(showProgress), "s")
        add("Settings…", "gearshape", #selector(openSettings), ",")
        menu.addItem(.separator())
        add("Quit EyeLevel", "power", #selector(quit), "q")
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func openSettings() { settingsWindow.show() }
    @objc private func quit() { NSApp.terminate(nil) }

    /// Today and the last 7 days, for the panel.
    private func refreshStats() {
        stats.publish()
        model.today = stats.today
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        model.week = (0..<7).reversed().compactMap { back in
            guard let d = cal.date(byAdding: .day, value: -back, to: today) else { return nil }
            return (d, stats.book.summary(of: StatsBook.dayKey(d)).percentStraight)
        }
    }

    /// Settings changed (in the Settings window, or anywhere else).
    @objc private func defaultsChanged() {
        DispatchQueue.main.async { [self] in
            tilt.config.threshold = defaults.double(forKey: Key.tiltThreshold)
            turn.config.threshold = defaults.double(forKey: Key.turnThreshold)
            tilt.config.delay = defaults.double(forKey: Key.delay)
            turn.config.delay = tilt.config.delay
            if appliedInterval != checkInterval {
                appliedInterval = checkInterval
                refreshCamera()
            }
            refreshUI(nil, nil)
        }
    }

    /// Nil readings mean "redraw": the last readings are shown again.
    private func refreshUI(_ tiltReading: TiltReading?, _ turnReading: TiltReading?) {
        let tiltReading = tiltReading ?? lastTilt
        let turnReading = turnReading ?? lastTurn
        var symbol = "face.dashed"
        var barText = ""
        var status = Status.noFace
        var tiltRight: Double?
        var turnRight: Double?
        var pitchUp: Double?
        if !hasAccess {
            (symbol, status) = accessKnown ? ("video.slash", .noAccess) : ("hourglass", .starting)
        } else if paused {
            (symbol, status) = ("pause.circle", .paused)
        } else if suspended {
            (symbol, status) = ("moon.zzz", .locked)
        } else if calibration != nil {
            (symbol, status) = ("scope", .calibrating)
        } else if let t = tiltReading?.relative {
            let warning = tiltReading!.warning || turnReading?.warning == true
            // Signed in the user's terms: right is positive.
            let tr = tiltSide(t) == "right" ? abs(t) : -abs(t)
            let nr = turnReading?.relative.map { turnSide($0) == "right" ? abs($0) : -abs($0) } ?? 0
            tiltRight = tr
            turnRight = turnReading?.relative == nil ? nil : nr
            let past = abs(tr) >= tilt.config.threshold || abs(nr) >= turn.config.threshold
            status = warning || stickyWarning ? .warning : past ? .drifting : .straight
            barText = " tilt " + short(t, tiltSide) + "  turn " + (turnReading?.relative.map { short($0, turnSide) } ?? "–")
            // Vision: positive = down; the head and the panel use positive = up.
            let up = lastPitch.map { max(-35, min(35, -$0)) }
            pitchUp = up
            panelHead.set(tilt: tr, turn: nr, pitch: up ?? 0, color: Self.headColor(status))
            if let menuBarHead, let button = statusItem.button {
                let dark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                button.image = menuBarHead.image(tilt: tr, turn: nr, warning: status == .warning, dark: dark)
                symbol = ""
            }
        }
        if !symbol.isEmpty {
            panelHead.set(tilt: 0, turn: 0, pitch: 0, color: NSColor(white: 0.75, alpha: 1))
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "EyeLevel")
            image?.isTemplate = true
            statusItem.button?.image = image
        }
        statusItem.button?.imagePosition = .imageLeft
        statusItem.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        statusItem.button?.title = defaults.bool(forKey: Key.showAngles) ? barText : ""
        statusItem.button?.toolTip = "EyeLevel — " + model.headline

        if model.status != status { model.status = status }
        model.tilt = tiltRight
        model.turn = turnRight
        model.pitch = pitchUp
        model.tiltLimit = tilt.config.threshold
        model.turnLimit = turn.config.threshold
        model.calibrated = calibrated
        model.liveMode = checkInterval == 0
        let on = [.burst, .following, .live].contains(phase)
        if model.cameraOn != on { model.cameraOn = on }
        if phase != .waiting { model.nextCheck = nil }
        if popover.isShown { refreshStats() }
    }

    private static func headColor(_ status: Status) -> NSColor {
        switch status {
        case .warning: return .systemOrange
        case .drifting: return NSColor(red: 0.96, green: 0.80, blue: 0.45, alpha: 1)
        default: return NSColor(red: 0.93, green: 0.80, blue: 0.68, alpha: 1)
        }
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
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
if let i = CommandLine.arguments.firstIndex(of: "--snapshots"), i + 1 < CommandLine.arguments.count {
    Snapshots.run(into: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
    exit(0)
}
app.run()
