/// What a knob controls: a plain controller or a composed (N)RPN parameter.
/// Ordered by control: CC by number, then NRPN by number, then RPN by number.
public enum Control: Hashable, Comparable, Sendable {
    case cc(UInt8)
    case parameter(ParameterID)

    private var order: (Int, UInt16) {
        switch self {
        case .cc(let n): (0, UInt16(n))
        case .parameter(.nrpn(let n)): (1, n)
        case .parameter(.rpn(let n)): (2, n)
        }
    }

    public static func < (lhs: Control, rhs: Control) -> Bool { lhs.order < rhs.order }
}

public struct KnobKey: Hashable, Sendable {
    public let channel: ChannelKey
    public let control: Control

    public init(channel: ChannelKey, control: Control) {
        self.channel = channel
        self.control = control
    }
}

public struct KnobState: Equatable, Sendable {
    public let key: KnobKey
    public var value: ControlValue
    /// The time of the last message of this knob, also when the value did not change.
    public var lastMoved: Double

    public init(key: KnobKey, value: ControlValue, lastMoved: Double) {
        self.key = key
        self.value = value
        self.lastMoved = lastMoved
    }
}

public struct ChannelState: Sendable {
    /// Sorted by control.
    public var knobs: [KnobState] = []
    public var pitchBend: ControlValue?
    public var pressure: ControlValue?
    public var polyPressure: [UInt8: ControlValue] = [:]
    public var program: UInt8?
    public var lastActivity: Double = 0
    /// The kinds of the messages it received.
    public var seenKinds: Set<MessageKind> = []
    /// From the lowest to the highest note that was played; nil before the first one.
    public var playedNotes: ClosedRange<UInt8>?
    /// When its first note began; nil before that.
    public var firstNote: Double?

    public init() {}
}

/// Everything the panel of one MIDI port shows, built from its raw packets.
public struct PortState: Sendable {
    /// Stored messages between two prunes of the note spans.
    static let pruneInterval = 1024

    public var channels: [ChannelKey: ChannelState] = [:]
    public var notes = NoteTracker()
    public var clock = ClockTracker()
    public var history: History
    /// The time of the last message of each kind.
    public var seenKinds: [MessageKind: Double] = [:]
    /// Packets lost before they were read; mirrored by the engine.
    public var lost = 0

    private var parameters = ParameterAssembler()
    private var sysEx = SysExAssembler()
    private var links: [ChannelKey: ParameterLinks] = [:]
    private var storedSincePrune = 0

    /// What of the raw parameter CCs of one channel is still unclaimed by a composed line.
    private struct ParameterLinks: Sendable {
        var nrpnMSB: Int?
        var nrpnLSB: Int?
        var rpnMSB: Int?
        var rpnLSB: Int?
        /// The composed line of the last CC 6 and when it arrived; any other message on the
        /// channel clears it.
        var lastSix: (parameter: ParameterID, id: Int, time: Double)?
    }

    /// A data entry LSB following its MSB within this time belongs to the same line.
    private static let pairWindow = 0.010

    public init(history: History = History()) {
        self.history = history
    }

    /// False for what is no activity and changes nothing: Active Sensing, and utility messages and
    /// NOOP. A fragment of a SysEx is activity, although the state shows it only when it ends.
    @discardableResult
    public mutating func apply(_ p: RawPacket, seconds: Double) -> Bool {
        guard let message = UMPDecoder.decode(p), message != .activeSensing else { return false }
        if case .sysExFragment = message {
            for message in sysEx.feed(message) { store(message, at: seconds) }
            return true
        }
        // (What comes of an 8-bit SysEx is stored packet by packet, so none of it can be missing.)
        if let group = UMPDecoder.groupWithoutSysEx(p), let unfinished = sysEx.finish(group: group) {
            store(unfinished, at: seconds)
        }
        if let kind = message.kind { seenKinds[kind] = seconds }
        switch message {
        case .clock: clock.tick(at: seconds)
        case .start: clock.start(at: seconds)
        case .continuePlay: clock.continuePlay(at: seconds)
        case .stop: clock.stop(at: seconds)
        case .songPosition(let position): clock.songPosition(position)
        default: break
        }
        if let key = message.channel {
            applyChannel(message, key, seconds)
        } else if message != .clock {
            store(message, at: seconds)
        }
        return true
    }

    /// Ends the sounding notes at `at` and clears the poly pressure of every channel.
    public mutating func endAllNotes(at: Double) {
        notes.endAll(at: at)
        for key in channels.keys { channels[key]?.polyPressure.removeAll() }
    }

    /// Call when the stream is no longer continuous (monitoring stopped and restarted): ends the
    /// sounding notes, clears all poly pressure, stores an unfinished SysEx as far as it came, and
    /// drops the parameter selections and the claims of raw CCs. Knobs, history, clock and seenKinds
    /// stay.
    public mutating func breakContinuity(at: Double) {
        endAllNotes(at: at)
        for message in sysEx.finish() { store(message, at: at) }
        parameters = ParameterAssembler()
        links.removeAll()
    }

    // MARK: Channel messages

    private mutating func applyChannel(_ m: MIDIMessage, _ key: ChannelKey, _ time: Double) {
        let composed = parameters.feed(m)
        let isParameterPart = parameters.isParameterController(m)
        var channel = channels[key] ?? ChannelState()
        channel.lastActivity = time
        if let kind = m.kind { channel.seenKinds.insert(kind) }
        let pendingSix = links[key]?.lastSix
        links[key]?.lastSix = nil

        switch m {
        case .noteOn(_, let note, let velocity):
            notes.noteOn(key, note, velocity: velocity.normalized, at: time)
            let played = channel.playedNotes ?? note...note
            channel.playedNotes = min(played.lowerBound, note)...max(played.upperBound, note)
            channel.firstNote = min(channel.firstNote ?? time, time)
            channel.polyPressure[note] = nil
        case .noteOff(_, let note, _):
            notes.noteOff(key, note, at: time)
            channel.polyPressure[note] = nil
        case .polyPressure(_, let note, let value):
            channel.polyPressure[note] = value
        case .channelPressure(_, let value):
            channel.pressure = value
        case .pitchBend(_, let value):
            channel.pitchBend = value
        case .program(_, let number):
            channel.program = number
        case .parameter(_, let id, let value):
            setKnob(&channel, key, .parameter(id), value, time)
        case .controller(_, let number, let value):
            if number == 120 || number == 123 {
                notes.endAll(key, at: time)
                channel.polyPressure.removeAll()
            }
            if !isParameterPart { setKnob(&channel, key, .cc(number), value, time) }
        default:
            break
        }
        if let composed, case .parameter(_, let id, let value) = composed {
            setKnob(&channel, key, .parameter(id), value, time)
        }
        channels[key] = channel

        guard let rawID = store(m, at: time) else { return }
        guard case .controller(_, let number, let value) = m, value.bits == 7 else { return }
        var link = links[key] ?? ParameterLinks()
        switch number {
        case 99: link.nrpnMSB = rawID
        case 98: link.nrpnLSB = rawID
        case 101: link.rpnMSB = rawID
        case 100: link.rpnLSB = rawID
        default: break
        }
        if let composed, case .parameter(_, let id, _) = composed {
            var claimed: [Int] = []
            switch id {
            case .nrpn: claimed += [link.nrpnMSB, link.nrpnLSB].compactMap { $0 }; link.nrpnMSB = nil; link.nrpnLSB = nil
            case .rpn: claimed += [link.rpnMSB, link.rpnLSB].compactMap { $0 }; link.rpnMSB = nil; link.rpnLSB = nil
            }
            if number == 38, let six = pendingSix, six.parameter == id,
               time - six.time <= Self.pairWindow + 1e-9 {
                claimed.append(six.id)
            }
            if number == 6 { link.lastSix = (id, rawID, time) }
            history.compose(composed, onto: rawID, claiming: claimed)
        }
        links[key] = link
    }

    /// Creates or updates the knob, keeping `knobs` sorted by control.
    private func setKnob(_ channel: inout ChannelState, _ key: ChannelKey, _ control: Control,
                         _ value: ControlValue, _ time: Double) {
        if let i = channel.knobs.firstIndex(where: { $0.key.control == control }) {
            channel.knobs[i].value = value
            channel.knobs[i].lastMoved = time
        } else {
            let knob = KnobState(key: KnobKey(channel: key, control: control), value: value, lastMoved: time)
            let at = channel.knobs.firstIndex { $0.key.control > control } ?? channel.knobs.count
            channel.knobs.insert(knob, at: at)
        }
    }

    // MARK: History

    private mutating func store(_ message: SysExAssembler.Message, at time: Double) {
        store(.sysEx(message.content), message.extent, at: time)
        seenKinds[.sysEx] = time
    }

    @discardableResult
    private mutating func store(_ m: MIDIMessage, _ sysEx: SysExExtent? = nil, at time: Double) -> Int? {
        guard let id = history.append(m, sysEx, at: time) else { return nil }
        storedSincePrune += 1
        if storedSincePrune >= Self.pruneInterval {
            storedSincePrune = 0
            if let oldest = history.oldestTime { notes.prune(before: oldest) }
        }
        return id
    }
}
