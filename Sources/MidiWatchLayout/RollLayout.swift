import CoreGraphics
import Foundation
import MidiWatchCore

/// One note as a rectangle of the roll.
public struct TrailRect: Equatable, Sendable {
    public let rect: CGRect
    public let note: UInt8
    public let channel: ChannelKey
    /// 0.2 to 1 by the velocity, so that a soft note stays visible.
    public let brightness: Double
    /// The note still sounds: the trail touches the keys and has no end.
    public let isHeld: Bool
}

/// Where the trails of a piano roll lie, in points, origin top left, y down.
///
/// `size` is the roll area without the keys. Rising: the keys sit below it, `now` is its bottom edge and
/// older is higher. Left to right: the keys sit to its left, older is further left and low notes are at
/// the bottom; `now` is its right edge, but with an `origin` the roll fills from the keys first. Lanes are the extents of the keyboard's keys.
public struct RollLayout: Equatable, Sendable {
    public static let minimumTrailLength: CGFloat = 2
    public static let brightnessFloor = 0.2
    /// The least between two notes of one key that follow each other.
    static let noteGap: CGFloat = 1

    public let keyboard: KeyboardLayout
    public let size: CGSize
    /// The seconds the roll spans, within 2...32.
    public let window: Double
    /// Where a roll left to right begins; until `window` seconds after that it fills. Always nil when rising.
    public let origin: Double?

    /// The keyboard lies along all of the roll.
    public init(keyboard: KeyboardLayout, size: CGSize, window: Double, origin: Double? = nil) {
        self.keyboard = keyboard
        self.size = size
        self.window = Self.clamped(window)
        self.origin = keyboard.orientation == .leftToRight ? origin : nil
    }

    public var orientation: RollOrientation { keyboard.orientation }

    /// The one clamp of a window to 2...32 seconds, shared by all that depends on it.
    public static func clamped(_ window: Double) -> Double {
        guard !window.isNaN else { return 2 }
        return min(max(window, 2), 32)
    }

    /// The oldest time in the roll.
    public func start(now: Double) -> Double { Self.start(now: now, window: window, origin: origin) }

    static func start(now: Double, window: Double, origin: Double?) -> Double {
        guard let origin else { return now - window }
        return max(min(origin, now), now - window)
    }

    /// `now` has not reached the far edge yet.
    public func isFilling(now: Double) -> Bool { origin.map { now - window < $0 } ?? false }

    /// Where a time lies: its y when rising, its x left to right.
    public func offset(of time: Double, now: Double) -> CGFloat {
        let extent = orientation == .rising ? size.height : size.width
        if isFilling(now: now) { return CGFloat(time - start(now: now)) * extent / CGFloat(window) }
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
        var noteEnd = 0
        while clusterStart < visible.count {
            // Sweep: a span joins the cluster while it starts before the latest end seen so far.
            let note = spans[visible[clusterStart]].note
            if clusterStart == noteEnd {
                noteEnd = visible[clusterStart...].firstIndex { spans[$0].note != note } ?? visible.count
            }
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
                let next = spans[index].end.flatMap { firstStart(from: $0, in: visible[(position + 1)..<noteEnd], spans) }
                slots[index] = trail(for: spans[index], lane: lane, of: max(channels.count, 1), next: next, now: now)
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

    /// The first start at or after a time, of spans that are ordered by their starts.
    private func firstStart(from time: Double, in order: ArraySlice<Int>, _ spans: [NoteSpan]) -> Double? {
        var low = order.startIndex, high = order.endIndex
        while low < high {
            let middle = (low + high) / 2
            if spans[order[middle]].start < time { low = middle + 1 } else { high = middle }
        }
        return low < order.endIndex ? spans[order[low]].start : nil
    }

    /// `next` is when the key is played again.
    private func trail(for span: NoteSpan, lane: Int, of count: Int, next: Double?, now: Double) -> TrailRect? {
        let extent = orientation == .rising ? size.height : size.width
        let pointsPerSecond = extent / CGFloat(window)
        // Distances from the keys: a held note starts at 0, a finished one has detached by its time since note off.
        var near = CGFloat(max(0, now - (span.end ?? now))) * pointsPerSecond
        var far = CGFloat(max(0, now - span.start)) * pointsPerSecond
        guard near < extent else { return nil }
        far = min(max(far, near + Self.minimumTrailLength), extent)
        near = min(near, max(far - Self.minimumTrailLength, 0))
        if let end = span.end, let next {
            // Notes that touch would look like one.
            let missing = Self.noteGap - CGFloat(next - end) * pointsPerSecond
            near += min(max(missing, 0), (far - near) / 2)
        }

        let key = KeyboardLayout.slice(keyboard.rect(for: span.note), index: lane, of: count, orientation: orientation)
        let rect: CGRect
        switch orientation {
        case .rising:
            rect = CGRect(x: key.minX, y: size.height - far, width: key.width, height: far - near)
        case .leftToRight:
            // What only just began is not under the keys.
            let x = max(offset(of: now, now: now) - far, 0)
            rect = CGRect(x: x, y: key.minY, width: far - near, height: key.height)
        }
        return TrailRect(rect: rect, note: span.note, channel: span.channel,
                         brightness: Self.brightness(velocity: span.velocity), isHeld: span.end == nil)
    }

    /// Soft notes are further apart from loud ones than the light itself would be.
    static func brightness(velocity: Double) -> Double {
        brightnessFloor + (1 - brightnessFloor) * pow(min(max(velocity, 0), 1), 1.5)
    }
}
