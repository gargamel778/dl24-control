import Foundation

/// BW150 1.1.0 does not start CV on a command alone: it shows "CV Mode Prohibits use Battery test"
/// on its own screen with Cancel pre-selected and a countdown of about 6 s, and only a press of
/// Go on at the load lets it regulate. Neither USB nor Wi-Fi can press it (seen 2026-12-13).
/// This follows one CV start through the readings and says how it ended.
public struct CVStartWatcher: Sendable {
    public enum Outcome: Equatable, Sendable {
        /// Current flows: Go on was pressed (or the load needed no confirmation).
        case running
        /// The load reported on, then off again with no current: the dialog timed out on Cancel.
        case cancelled
        /// Nothing conclusive within the window (no current, still on; or never on).
        case timedOut
    }

    public private(set) var startedAt: Date?
    private var sawOn = false
    public let window: TimeInterval
    /// Current above which CV counts as running.
    public let runningCurrent: Double

    public init(window: TimeInterval = 15, runningCurrent: Double = 0.01) {
        self.window = window
        self.runningCurrent = runningCurrent
    }

    public var active: Bool { startedAt != nil }

    public mutating func start(at t: Date) {
        startedAt = t
        sawOn = false
    }

    public mutating func stop() {
        startedAt = nil
        sawOn = false
    }

    /// Feed each reading; returns an outcome once, then the watcher is idle again.
    public mutating func update(_ r: Readings, at t: Date) -> Outcome? {
        guard let s = startedAt else { return nil }
        if r.loadOn {
            sawOn = true
            if r.current > runningCurrent {
                stop()
                return .running
            }
        } else if sawOn {
            stop()
            return .cancelled
        }
        if t.timeIntervalSince(s) > window {
            stop()
            return .timedOut
        }
        return nil
    }
}
