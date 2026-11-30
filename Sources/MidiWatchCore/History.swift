/// One line of the log.
public struct LogEntry: Identifiable, Sendable {
    /// Increasing, never reused within one history.
    public let id: Int
    public let time: Double
    /// The message as it arrived.
    public internal(set) var raw: MIDIMessage
    /// What the log shows: the composed `.parameter` for a composed line, otherwise `raw`.
    public internal(set) var message: MIDIMessage
    /// The raw entries of a composed line in order, including its own id; empty otherwise.
    public internal(set) var rawIDs: [Int]
    /// A marker for an interruption or a loss; `raw` and `message` are `.other([])`.
    public let isGap: Bool
    /// How many messages were lost here, 0 for all but a loss.
    public let lost: Int
    /// What arrived of a SysEx message, also when its content was dropped; nil for other messages.
    public let sysEx: SysExExtent?

    /// `message` is `raw` unless it is given.
    init(
        id: Int, time: Double, raw: MIDIMessage, message: MIDIMessage? = nil, rawIDs: [Int] = [], isGap: Bool = false,
        lost: Int = 0, sysEx: SysExExtent? = nil
    ) {
        self.id = id
        self.time = time
        self.raw = raw
        self.message = message ?? raw
        self.rawIDs = rawIDs
        self.isGap = isGap
        self.lost = lost
        self.sysEx = sysEx
    }

    /// The original byte count of a SysEx message, without F0 and F7, also when its content was dropped.
    public var sysExLength: Int? { sysEx?.length }

    /// With at most so many bytes of a SysEx message's content.
    func withContent(atMost limit: Int) -> LogEntry {
        guard case .sysEx(let bytes) = message, bytes.count > limit else { return self }
        return withContent(Array(bytes.prefix(limit)))
    }

    /// Of a SysEx message.
    func withContent(_ bytes: [UInt8]) -> LogEntry {
        var entry = self
        entry.raw = .sysEx(bytes)
        entry.message = entry.raw
        return entry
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
    /// `sysEx` says what arrived of a SysEx message that is not whole, or whose content was not kept.
    @discardableResult
    public mutating func append(_ m: MIDIMessage, _ sysEx: SysExExtent? = nil, at time: Double) -> Int? {
        switch m {
        case .clock, .activeSensing, .sysExFragment:
            return nil
        default:
            break
        }
        var extent: SysExExtent?
        var raw = m
        var content = 0
        if case .sysEx(let bytes) = m {
            extent = sysEx ?? SysExExtent(length: bytes.count)
            if bytes.count > maxSysExBytes {
                raw = .sysEx([])
            } else {
                content = bytes.count
            }
        }
        let id = store(contentBytes: content) { LogEntry(id: $0, time: time, raw: raw, sysEx: extent) }
        if content > 0 {
            contentIDs.append(id)
            sysExBytes += content
            dropOldContent()
        }
        return id
    }

    /// Stores a marker for an interruption: monitoring restarting after Stop, or a new link to the
    /// source. When the newest entry is one already, that stands for both.
    @discardableResult
    public mutating func appendGap(at time: Double) -> Int {
        let newest = nextID - 1
        if let entry = entry(id: newest), entry.isGap, entry.lost == 0 { return newest }
        return store { LogEntry(id: $0, time: time, raw: .other([]), isGap: true) }
    }

    /// Stores a marker for messages that were lost before they were read.
    @discardableResult
    public mutating func appendLoss(_ count: Int, at time: Double) -> Int {
        store { LogEntry(id: $0, time: time, raw: .other([]), isGap: true, lost: count) }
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
        slots[target].entry.message = parameter
        slots[target].entry.rawIDs = parts.sorted()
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

    private mutating func store(contentBytes: Int = 0, _ entry: (_ id: Int) -> LogEntry) -> Int {
        let id = nextID
        nextID += 1
        let slot = Slot(entry: entry(id), claimedBy: nil, contentBytes: contentBytes)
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
            slots[i].entry = slots[i].entry.withContent([])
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
