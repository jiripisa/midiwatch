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

    /// The one clamp of a window to 2...32 seconds, shared by all that depends on it.
    public static func clamped(_ window: Double) -> Double {
        guard !window.isNaN else { return 2 }
        return min(max(window, 2), 32)
    }

    /// Where a time lies: its y when rising, its x left to right.
    public func offset(of time: Double, now: Double) -> CGFloat {
        let extent = orientation == .rising ? size.height : size.width
        return extent - CGFloat(now - time) * extent / CGFloat(window)
    }

    /// Trails for the spans, white keys first and black keys after, each in input order, so black ones
    /// draw on top. Trails outside the window or the key range are omitted. Spans of one note that overlap
    /// in time, directly or through a chain, form a cluster whose distinct channels share the lane side by
    /// side, each in its fixed place by `ChannelKey` order; anything else takes the full lane.
    public func trails(spans: [NoteSpan], now: Double) -> [TrailRect] {
        var examined = 0
        return layout(spans: spans, now: now, examined: &examined)
    }

    /// `trails`, counting in `examined` how many spans were looked at (for the linearity test).
    func layout(spans: [NoteSpan], now: Double, examined: inout Int) -> [TrailRect] {
        let windowStart = now - window
        // Visible spans, grouped by note and ordered by start so that overlapping spans sit together.
        var visible: [Int] = []
        visible.reserveCapacity(spans.count)
        for (index, span) in spans.enumerated()
        where keyboard.contains(span.note) && span.start <= now && (span.end ?? now) > windowStart {
            visible.append(index)
        }
        visible.sort { a, b in
            spans[a].note != spans[b].note ? spans[a].note < spans[b].note : spans[a].start < spans[b].start
        }

        var slots = [TrailRect?](repeating: nil, count: spans.count)
        var channels: [ChannelKey] = []
        var clusterStart = 0
        while clusterStart < visible.count {
            // Sweep: a span joins the cluster while it starts before the latest end seen so far.
            let note = spans[visible[clusterStart]].note
            var reach = min(spans[visible[clusterStart]].end ?? now, now)
            var clusterEnd = clusterStart + 1
            while clusterEnd < visible.count {
                let candidate = spans[visible[clusterEnd]]
                guard candidate.note == note, max(candidate.start, windowStart) < reach else { break }
                reach = max(reach, min(candidate.end ?? now, now))
                clusterEnd += 1
            }
            examined += clusterEnd - clusterStart
            channels.removeAll(keepingCapacity: true)
            if clusterEnd - clusterStart > 1 {
                for position in clusterStart..<clusterEnd { channels.append(spans[visible[position]].channel) }
                channels.sort()
                var distinct = 0
                for channel in channels where distinct == 0 || channels[distinct - 1] != channel {
                    channels[distinct] = channel
                    distinct += 1
                }
                channels.removeLast(channels.count - distinct)
            }
            for position in clusterStart..<clusterEnd {
                let index = visible[position]
                examined += 1
                let lane = channels.count > 1 ? (channels.firstIndex(of: spans[index].channel) ?? 0) : 0
                slots[index] = trail(for: spans[index], lane: lane, of: max(channels.count, 1), now: now)
            }
            clusterStart = clusterEnd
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
