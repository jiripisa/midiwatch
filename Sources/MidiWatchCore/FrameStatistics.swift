/// How smooth a series of frames was, for measurements.
public struct FrameStatistics: Sendable {

    /// The times between frames, in seconds, longest first.
    private let intervals: [Double]

    /// From the times at which the frames were shown. Nil when there is no interval between them.
    public init?(times: [Double], in range: ClosedRange<Double> = -.infinity ... .infinity) {
        let sorted = times.filter(range.contains).sorted()
        intervals = zip(sorted, sorted.dropFirst()).map { $1 - $0 }.filter { $0 > 0 }.sorted(by: >)
        if intervals.isEmpty { return nil }
    }

    public var count: Int { intervals.count }
    /// Frames per second over the whole time.
    public var average: Double { Double(count) / intervals.reduce(0, +) }
    /// Frames per second over the longest 1 % of the intervals.
    public var onePercentLow: Double {
        let longest = intervals.prefix((count + 99) / 100)
        return Double(longest.count) / longest.reduce(0, +)
    }
    /// The longest interval, in seconds.
    public var worst: Double { intervals[0] }
    /// How many intervals are longer.
    public func over(_ limit: Double) -> Int { intervals.count { $0 > limit } }

    /// How long something was busy in each whole `period` of the range.
    public static func busyTimes(
        _ stretches: [ClosedRange<Double>], in range: ClosedRange<Double>, period: Double
    ) -> [Double] {
        var busy = Array(repeating: 0.0, count: Int((range.upperBound - range.lowerBound) / period))
        for stretch in stretches where stretch.overlaps(range) {
            let start = stretch.lowerBound - range.lowerBound, end = stretch.upperBound - range.lowerBound
            for bin in max(0, Int(start / period))..<max(0, min(busy.count, Int(end / period) + 1)) {
                let low = Double(bin) * period
                busy[bin] += max(0, min(end, low + period) - max(start, low))
            }
        }
        return busy
    }
}
