import CoreGraphics

/// How far a stopped or muted roll is scrolled back, in seconds before its end.
public enum ScrollBack {

    /// The most: then the window begins with the oldest kept message, or with the roll's origin if that is
    /// later. `oldest` is the message's time, nil for none.
    public static func limit(now: Double, oldest: Double?, origin: Double? = nil, window: Double) -> Double {
        guard let oldest else { return 0 }
        return max(0, now - RollLayout.clamped(window) - max(oldest, origin ?? oldest))
    }

    public static func clamped(_ offset: Double, limit: Double) -> Double {
        offset.isNaN ? 0 : min(max(offset, 0), limit)
    }

    /// A drag by so many points away from the newest (down when rising, to the right left to right)
    /// along a roll of `extent` points. What is under the pointer moves with it.
    public static func dragged(from offset: Double, by points: Double, extent: Double, window: Double) -> Double {
        guard extent > 0 else { return offset }
        return offset + points / extent * RollLayout.clamped(window)
    }
}
