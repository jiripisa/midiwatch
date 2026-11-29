/// What a panel shows of a port's state, without its history. Copied out of the state in one go,
/// so that nothing is built while the state is locked.
public struct PortSnapshot: Sendable {
    public var channels: [ChannelKey: ChannelState] = [:]
    public var notes = NoteTracker()
    public var clock = ClockTracker()
    /// The time of the last message of each kind.
    public var seenKinds: [MessageKind: Double] = [:]
    /// The newest entry of the history.
    public var newestEntry: Int?
    /// The time of the oldest entry of the history.
    public var oldestTime: Double?

    /// Of a port that received nothing.
    public init() {}

    public init(_ state: PortState) {
        channels = state.channels
        notes = state.notes
        clock = state.clock
        seenKinds = state.seenKinds
        // The newest entry is always a top-level one: only a newer one can claim an entry.
        newestEntry = state.history.entries(matching: Set(MessageKind.allCases), limit: 1, before: nil).first?.id
        oldestTime = state.history.oldestTime
    }

    /// The time of a section's newest message of any kind, 0 when there is none.
    public func lastActivity(of section: SectionID) -> Double {
        channels(of: section).map(\.value.lastActivity).max() ?? 0
    }

    fileprivate func channels(of section: SectionID) -> [(key: ChannelKey, value: ChannelState)] {
        switch section {
        case .all: channels.sorted { $0.key < $1.key }
        case .channel(let key): channels[key].map { [(key, $0)] } ?? []
        }
    }
}

// MARK: - What is there

public enum PanelRules {
    /// A port has a panel when it has received a message of a kind the filter lets through.
    public static func hasPanel(
        firstSeen: Double?, seen: some Sequence<MessageKind>, enabled: Set<MessageKind>
    ) -> Bool {
        firstSeen != nil && seen.contains(where: enabled.contains)
    }
}

public enum SectionRules {
    /// The sections of a panel in order: All, and each channel that received a message of a kind
    /// the filter lets through.
    public static func sections(_ channels: [ChannelKey: ChannelState], enabled: Set<MessageKind>) -> [SectionID] {
        [.all] + channels.filter { !$0.value.seenKinds.isDisjoint(with: enabled) }.keys.sorted().map(SectionID.channel)
    }

    /// All is hidden by itself until there are two channel sections. What the user set wins.
    public static func isHidden(_ section: SectionID, _ settings: SectionSettings, channelCount: Int) -> Bool {
        settings.isHidden ?? (section == .all && channelCount < 2)
    }
}

// MARK: - Sections

/// A sounding key. In the All section there can be several of one note, from different channels.
public struct SoundingKey: Equatable, Sendable {
    public let note: UInt8
    public let channel: ChannelKey
    public let velocity: Double
    /// 0...1: the velocity, or the key's poly pressure once there is any.
    public let brightness: Double

    public init(note: UInt8, channel: ChannelKey, velocity: Double, brightness: Double) {
        self.note = note
        self.channel = channel
        self.velocity = velocity
        self.brightness = brightness
    }
}

/// The small indicators of a channel; what it has not received is nil.
public struct ChannelIndicators: Equatable, Sendable {
    public let channel: ChannelKey
    public let pitchBend: ControlValue?
    public let pressure: ControlValue?
    public let program: UInt8?
}

/// What a section shows, but for its roll.
public struct SectionContent: Equatable, Sendable {
    /// By control, then by channel.
    public let knobs: [KnobState]
    public let lastMovedKnob: KnobKey?
    /// By channel; a channel with nothing to show has none.
    public let indicators: [ChannelIndicators]
    /// By note, then by channel.
    public let keys: [SoundingKey]
    /// Whether there is a keyboard and a roll.
    public let hasNotes: Bool
    /// From the lowest to the highest note that was played.
    public let playedNotes: ClosedRange<UInt8>?
    /// When the first note began; nil when there was none.
    public let firstNote: Double?

    /// `enabled` is the filter of the panel.
    public init(_ section: SectionID, _ port: PortSnapshot, enabled: Set<MessageKind>) {
        let channels = port.channels(of: section)
        knobs = !enabled.contains(.controllers) ? [] : channels.flatMap(\.value.knobs)
            .sorted { ($0.key.control, $0.key.channel) < ($1.key.control, $1.key.channel) }
        lastMovedKnob = knobs.max { $0.lastMoved < $1.lastMoved }?.key

        let showsAftertouch = enabled.contains(.aftertouch)
        indicators = channels.compactMap { key, channel in
            let indicators = ChannelIndicators(
                channel: key,
                pitchBend: enabled.contains(.pitchBend) ? channel.pitchBend : nil,
                pressure: showsAftertouch ? channel.pressure : nil,
                program: enabled.contains(.program) ? channel.program : nil
            )
            let isEmpty = indicators.pitchBend == nil && indicators.pressure == nil && indicators.program == nil
            return isEmpty ? nil : indicators
        }

        hasNotes = section.hasNotes(port, enabled: enabled)
        playedNotes = !hasNotes ? nil : channels.compactMap(\.value.playedNotes).reduce(nil) { range, played in
            min(range?.lowerBound ?? played.lowerBound, played.lowerBound)
                ... max(range?.upperBound ?? played.upperBound, played.upperBound)
        }
        firstNote = !hasNotes ? nil : channels.compactMap(\.value.firstNote).min()
        keys = !hasNotes ? [] : port.notes.sounding(section.channel)
            .map { span in
                let pressure = showsAftertouch ? port.channels[span.channel]?.polyPressure[span.note] : nil
                return SoundingKey(
                    note: span.note, channel: span.channel, velocity: span.velocity,
                    brightness: pressure?.normalized ?? span.velocity
                )
            }
            .sorted { ($0.note, $0.channel) < ($1.note, $1.channel) }
    }
}

/// What the roll of a section draws.
public struct RollSource: Sendable {
    private let notes: NoteTracker
    private let channel: ChannelKey?

    /// Nil when the section has no roll.
    public init?(_ section: SectionID, _ port: PortSnapshot, enabled: Set<MessageKind>) {
        guard section.hasNotes(port, enabled: enabled) else { return nil }
        notes = port.notes
        channel = section.channel
    }

    /// See `NoteTracker.spans`.
    public func spans(in range: ClosedRange<Double>) -> [NoteSpan] {
        notes.spans(in: range, channel: channel)
    }
}

private extension SectionID {
    var channel: ChannelKey? {
        if case .channel(let key) = self { key } else { nil }
    }

    func hasNotes(_ port: PortSnapshot, enabled: Set<MessageKind>) -> Bool {
        enabled.contains(.notes) && port.channels(of: self).contains { $0.value.seenKinds.contains(.notes) }
    }
}

// MARK: - The panel's header

/// The clock of a panel.
public struct ClockDisplay: Equatable, Sendable {
    /// With one decimal.
    public let bpm: Double?
    /// The lamp is lit.
    public let isRunning: Bool
    /// The lamp blinks.
    public let isOnBeat: Bool

    public init(bpm: Double?, isRunning: Bool, isOnBeat: Bool) {
        self.bpm = bpm
        self.isRunning = isRunning
        self.isOnBeat = isOnBeat
    }

    /// Nil when there has been no clock, or the filter hides it. Unless `isLive`, time stands still
    /// and nothing blinks.
    public init?(_ port: PortSnapshot, enabled: Set<MessageKind>, now: Double, isLive: Bool) {
        guard enabled.contains(.clock), port.seenKinds[.clock] != nil else { return nil }
        self.init(
            bpm: port.clock.bpm(now: now).map { ($0 * 10).rounded() / 10 },
            isRunning: port.clock.isRunning(now: now),
            isOnBeat: isLive && port.clock.beatFlash(now: now)
        )
    }
}

/// Bar and beat, both from 1.
public struct SongPosition: Equatable, Sendable {
    public let bar: Int
    public let beat: Int

    public init(bar: Int, beat: Int) {
        self.bar = bar
        self.beat = beat
    }

    /// Of a Song Position Pointer; 4/4 is assumed.
    public init(sixteenths: UInt16) {
        let beats = Int(sixteenths) / 4
        self.init(bar: beats / ClockTracker.beatsPerBar + 1, beat: beats % ClockTracker.beatsPerBar + 1)
    }
}

/// The transport of a panel.
public struct TransportDisplay: Equatable, Sendable {
    /// Seconds that Continue flashes.
    static let flashDuration = 0.5

    public let state: Transport
    /// Nil while it is not known.
    public let position: SongPosition?
    public let isContinueFlash: Bool

    /// Nil when there has been no transport message, or the filter hides them. Unless `isLive`,
    /// time stands still and nothing flashes.
    public init?(_ port: PortSnapshot, enabled: Set<MessageKind>, now: Double, isLive: Bool) {
        guard enabled.contains(.transport), port.seenKinds[.transport] != nil else { return nil }
        state = port.clock.transport
        position = port.clock.position.map { SongPosition(bar: $0.bar, beat: $0.beat) }
        isContinueFlash = isLive && state == .playing
            && port.clock.lastContinue.map { now - $0 < Self.flashDuration } == true
    }
}

public enum ActivityLamp {
    /// Seconds that a lamp is lit after a message.
    static let duration = 0.15

    public static func isLit(lastActivity: Double, now: Double) -> Bool {
        lastActivity > 0 && now - lastActivity < duration
    }
}

// MARK: - The main clock

/// The app-wide clock that the grid of all rolls follows.
public enum MainClock {

    public struct Candidate: Sendable {
        let id: PortID
        let firstSeen: Double?
        let isOnline: Bool
        /// Ticks are arriving.
        let isRunning: Bool

        public init(id: PortID, firstSeen: Double?, isOnline: Bool, isRunning: Bool) {
            self.id = id
            self.firstSeen = firstSeen
            self.isOnline = isOnline
            self.isRunning = isRunning
        }
    }

    /// The port the user chose, otherwise the one seen first of those with a running clock. Nil,
    /// for a grid in seconds, when there is none, and when the chosen one's clock is not there.
    public static func port(chosen: PortID?, among ports: [Candidate]) -> PortID? {
        ports.filter { $0.isOnline && $0.isRunning && (chosen == nil || $0.id == chosen) }
            .compactMap { port in port.firstSeen.map { (seen: $0, id: port.id) } }
            .min { ($0.seen, $0.id.rawValue) < ($1.seen, $1.id.rawValue) }?.id
    }
}
