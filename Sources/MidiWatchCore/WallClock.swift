import Foundation

/// Dates host times, which are what messages come with. Host time stands still while the Mac sleeps,
/// so the difference between the two is kept for each time it changed.
public struct WallClock: Sendable {

    /// A smaller difference, in seconds, is from asking for both times one after the other.
    static let tolerance = 0.05

    private var samples: [(host: Double, offset: Double)] = []

    public init() {}

    /// For tests.
    var sampleCount: Int { samples.count }

    /// Both times are of now; `wall` is in seconds since 1970. Cheap enough for every frame.
    public mutating func sample(host: Double, wall: Double) {
        let offset = wall - host
        if let last = samples.last, abs(last.offset - offset) < Self.tolerance { return }
        samples.append((host, offset))
    }

    /// Nil before the first sample.
    public func date(of host: Double) -> Date? {
        guard let sample = samples.last(where: { $0.host <= host }) ?? samples.first else { return nil }
        return Date(timeIntervalSince1970: host + sample.offset)
    }
}
