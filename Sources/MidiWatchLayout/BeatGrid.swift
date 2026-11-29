import MidiWatchCore

/// A vertical (or horizontal) grid line of the roll at an absolute time.
public struct GridLine: Equatable, Sendable {
    public let time: Double
    /// 1 for a bar start (or every 4th second), 0.4 otherwise.
    public let strength: Double
    /// The beat in its bar, from 1; nil for a line in seconds.
    public let beat: Int?

    public init(time: Double, strength: Double, beat: Int? = nil) {
        self.time = time
        self.strength = strength
        self.beat = beat
    }
}

public enum BeatGrid {
    public static let strong = 1.0
    public static let weak = 0.4
    /// Without a clock, windows over this many seconds step by 2 s instead of 1 s.
    static let wideWindow = 16.0

    /// The lines in `now - window ... now`, oldest first. With a running clock these are its beats, with
    /// bar starts strong; without one they are whole seconds (every 4th strong), 2 s apart in wide windows.
    public static func lines(clock: ClockTracker?, window: Double, now: Double) -> [GridLine] {
        let window = RollLayout.clamped(window)
        let from = now - window
        if let clock, clock.isRunning(now: now) {
            return clock.beats(in: from...now).map {
                GridLine(time: $0.time, strength: $0.isBar ? strong : weak, beat: $0.number)
            }
        }
        let step = window > wideWindow ? 2.0 : 1.0
        var second = (from / step).rounded(.up) * step
        var lines: [GridLine] = []
        lines.reserveCapacity(Int(window / step) + 1)
        while second <= now {
            let strong = second.truncatingRemainder(dividingBy: 4) == 0
            lines.append(GridLine(time: second, strength: strong ? Self.strong : weak))
            second += step
        }
        return lines
    }
}
