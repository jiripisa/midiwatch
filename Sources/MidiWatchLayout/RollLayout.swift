import CoreGraphics
import MidiWatchCore

/// One note as a rectangle of the roll.
public struct TrailRect: Equatable, Sendable {
    public let rect: CGRect
    public let note: UInt8
    public let channel: ChannelKey
    /// The velocity, never below 0.2 so that a soft note stays visible.
    public let brightness: Double
    /// The note still sounds: the trail touches the keys and has no end.
    public let isHeld: Bool
}

/// Where the trails of a piano roll lie, in points, origin top left, y down.
///
/// `size` is the roll area without the keys. Rising: the keys sit below it, `now` is its bottom edge and
/// older is higher. Left to right: the keys sit to its left, `now` is its right edge and older is further
/// left; low notes are at the bottom. Lanes are the extents of the key rectangles of a `KeyboardLayout`
/// of the same range laid across the roll.
public struct RollLayout: Equatable, Sendable {
    public static let minimumTrailLength: CGFloat = 2
    public static let brightnessFloor = 0.2

    public let keyboard: KeyboardLayout
    public let size: CGSize
    public let orientation: RollOrientation
    /// The seconds the roll spans, within 2...32.
    public let window: Double

    public init(range: ClosedRange<UInt8>, size: CGSize, orientation: RollOrientation, window: Double) {
        keyboard = KeyboardLayout(range: range, size: size, orientation: orientation)
        self.size = size
        self.orientation = orientation
        self.window = Self.clamped(window)
    }

    private static func clamped(_ window: Double) -> Double {
        guard !window.isNaN else { return 2 }
        return min(max(window, 2), 32)
    }

    /// Trails for the spans, white keys first and black keys after, each in input order, so black ones
    /// draw on top. Trails outside the window or the key range are omitted.
    public func trails(spans: [NoteSpan], now: Double) -> [TrailRect] {
        let windowStart = now - window
        // Visible spans, grouped by note and ordered by start so that a note's overlaps sit together.
        var visible: [Int] = []
        visible.reserveCapacity(spans.count)
        for (index, span) in spans.enumerated() where keyboard.contains(span.note) && (span.end ?? now) > windowStart {
            visible.append(index)
        }
        visible.sort { a, b in
            spans[a].note != spans[b].note ? spans[a].note < spans[b].note : spans[a].start < spans[b].start
        }

        var slots = [TrailRect?](repeating: nil, count: spans.count)
        var groupStart = 0
        while groupStart < visible.count {
            let note = spans[visible[groupStart]].note
            var groupEnd = groupStart + 1
            while groupEnd < visible.count, spans[visible[groupEnd]].note == note { groupEnd += 1 }
            for position in groupStart..<groupEnd {
                let index = visible[position]
                let (lane, count) = subLane(of: index, group: visible[groupStart..<groupEnd], spans: spans,
                                            now: now, windowStart: windowStart)
                slots[index] = trail(for: spans[index], lane: lane, of: count, now: now)
            }
            groupStart = groupEnd
        }

        var result: [TrailRect] = []
        result.reserveCapacity(visible.count)
        for black in [false, true] {
            for slot in slots {
                if let slot, KeyboardLayout.isBlack(slot.note) == black { result.append(slot) }
            }
        }
        return result
    }

    /// The position of the span's channel among the channels of its note that sound together with it
    /// within the window, and how many there are (1 when it sounds alone).
    private func subLane(of index: Int, group: ArraySlice<Int>, spans: [NoteSpan],
                         now: Double, windowStart: Double) -> (lane: Int, count: Int) {
        let span = spans[index]
        let low = max(span.start, windowStart)
        let high = min(span.end ?? now, now)
        var others: [ChannelKey] = []
        for other in group where other != index {
            let candidate = spans[other]
            guard candidate.channel != span.channel,
                  max(candidate.start, windowStart) < high, low < min(candidate.end ?? now, now),
                  !others.contains(candidate.channel) else { continue }
            others.append(candidate.channel)
        }
        guard !others.isEmpty else { return (0, 1) }
        return (others.reduce(0) { $0 + ($1 < span.channel ? 1 : 0) }, others.count + 1)
    }

    private func trail(for span: NoteSpan, lane: Int, of count: Int, now: Double) -> TrailRect? {
        let extent = orientation == .rising ? size.height : size.width
        let pointsPerSecond = extent / CGFloat(window)
        // Distances from the keys: a held note starts at 0, a finished one has detached by its time since note off.
        var near = CGFloat(max(0, now - (span.end ?? now))) * pointsPerSecond
        var far = CGFloat(max(0, now - span.start)) * pointsPerSecond
        guard near < extent else { return nil }
        far = min(max(far, near + Self.minimumTrailLength), extent)
        near = min(near, max(far - Self.minimumTrailLength, 0))

        let key = KeyboardLayout.slice(keyboard.rect(for: span.note), index: lane, of: count, orientation: orientation)
        let rect: CGRect
        switch orientation {
        case .rising:
            rect = CGRect(x: key.minX, y: size.height - far, width: key.width, height: far - near)
        case .leftToRight:
            rect = CGRect(x: size.width - far, y: key.minY, width: far - near, height: key.height)
        }
        return TrailRect(rect: rect, note: span.note, channel: span.channel,
                         brightness: min(max(span.velocity, Self.brightnessFloor), 1), isHeld: span.end == nil)
    }
}
