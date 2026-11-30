/// What arrived of a SysEx message.
public struct SysExExtent: Equatable, Sendable {
    /// Of the content, without F0 and F7; also when the content is not kept.
    public let length: Int
    public let hasStart: Bool
    public let hasEnd: Bool

    public init(length: Int, hasStart: Bool = true, hasEnd: Bool = true) {
        self.length = length
        self.hasStart = hasStart
        self.hasEnd = hasEnd
    }

    /// With F0 and F7, as far as they arrived.
    public var size: Int { length + (hasStart ? 1 : 0) + (hasEnd ? 1 : 0) }
    public var isWhole: Bool { hasStart && hasEnd }
}

/// Joins the 7-bit SysEx fragments (UMP type 3) of one port into messages. Keeps one message under
/// assembly per group. Nothing is dropped without a word: what does not complete is reported too, once,
/// as far as it arrived.
public struct SysExAssembler: Sendable {

    /// Of a longer message only the length is kept (16 MB).
    public static let maximumSize = 16 * 1024 * 1024

    /// A message, or the part of one that arrived.
    public struct Message: Equatable, Sendable {
        /// Without F0 and F7; empty when it was too long.
        public let content: [UInt8]
        public let extent: SysExExtent

        public init(content: [UInt8], extent: SysExExtent) {
            self.content = content
            self.extent = extent
        }
    }

    private struct Pending: Sendable {
        let hasStart: Bool
        var content: [UInt8] = []
        var length = 0

        mutating func append(_ bytes: [UInt8]) {
            length += bytes.count
            if length > SysExAssembler.maximumSize {
                content = []
            } else {
                content.append(contentsOf: bytes)
            }
        }

        func message(hasEnd: Bool) -> Message {
            Message(content: content, extent: SysExExtent(length: length, hasStart: hasStart, hasEnd: hasEnd))
        }
    }

    private var pending: [UInt8: Pending] = [:]

    public init() {}

    /// Returns what ends with `m`, in order: the message that `m` finishes, and before it an unfinished
    /// one of the same group that a new start shows to be without its end. Fragments without a start
    /// are joined as well.
    public mutating func feed(_ m: MIDIMessage) -> [Message] {
        guard case .sysExFragment(let group, let status, let bytes) = m else { return [] }
        var result: [Message] = []
        if status < 2, let unfinished = pending.removeValue(forKey: group) { result.append(unfinished.message(hasEnd: false)) }
        // In place, so that appending does not copy what is there.
        pending[group, default: Pending(hasStart: status < 2)].append(bytes)
        if status == 0 || status == 3, let ended = pending.removeValue(forKey: group) { result.append(ended.message(hasEnd: true)) }
        return result
    }

    /// To be called when the rest cannot come any more in a group. Returns what is unfinished there.
    public mutating func finish(group: UInt8) -> Message? {
        guard !pending.isEmpty else { return nil }
        return pending.removeValue(forKey: group)?.message(hasEnd: false)
    }

    /// To be called when the rest cannot come any more. Returns what is unfinished.
    public mutating func finish() -> [Message] {
        let rest = pending.sorted { $0.key < $1.key }.map { $0.value.message(hasEnd: false) }
        pending.removeAll()
        return rest
    }
}
