/// One line of the log.
public struct LogEntry: Identifiable, Sendable {
    /// Increasing, never reused within one history.
    public let id: Int
    public let time: Double
    /// The message as it arrived.
    public let raw: MIDIMessage
    /// What the log shows: the composed `.parameter` for a composed line, otherwise `raw`.
    public let message: MIDIMessage
    /// The raw entries of a composed line in order, including its own id; empty otherwise.
    public let rawIDs: [Int]
    /// A marker for an interruption; `raw` and `message` are `.other([])`.
    public let isGap: Bool
    /// The original byte count of a SysEx message, without F0 and F7, also when its content was dropped.
    public let sysExLength: Int?

    /// With at most so many bytes of a SysEx message's content.
    func withContent(atMost limit: Int) -> LogEntry {
        guard case .sysEx(let bytes) = message, bytes.count > limit else { return self }
        let short = MIDIMessage.sysEx(Array(bytes.prefix(limit)))
        return LogEntry(id: id, time: time, raw: short, message: short, rawIDs: rawIDs, isGap: isGap, sysExLength: sysExLength)
    }
}

/// The bounded message history of one MIDI port: a circular buffer of the newest messages.
public struct History: Sendable {
    private struct Slot: Sendable {
        var entry: LogEntry
        /// The composed line that claimed it first; nil for a line of its own.
        var claimedBy: Int?
        var contentBytes: Int
    }

    private let capacity: Int
    private let maxSysExBytes: Int
    private var slots: [Slot] = []
    private var head = 0
    /// The id of the oldest entry in the buffer.
    private var firstID = 0
    private var nextID = 0
    private var sysExBytes = 0
    /// Ids of entries that hold SysEx content, oldest first; `contentHead` is the next to drop.
    private var contentIDs: [Int] = []
    private var contentHead = 0

    public init(maxMessages: Int = 100_000, maxSysExBytes: Int = 16 << 20) {
        capacity = max(1, maxMessages)
        self.maxSysExBytes = max(0, maxSysExBytes)
    }

    public var count: Int { slots.count }

    /// Length of the SysEx content queue's storage; for tests.
    var contentQueueCount: Int { contentIDs.count }
    /// The tracked sum of stored SysEx content bytes; for tests.
    var sysExContentBytes: Int { sysExBytes }

    public var oldestTime: Double? {
        slots.isEmpty ? nil : slots[head].entry.time
    }

    /// Stores a message; nil for clock, active sensing and SysEx fragments, which are never stored.
    @discardableResult
    public mutating func append(_ m: MIDIMessage, at time: Double) -> Int? {
        switch m {
        case .clock, .activeSensing, .sysExFragment:
            return nil
        default:
            break
        }
        var length: Int?
        var raw = m
        var content = 0
        if case .sysEx(let bytes) = m {
            length = bytes.count
            if bytes.count > maxSysExBytes {
                raw = .sysEx([])
            } else {
                content = bytes.count
            }
        }
        let id = store(time: time, raw: raw, isGap: false, sysExLength: length, contentBytes: content)
        if content > 0 {
            contentIDs.append(id)
            sysExBytes += content
            dropOldContent()
        }
        return id
    }

    /// Stores a marker for an interruption: monitoring restarting after Stop, or a new link to the
    /// source. When the newest entry is a gap already, that one stands for both.
    @discardableResult
    public mutating func appendGap(at time: Double) -> Int {
        let newest = nextID - 1
        if entry(id: newest)?.isGap == true { return newest }
        return store(time: time, raw: .other([]), isGap: true, sysExLength: nil, contentBytes: 0)
    }

    /// Turns entry `id` into the composed line `parameter` and marks the claimed entries as its parts.
    /// A claimed entry that is itself a composed line becomes a part and hands over its raw entries.
    /// Ids that have left the history are ignored.
    public mutating func compose(_ parameter: MIDIMessage, onto id: Int, claiming ids: [Int]) {
        guard let target = index(of: id) else { return }
        var parts = Set<Int>()
        for claimed in ids where claimed != id {
            guard let i = index(of: claimed), !slots[i].entry.isGap else { continue }
            if slots[i].claimedBy == nil { slots[i].claimedBy = id }
            if slots[i].entry.rawIDs.isEmpty {
                parts.insert(claimed)
            } else {
                for raw in slots[i].entry.rawIDs where raw != id && index(of: raw) != nil {
                    parts.insert(raw)
                }
            }
        }
        parts.insert(id)
        let old = slots[target].entry
        slots[target].entry = LogEntry(
            id: old.id, time: old.time, raw: old.raw, message: parameter,
            rawIDs: parts.sorted(), isGap: false, sysExLength: old.sysExLength
        )
    }

    public func entry(id: Int) -> LogEntry? {
        index(of: id).map { slots[$0].entry }
    }

    /// Top-level entries, newest first, starting below `before` (or at the newest). Gaps are always
    /// included, parts of composed lines are left out. Walks back only as far as the page needs, and
    /// never to `after` or below. With `asOf` it is as it was when that entry was the newest: what later
    /// ones claimed is still a line of its own.
    public func entries(
        matching kinds: Set<MessageKind>, limit: Int, before id: Int?, after: Int? = nil, asOf: Int? = nil
    ) -> [LogEntry] {
        guard limit > 0, !slots.isEmpty else { return [] }
        let newest = firstID + slots.count - 1
        var current = min(newest, (id ?? newest + 1) - 1)
        let oldest = max(firstID, after.map { $0 + 1 } ?? firstID)
        var page: [LogEntry] = []
        while current >= oldest, page.count < limit {
            let slot = slots[(head + (current - firstID)) % slots.count]
            let isPart = slot.claimedBy.map { $0 <= asOf ?? .max } ?? false
            if !isPart, slot.entry.isGap || slot.entry.message.kind.map(kinds.contains) == true {
                page.append(slot.entry)
            }
            current -= 1
        }
        return page
    }

    // MARK: - Storage

    private func index(of id: Int) -> Int? {
        guard !slots.isEmpty, id >= firstID, id < firstID + slots.count else { return nil }
        return (head + (id - firstID)) % slots.count
    }

    private mutating func store(
        time: Double, raw: MIDIMessage, isGap: Bool, sysExLength: Int?, contentBytes: Int
    ) -> Int {
        let id = nextID
        nextID += 1
        let slot = Slot(
            entry: LogEntry(
                id: id, time: time, raw: raw, message: raw, rawIDs: [],
                isGap: isGap, sysExLength: sysExLength
            ),
            claimedBy: nil,
            contentBytes: contentBytes
        )
        if slots.count < capacity {
            slots.append(slot)
        } else {
            sysExBytes -= slots[head].contentBytes
            slots[head] = slot
            head = (head + 1) % capacity
            firstID += 1
            trimContentQueue()
        }
        return id
    }

    /// Drops the oldest SysEx contents until the sum is within the cap; the lines stay.
    private mutating func dropOldContent() {
        while sysExBytes > maxSysExBytes, contentHead < contentIDs.count {
            let id = contentIDs[contentHead]
            contentHead += 1
            guard let i = index(of: id), slots[i].contentBytes > 0 else { continue }
            sysExBytes -= slots[i].contentBytes
            slots[i].contentBytes = 0
            let old = slots[i].entry
            slots[i].entry = LogEntry(
                id: old.id, time: old.time, raw: .sysEx([]), message: .sysEx([]),
                rawIDs: old.rawIDs, isGap: false, sysExLength: old.sysExLength
            )
        }
        trimContentQueue()
    }

    /// Skips queue ids that have been evicted from the buffer and compacts the storage, so the
    /// queue never holds more than the buffer plus a small slack. Amortised O(1).
    private mutating func trimContentQueue() {
        while contentHead < contentIDs.count, contentIDs[contentHead] < firstID {
            contentHead += 1
        }
        if contentHead > 1024, contentHead * 2 > contentIDs.count {
            contentIDs.removeFirst(contentHead)
            contentHead = 0
        }
    }
}
