/// One note from its note on to its note off; `end` is nil while it still sounds. Times are seconds.
public struct NoteSpan: Equatable, Sendable {
    public let note: UInt8
    public let channel: ChannelKey
    public let velocity: Double
    public let start: Double
    public var end: Double?

    public init(note: UInt8, channel: ChannelKey, velocity: Double, start: Double, end: Double? = nil) {
        self.note = note
        self.channel = channel
        self.velocity = velocity
        self.start = start
        self.end = end
    }
}

/// Turns note on and off into spans for the piano roll.
///
/// A value type that the UI copies under a lock. Finished spans live in chunks of 512 held in an
/// array, so a copy is O(1) and a mutation after a copy duplicates at most the chunk array and the
/// last chunk, never the whole history. Sounding spans are kept apart so that note off is O(1).
public struct NoteTracker: Sendable {
    static let chunkSize = 512

    /// Finished spans in the order they ended, with the time bounds a window query tests first.
    struct Chunk: Sendable {
        var spans: [NoteSpan] = []
        var minStart = Double.infinity
        var maxEnd = -Double.infinity
        var minEnd = Double.infinity

        var isFull: Bool { spans.count >= NoteTracker.chunkSize }

        init() { spans.reserveCapacity(NoteTracker.chunkSize) }

        init(spans: [NoteSpan]) {
            self.spans = spans
            for span in spans { include(span) }
        }

        mutating func append(_ span: NoteSpan) {
            spans.append(span)
            include(span)
        }

        private mutating func include(_ span: NoteSpan) {
            let end = span.end ?? span.start
            minStart = Swift.min(minStart, span.start)
            maxEnd = Swift.max(maxEnd, end)
            minEnd = Swift.min(minEnd, end)
        }
    }

    private struct SoundingKey: Hashable, Sendable {
        let channel: ChannelKey
        let note: UInt8
    }

    private var chunks: [Chunk] = []
    private var open: [SoundingKey: NoteSpan] = [:]

    public init() {}

    public mutating func noteOn(_ c: ChannelKey, _ n: UInt8, velocity: Double, at: Double) {
        let key = SoundingKey(channel: c, note: n)
        if let earlier = open[key] {
            finish(earlier, at: at)
        }
        open[key] = NoteSpan(note: n, channel: c, velocity: velocity, start: at)
    }

    public mutating func noteOff(_ c: ChannelKey, _ n: UInt8, at: Double) {
        guard let span = open.removeValue(forKey: SoundingKey(channel: c, note: n)) else { return }
        finish(span, at: at)
    }

    /// Closes every sounding note, or only those of one channel.
    public mutating func endAll(_ c: ChannelKey? = nil, at: Double) {
        let keys = open.keys.filter { c == nil || $0.channel == c }
        let spans = keys.compactMap { open.removeValue(forKey: $0) }.sorted(by: Self.startOrder)
        for span in spans { finish(span, at: at) }
    }

    public func sounding(_ c: ChannelKey? = nil) -> [NoteSpan] {
        open.values.filter { c == nil || $0.channel == c }.sorted(by: Self.startOrder)
    }

    /// Finished spans that intersect the closed range and sounding spans that began at or before
    /// its end, ordered by start.
    public func spans(in r: ClosedRange<Double>, channel: ChannelKey? = nil) -> [NoteSpan] {
        query(in: r, channel: channel).spans
    }

    /// Drops finished spans that ended before `before`; sounding spans always stay.
    public mutating func prune(before: Double) {
        var kept: [Chunk] = []
        kept.reserveCapacity(chunks.count)
        for chunk in chunks {
            if chunk.maxEnd < before { continue }
            if chunk.minEnd >= before {
                kept.append(chunk)
            } else {
                kept.append(Chunk(spans: chunk.spans.filter { ($0.end ?? $0.start) >= before }))
            }
        }
        chunks = kept
    }

    // MARK: Internals

    /// The query plus the number of finished spans it looked at; the performance test uses the count.
    func query(in r: ClosedRange<Double>, channel: ChannelKey?) -> (spans: [NoteSpan], examined: Int) {
        var result: [NoteSpan] = []
        var examined = 0
        for chunk in chunks where chunk.maxEnd >= r.lowerBound && chunk.minStart <= r.upperBound {
            for span in chunk.spans {
                examined += 1
                guard let end = span.end, end >= r.lowerBound, span.start <= r.upperBound else { continue }
                if channel == nil || span.channel == channel { result.append(span) }
            }
        }
        for span in open.values where span.start <= r.upperBound {
            if channel == nil || span.channel == channel { result.append(span) }
        }
        result.sort(by: Self.startOrder)
        return (result, examined)
    }

    private mutating func finish(_ span: NoteSpan, at time: Double) {
        var closed = span
        closed.end = Swift.max(time, span.start)
        if chunks.isEmpty || chunks[chunks.count - 1].isFull {
            chunks.append(Chunk())
        }
        chunks[chunks.count - 1].append(closed)
    }

    private static func startOrder(_ a: NoteSpan, _ b: NoteSpan) -> Bool {
        (a.start, a.channel, a.note) < (b.start, b.channel, b.note)
    }
}
