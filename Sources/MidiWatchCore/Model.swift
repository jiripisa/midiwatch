/// A MIDI source (or destination) endpoint, identified by its CoreMIDI unique ID.
public struct PortID: Hashable, Codable, Sendable {
    public let rawValue: Int32

    public init(rawValue: Int32) {
        self.rawValue = rawValue
    }
}

/// A UMP group and channel, both 0-based.
public struct ChannelKey: Hashable, Comparable, Sendable {
    public let group: UInt8
    public let channel: UInt8

    public init(group: UInt8, channel: UInt8) {
        self.group = group
        self.channel = channel
    }

    public static func < (lhs: ChannelKey, rhs: ChannelKey) -> Bool {
        (lhs.group, lhs.channel) < (rhs.group, rhs.channel)
    }
}

/// A controller value at its native resolution (7, 14, 16 or 32 bits).
public struct ControlValue: Equatable, Sendable {
    public let raw: UInt32
    public let bits: UInt8

    public init(raw: UInt32, bits: UInt8) {
        self.raw = raw
        self.bits = bits
    }

    /// The value scaled to 0...1.
    public var normalized: Double {
        let maximum = (UInt64(1) << UInt64(bits)) - 1
        return Double(raw) / Double(maximum)
    }
}

/// A registered (RPN) or assignable (NRPN) parameter; the payload is bank * 128 + index.
public enum ParameterID: Hashable, Sendable {
    case nrpn(UInt16)
    case rpn(UInt16)
}

/// The groups the user can mute, filter and hide.
public enum MessageKind: String, CaseIterable, Codable, Sendable {
    case notes, controllers, pitchBend, aftertouch, program, clock, transport, sysEx, other
}

public enum MIDIMessage: Equatable, Sendable {
    case noteOn(ChannelKey, note: UInt8, velocity: ControlValue)
    case noteOff(ChannelKey, note: UInt8, velocity: ControlValue)
    case polyPressure(ChannelKey, note: UInt8, ControlValue)
    case channelPressure(ChannelKey, ControlValue)
    case controller(ChannelKey, number: UInt8, ControlValue)
    case parameter(ChannelKey, ParameterID, ControlValue)
    case program(ChannelKey, UInt8)
    case pitchBend(ChannelKey, ControlValue)
    case clock
    case start
    case continuePlay
    case stop
    case songPosition(UInt16)
    case songSelect(UInt8)
    case tuneRequest
    /// One of the eight pieces of an MTC time, with its four bits.
    case quarterFrame(piece: UInt8, value: UInt8)
    case systemReset
    case activeSensing
    /// One UMP type 3 packet; `status` is 0 complete, 1 start, 2 continue, 3 end.
    case sysExFragment(group: UInt8, status: UInt8, bytes: [UInt8])
    case sysEx([UInt8])
    case other([UInt32])

    /// The kind used by mute, filter and hide; nil for active sensing, which is never shown.
    public var kind: MessageKind? {
        switch self {
        case .noteOn, .noteOff: .notes
        case .polyPressure, .channelPressure: .aftertouch
        case .controller, .parameter: .controllers
        case .program: .program
        case .pitchBend: .pitchBend
        case .clock: .clock
        case .start, .continuePlay, .stop, .songPosition: .transport
        case .activeSensing: nil
        case .sysExFragment, .sysEx: .sysEx
        case .songSelect, .tuneRequest, .quarterFrame, .systemReset, .other: .other
        }
    }

    public var channel: ChannelKey? {
        switch self {
        case .noteOn(let key, _, _), .noteOff(let key, _, _),
             .polyPressure(let key, _, _), .channelPressure(let key, _),
             .controller(let key, _, _), .parameter(let key, _, _),
             .program(let key, _), .pitchBend(let key, _):
            key
        default:
            nil
        }
    }
}

/// One Universal MIDI Packet as delivered by CoreMIDI; only the first `wordCount` words are valid.
public struct RawPacket: Sendable {
    public var timestamp: UInt64
    public var wordCount: UInt8
    public var words: (UInt32, UInt32, UInt32, UInt32)
    /// All that its ring had lost before this one came; set by the ring. (It takes no room, as it fits
    /// into the padding.)
    package var totalLost: UInt32 = 0

    public init(timestamp: UInt64, wordCount: UInt8, words: (UInt32, UInt32, UInt32, UInt32)) {
        self.timestamp = timestamp
        self.wordCount = wordCount
        self.words = words
    }

    /// Stands between the messages of two links of one source: the stream is interrupted here.
    /// No message has 0 words, so none can be mistaken for it.
    package static func boundary(at timestamp: UInt64) -> RawPacket {
        RawPacket(timestamp: timestamp, wordCount: 0, words: (0, 0, 0, 0))
    }

    /// Stands where messages were lost. No ring holds one; what reads the rings makes it.
    package static func loss(_ count: UInt32, at timestamp: UInt64) -> RawPacket {
        RawPacket(timestamp: timestamp, wordCount: 0, words: (count, 0, 0, 0))
    }

    /// A boundary or a loss.
    package var isMark: Bool { wordCount == 0 }
    public var isBoundary: Bool { isMark && words.0 == 0 }
    /// Of a loss, how many messages.
    package var lossCount: Int { Int(words.0) }
}
