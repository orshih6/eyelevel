import Foundation

/// Angle of the line between the two eyes, in degrees, from image points with a
/// lower-left origin (Vision's convention). The eyes are ordered by x, so the
/// result does not depend on which landmark Vision calls "left".
/// Positive: the eye with the smaller x (the person's right eye in an unmirrored
/// camera frame) is lower. Returns nil when the eyes are too close together in x
/// to give a stable angle (head turned far to one side).
public func eyeLineDegrees(_ a: CGPoint, _ b: CGPoint, minSeparation: CGFloat = 8) -> Double? {
    let (first, second) = a.x <= b.x ? (a, b) : (b, a)
    let dx = second.x - first.x
    guard dx >= minSeparation else { return nil }
    let dy = second.y - first.y
    let degrees = atan2(Double(dy), Double(dx)) * 180 / .pi
    guard abs(degrees) <= 45 else { return nil }
    return degrees
}

public struct TiltConfig: Equatable {
    /// Degrees away from the calibrated straight position that count as tilted.
    public var threshold: Double
    /// Seconds the tilt must last before the warning shows.
    public var delay: TimeInterval
    /// The warning clears only once back within `threshold - hysteresis`,
    /// so it does not flicker at the edge.
    public var hysteresis: Double
    /// Weight of each new frame in the moving average (0...1).
    public var smoothing: Double
    /// Seconds without a face before the reading is dropped and any warning cleared.
    public var faceLostAfter: TimeInterval

    public init(threshold: Double = 6, delay: TimeInterval = 3, hysteresis: Double = 1.5,
                smoothing: Double = 0.35, faceLostAfter: TimeInterval = 1.5) {
        self.threshold = threshold
        self.delay = delay
        self.hysteresis = hysteresis
        self.smoothing = smoothing
        self.faceLostAfter = faceLostAfter
    }
}

public struct TiltReading: Equatable {
    /// Smoothed tilt relative to the calibrated baseline; nil while no face is seen.
    public var relative: Double?
    public var warning: Bool

    public init(relative: Double?, warning: Bool) {
        self.relative = relative
        self.warning = warning
    }
}

/// Turns raw per-frame eye angles into "show the warning or not".
public final class TiltTracker {
    public var config: TiltConfig
    public var baseline: Double

    public private(set) var smoothed: Double?
    public private(set) var warning = false
    private var overSince: Date?
    private var lastFace: Date?

    public init(config: TiltConfig = TiltConfig(), baseline: Double = 0) {
        self.config = config
        self.baseline = baseline
    }

    public func reset() {
        smoothed = nil
        warning = false
        overSince = nil
        lastFace = nil
    }

    @discardableResult
    public func update(rawAngle: Double?, at now: Date) -> TiltReading {
        guard let raw = rawAngle else {
            if let last = lastFace, now.timeIntervalSince(last) < config.faceLostAfter {
                // Brief dropout (blink, hand): keep the last state.
                return TiltReading(relative: smoothed.map { $0 - baseline }, warning: warning)
            }
            smoothed = nil
            overSince = nil
            warning = false
            return TiltReading(relative: nil, warning: false)
        }
        lastFace = now
        if let s = smoothed {
            smoothed = s + config.smoothing * (raw - s)
        } else {
            smoothed = raw
        }
        let rel = smoothed! - baseline
        let magnitude = abs(rel)

        if warning {
            if magnitude < config.threshold - config.hysteresis {
                warning = false
                overSince = nil
            }
        } else if magnitude >= config.threshold {
            let since = overSince ?? now
            overSince = since
            if now.timeIntervalSince(since) >= config.delay {
                warning = true
            }
        } else {
            overSince = nil
        }
        return TiltReading(relative: rel, warning: warning)
    }
}

/// Median of the samples, or nil when there are too few to trust.
public func calibrationBaseline(_ samples: [Double], minimum: Int = 5) -> Double? {
    guard samples.count >= minimum else { return nil }
    let sorted = samples.sorted()
    let mid = sorted.count / 2
    return sorted.count % 2 == 0 ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
}

/// How far the nose sits beside the midpoint of the eyes, measured along the eye
/// line (so leaning the head does not change it), as a fraction of the eye distance.
/// It is about `noseDepth * sin(turn)`; `noseDepth` is how far in front of the eyes
/// Vision's nose region sits, as a share of the eye distance (about a quarter on an
/// adult face), so the degrees are approximate.
/// Positive: the nose points towards larger x in the image (the person's left in an
/// unmirrored camera frame). Points use any consistent origin.
public func noseTurnDegrees(eyeA: CGPoint, eyeB: CGPoint, nose: CGPoint,
                            noseDepth: Double = 0.25, minSeparation: CGFloat = 8) -> Double? {
    let (first, second) = eyeA.x <= eyeB.x ? (eyeA, eyeB) : (eyeB, eyeA)
    let ex = Double(second.x - first.x), ey = Double(second.y - first.y)
    let distance = hypot(ex, ey)
    guard Double(second.x - first.x) >= Double(minSeparation), distance > 0 else { return nil }
    let midX = Double(first.x + second.x) / 2, midY = Double(first.y + second.y) / 2
    // Projection of (nose - mid) on the unit eye-line direction.
    let along = ((Double(nose.x) - midX) * ex + (Double(nose.y) - midY) * ey) / distance
    let ratio = along / distance / noseDepth
    guard abs(ratio) <= 1 else { return nil }
    let degrees = asin(ratio) * 180 / .pi
    guard abs(degrees) <= 45 else { return nil }
    return degrees
}
