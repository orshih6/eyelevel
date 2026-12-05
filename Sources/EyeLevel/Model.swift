import AppKit
import EyeLevelCore

/// Shared setting keys (UserDefaults).
enum Key {
    static let tiltBaseline = "tiltBaseline"
    static let turnBaseline = "turnBaseline"
    static let pitchBaseline = "pitchBaseline"
    static let tiltThreshold = "threshold"
    static let turnThreshold = "turnThreshold"
    static let delay = "delay"
    static let flip = "flipDirection"
    static let paused = "paused"
    static let showAngles = "showAngles"
    static let checkInterval = "checkInterval"
    static let onboarded = "onboarded"
    static let legacyBaseline = "baseline"
}

/// What the app is doing right now, as the panel shows it.
enum Status: Equatable {
    case starting
    case noAccess
    case paused
    case locked
    case calibrating
    case noFace
    case straight
    /// Past the limit, but not long enough for a warning yet.
    case drifting
    case warning
}

/// Everything the popover shows. The app delegate writes it; SwiftUI reads it.
final class AppModel: ObservableObject {
    @Published var status = Status.starting
    /// Signed degrees in the user's terms: positive = right.
    @Published var tilt: Double?
    @Published var turn: Double?
    /// Nod, degrees, positive = up. Shown on the panel's head only: no limit, no warning.
    @Published var pitch: Double?
    @Published var tiltLimit: Double = 6
    @Published var turnLimit: Double = 5
    /// When the next short check opens the camera (nil: camera on, or off).
    @Published var nextCheck: Date?
    /// Camera is on right now.
    @Published var cameraOn = false
    @Published var liveMode = false
    @Published var calibrated = false
    @Published var today = StatsBook().summary(of: "")
    /// Last 7 days, oldest first; nil where there was too little time.
    @Published var week: [(day: Date, percent: Double?)] = []

    var togglePause: () -> Void = {}
    var calibrate: () -> Void = {}
    var useRealStraight: () -> Void = {}
    var showProgress: () -> Void = {}
    var showSettings: () -> Void = {}
    var checkNow: () -> Void = {}
    var quit: () -> Void = { NSApp.terminate(nil) }

    var headline: String {
        switch status {
        case .starting: return "Starting…"
        case .noAccess: return "No camera access"
        case .paused: return "Paused"
        case .locked: return "Screen locked"
        case .calibrating: return "Hold still…"
        case .noFace: return "No face in view"
        case .straight: return "Looking straight"
        case .drifting, .warning:
            var parts: [String] = []
            if let t = tilt, abs(t) >= tiltLimit { parts.append("Tilted \(t > 0 ? "right" : "left")") }
            if let n = turn, abs(n) >= turnLimit { parts.append("Turned \(n > 0 ? "right" : "left")") }
            return parts.isEmpty ? "Almost straight" : parts.joined(separator: " · ")
        }
    }

    var symbol: String {
        switch status {
        case .starting: return "hourglass"
        case .noAccess: return "video.slash.fill"
        case .paused: return "pause.circle.fill"
        case .locked: return "lock.fill"
        case .calibrating: return "scope"
        case .noFace: return "face.dashed"
        case .straight: return "checkmark.circle.fill"
        case .drifting: return "exclamationmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        }
    }

    var tint: NSColor {
        switch status {
        case .straight: return .systemGreen
        case .drifting: return .systemYellow
        case .warning: return .systemOrange
        case .noAccess: return .systemRed
        case .calibrating: return .systemBlue
        default: return .secondaryLabelColor
        }
    }
}
