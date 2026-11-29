/// The sweep of a rotary knob.
public enum KnobLayout {
    /// The whole sweep in degrees.
    public static let sweep = 270.0

    /// Degrees clockwise from 12 o'clock for a value in 0...1: -135 at 0, 0 at 0.5, +135 at 1. Clamped.
    public static func angle(_ normalized: Double) -> Double {
        guard !normalized.isNaN else { return -sweep / 2 }
        return (min(max(normalized, 0), 1) - 0.5) * sweep
    }
}
