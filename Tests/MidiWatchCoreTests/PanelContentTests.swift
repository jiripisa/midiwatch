import Testing
@testable import MidiWatchCore

@Suite("PanelContent")
struct PanelContentTests {

    private let every = Set(MessageKind.allCases)
    private func key(_ channel: UInt8, group: UInt8 = 0) -> ChannelKey { ChannelKey(group: group, channel: channel) }

    /// A state that received MIDI 1.0 messages, given as status, channel, data, one second apart.
    private func snapshot(_ messages: (UInt32, UInt32, UInt32, UInt32)...) -> PortSnapshot {
        var state = PortState()
        for (index, (status, channel, d1, d2)) in messages.enumerated() {
            let word = 0x2000_0000 | status << 20 | channel << 16 | d1 << 8 | d2
            state.apply(RawPacket(timestamp: 0, wordCount: 1, words: (word, 0, 0, 0)), seconds: Double(index + 1))
        }
        return PortSnapshot(state)
    }

    private func realTime(_ words: (UInt32, Double)...) -> PortState {
        var state = PortState()
        for (word, time) in words {
            state.apply(RawPacket(timestamp: 0, wordCount: 1, words: (word, 0, 0, 0)), seconds: time)
        }
        return state
    }

    // MARK: What is there

    @Test("A panel needs a first message and a message of an enabled kind")
    func hasPanel() {
        #expect(PanelRules.hasPanel(firstSeen: 1, seen: [.clock, .notes], enabled: [.notes]))
        #expect(!PanelRules.hasPanel(firstSeen: nil, seen: [.notes], enabled: [.notes]))
        #expect(!PanelRules.hasPanel(firstSeen: 1, seen: [.clock], enabled: [.notes]))
        #expect(!PanelRules.hasPanel(firstSeen: 1, seen: [], enabled: every))
        #expect(!PanelRules.hasPanel(firstSeen: 1, seen: [.notes], enabled: []))
    }

    @Test("All comes first, then the channels that received an enabled kind, by group and channel")
    func sections() {
        var channels: [ChannelKey: ChannelState] = [:]
        let kindsByChannel: [ChannelKey: Set<MessageKind>] = [
            key(0, group: 1): [.notes], key(9): [.notes], key(2): [.controllers, .notes], key(3): [.program],
        ]
        for (key, kinds) in kindsByChannel {
            var channel = ChannelState()
            channel.seenKinds = kinds
            channels[key] = channel
        }
        #expect(SectionRules.sections(channels, enabled: [.notes])
            == [.all, .channel(key(2)), .channel(key(9)), .channel(key(0, group: 1))])
        #expect(SectionRules.sections(channels, enabled: [.program]) == [.all, .channel(key(3))])
        #expect(SectionRules.sections(channels, enabled: []) == [.all])
    }

    @Test("All is hidden by itself below two channels; what the user set wins", arguments: 0...3)
    func hidden(count: Int) {
        let isHidden = { SectionRules.isHidden($0, SectionSettings(isHidden: $1), channelCount: count) }
        #expect(isHidden(.all, nil) == (count < 2))
        #expect(isHidden(.all, true) && !isHidden(.all, false))
        let channel = SectionID.channel(key(0))
        #expect(!isHidden(channel, nil) && isHidden(channel, true) && !isHidden(channel, false))
    }

    // MARK: Sections

    @Test("A channel section shows its channel, All shows every channel")
    func content() throws {
        let shown = snapshot(
            (0xB, 1, 74, 10), (0xB, 0, 74, 20), (0xB, 0, 7, 30), (0xE, 0, 0, 64), (0xD, 1, 9, 0), (0xC, 1, 5, 0),
            (0x9, 1, 60, 127), (0x9, 0, 60, 64), (0x9, 0, 40, 1), (0x8, 0, 40, 0), (0xB, 1, 1, 1)
        )
        let one = SectionContent(.channel(key(0)), shown, enabled: every)
        #expect(one.knobs.map(\.key.control) == [.cc(7), .cc(74)] && one.knobs.allSatisfy { $0.key.channel == key(0) })
        #expect(one.lastMovedKnob == KnobKey(channel: key(0), control: .cc(7)))
        #expect(one.indicators.map(\.channel) == [key(0)])
        #expect(one.indicators[0].pitchBend?.raw == 64 << 7 && one.indicators[0].pressure == nil)
        #expect(one.keys.map(\.note) == [60] && one.hasNotes && one.playedNotes == 40...60)
        #expect(shown.lastActivity(of: .channel(key(0))) == 10)

        let all = SectionContent(.all, shown, enabled: every)
        #expect(all.knobs.map(\.key) == [
            KnobKey(channel: key(1), control: .cc(1)), KnobKey(channel: key(0), control: .cc(7)),
            KnobKey(channel: key(0), control: .cc(74)), KnobKey(channel: key(1), control: .cc(74)),
        ])
        #expect(all.lastMovedKnob == KnobKey(channel: key(1), control: .cc(1)))
        #expect(all.indicators.map(\.channel) == [key(0), key(1)])
        #expect(all.indicators[1].pressure?.raw == 9 && all.indicators[1].program == 5)
        #expect(all.keys.map(\.channel) == [key(0), key(1)] && all.keys.map(\.note) == [60, 60])
        let first = shown.channels.compactMapValues(\.firstNote)
        #expect(one.firstNote == first[key(0)] && all.firstNote == first.values.min() && all.firstNote != one.firstNote)
        #expect(SectionContent(.all, shown, enabled: [.controllers]).firstNote == nil)
        #expect(all.playedNotes == 40...60 && shown.lastActivity(of: .all) == 11)
    }

    @Test("A section without notes has no keyboard and no roll")
    func noNotes() {
        let shown = snapshot((0xB, 0, 74, 10), (0x9, 1, 60, 1))
        let content = SectionContent(.channel(key(0)), shown, enabled: every)
        #expect(!content.hasNotes && content.playedNotes == nil && content.lastMovedKnob != nil)
        #expect(RollSource(.channel(key(0)), shown, enabled: every) == nil)
        #expect(SectionContent(.all, shown, enabled: every).hasNotes)
        #expect(SectionContent(.channel(key(7)), shown, enabled: every).knobs.isEmpty)
        #expect(shown.lastActivity(of: .channel(key(7))) == 0)
    }

    @Test("Each disabled kind hides its display and nothing else", arguments: MessageKind.allCases)
    func filter(kind: MessageKind) {
        let shown = snapshot(
            (0xB, 0, 74, 10), (0xE, 0, 0, 64), (0xD, 0, 9, 0), (0xC, 0, 5, 0), (0x9, 0, 60, 127), (0xA, 0, 60, 0)
        )
        for id in [SectionID.all, .channel(key(0))] {
            let content = SectionContent(id, shown, enabled: every.subtracting([kind]))
            #expect(content.knobs.isEmpty == (kind == .controllers))
            #expect((content.lastMovedKnob == nil) == (kind == .controllers))
            #expect(content.keys.isEmpty == (kind == .notes) && content.hasNotes == (kind != .notes))
            #expect((content.playedNotes == nil) == (kind == .notes))
            #expect((RollSource(id, shown, enabled: every.subtracting([kind])) == nil) == (kind == .notes))
            #expect((content.indicators.first?.pitchBend == nil) == (kind == .pitchBend))
            #expect((content.indicators.first?.pressure == nil) == (kind == .aftertouch))
            #expect((content.indicators.first?.program == nil) == (kind == .program))
            if kind != .notes { #expect(content.keys[0].brightness == (kind == .aftertouch ? 1 : 0)) }
        }
        #expect(SectionContent(.all, shown, enabled: [.notes]).indicators.isEmpty)
    }

    @Test("Key brightness is the velocity, or the poly pressure of that key on that channel")
    func brightness() {
        let shown = snapshot((0x9, 0, 60, 127), (0x9, 1, 60, 127), (0x9, 0, 61, 127), (0xA, 1, 60, 0))
        let keys = SectionContent(.all, shown, enabled: every).keys
        #expect(keys.map(\.brightness) == [1, 0, 1] && keys.allSatisfy { $0.velocity == 1 })
    }

    @Test("The roll gives the spans of its section by time")
    func roll() throws {
        let shown = snapshot((0x9, 0, 60, 127), (0x8, 0, 60, 0), (0x9, 1, 61, 127))
        let all = try #require(RollSource(.all, shown, enabled: every))
        #expect(all.spans(in: 0...10).map(\.note) == [60, 61] && all.spans(in: 2.5...10).map(\.note) == [61])
        let channel = try #require(RollSource(.channel(key(0)), shown, enabled: every))
        #expect(channel.spans(in: 0...10).map(\.note) == [60])
    }

    // MARK: The panel's header

    @Test("The clock shows BPM with one decimal, its lamp, and the beat")
    func clock() throws {
        var state = PortState()
        for n in 0...24 { state.clock.tick(at: 1 + Double(n) * 0.0208) }
        state.seenKinds[.clock] = 1
        let end = 1 + 24 * 0.0208
        let shown = PortSnapshot(state)
        let clock = try #require(ClockDisplay(shown, enabled: every, now: end, isLive: true))
        #expect(clock.isRunning && clock.isOnBeat && clock.bpm == 120.2)
        #expect(ClockDisplay(shown, enabled: every, now: end, isLive: false)?.isOnBeat == false)
        #expect(ClockDisplay(shown, enabled: every, now: end + 0.5, isLive: true)?.isOnBeat == false)
        #expect(ClockDisplay(shown, enabled: every, now: end + 1.1, isLive: true)
            == ClockDisplay(bpm: nil, isRunning: false, isOnBeat: false))
        #expect(ClockDisplay(shown, enabled: every.subtracting([.clock]), now: end, isLive: true) == nil)
        #expect(ClockDisplay(PortSnapshot(), enabled: every, now: end, isLive: true) == nil)
    }

    @Test("Transport shows what it is, the position, and a flash for Continue")
    func transport() throws {
        let start = PortSnapshot(realTime((0x10FA_0000, 1)))
        let display = try #require(TransportDisplay(start, enabled: every, now: 1, isLive: true))
        #expect(display.state == .playing && display.position == SongPosition(bar: 1, beat: 1) && !display.isContinueFlash)

        let shown = PortSnapshot(realTime((0x10F2_1400, 1), (0x10FB_0000, 2)))
        let resumed = try #require(TransportDisplay(shown, enabled: every, now: 2.1, isLive: true))
        #expect(resumed.state == .playing && resumed.position == SongPosition(bar: 2, beat: 2) && resumed.isContinueFlash)
        #expect(TransportDisplay(shown, enabled: every, now: 4, isLive: true)?.isContinueFlash == false)
        #expect(TransportDisplay(shown, enabled: every, now: 2.1, isLive: false)?.isContinueFlash == false)

        let stopped = PortSnapshot(realTime((0x10FC_0000, 1)))
        #expect(TransportDisplay(stopped, enabled: every, now: 1, isLive: true)?.state == .stopped)
        #expect(TransportDisplay(stopped, enabled: [.clock], now: 1, isLive: true) == nil)
        #expect(TransportDisplay(PortSnapshot(), enabled: every, now: 1, isLive: true) == nil)
    }

    @Test("A snapshot knows the newest log entry")
    func newestEntry() {
        #expect(PortSnapshot(PortState()).newestEntry == nil)
        #expect(snapshot((0xB, 0, 74, 10), (0xB, 0, 74, 11)).newestEntry == 1)
    }

    // MARK: The main clock

    private func port(_ n: Int32, seen: Double?, online: Bool = true, running: Bool = true) -> MainClock.Candidate {
        MainClock.Candidate(id: PortID(rawValue: n), firstSeen: seen, isOnline: online, isRunning: running)
    }

    @Test("Automatic: the port that was seen first of those with a running clock")
    func automaticClock() {
        #expect(MainClock.port(chosen: nil, among: [port(1, seen: 5), port(2, seen: 3)]) == PortID(rawValue: 2))
        #expect(MainClock.port(chosen: nil, among: [port(1, seen: 5), port(2, seen: 3, running: false)])
            == PortID(rawValue: 1))
        #expect(MainClock.port(chosen: nil, among: [port(4, seen: 5), port(3, seen: 5)]) == PortID(rawValue: 3))
        #expect(MainClock.port(chosen: nil, among: [port(1, seen: 5, online: false), port(2, seen: nil)]) == nil)
        #expect(MainClock.port(chosen: nil, among: []) == nil)
    }

    @Test("A chosen port that is absent, offline or without a running clock is not replaced by another one")
    func chosenClock() {
        let chosen = PortID(rawValue: 1), other = port(2, seen: 1)
        #expect(MainClock.port(chosen: chosen, among: [other, port(1, seen: 9)]) == chosen)
        #expect(MainClock.port(chosen: chosen, among: [other]) == nil)
        #expect(MainClock.port(chosen: chosen, among: [other, port(1, seen: 9, running: false)]) == nil)
        #expect(MainClock.port(chosen: chosen, among: [other, port(1, seen: 9, online: false)]) == nil)
    }
}
