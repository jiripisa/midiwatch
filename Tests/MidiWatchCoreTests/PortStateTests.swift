import Testing
@testable import MidiWatchCore

@Suite("PortState")
struct PortStateTests {

    private func packet(_ w0: UInt32, _ w1: UInt32 = 0, count: UInt8 = 1) -> RawPacket {
        RawPacket(timestamp: 0, wordCount: count, words: (w0, w1, 0, 0))
    }

    /// MIDI 1.0 channel voice message in a type 2 packet.
    private func midi1(_ status: UInt32, group: UInt32 = 0, channel: UInt32 = 0, _ d1: UInt32, _ d2: UInt32 = 0) -> RawPacket {
        packet(0x2000_0000 | group << 24 | status << 20 | channel << 16 | d1 << 8 | d2)
    }

    private func cc(_ number: UInt32, _ value: UInt32, group: UInt32 = 0, channel: UInt32 = 0) -> RawPacket {
        midi1(0xB, group: group, channel: channel, number, value)
    }

    private func noteOn(_ note: UInt32, channel: UInt32 = 0) -> RawPacket { midi1(0x9, channel: channel, note, 100) }
    private func noteOff(_ note: UInt32, channel: UInt32 = 0) -> RawPacket { midi1(0x8, channel: channel, note, 0) }

    private func key(_ channel: UInt8, group: UInt8 = 0) -> ChannelKey { ChannelKey(group: group, channel: channel) }

    private func entries(_ s: PortState) -> [LogEntry] {
        s.history.entries(matching: Set(MessageKind.allCases), limit: 1000, before: nil)
    }

    // MARK: Brief

    @Test("A CC creates a knob")
    func ccCreatesKnob() throws {
        var s = PortState()
        s.apply(cc(74, 90), seconds: 1)
        let knobs = try #require(s.channels[key(0)]).knobs
        #expect(knobs.count == 1)
        #expect(knobs[0].key == KnobKey(channel: key(0), control: .cc(74)))
        #expect(knobs[0].value == ControlValue(raw: 90, bits: 7))
        #expect(knobs[0].lastMoved == 1)
    }

    @Test("The same CC on two channels gives two knobs")
    func sameCCTwoChannels() {
        var s = PortState()
        s.apply(cc(74, 10, channel: 0), seconds: 1)
        s.apply(cc(74, 20, channel: 1), seconds: 2)
        #expect(s.channels.count == 2)
        #expect(s.channels[key(0)]?.knobs.first?.value.raw == 10)
        #expect(s.channels[key(1)]?.knobs.first?.value.raw == 20)
    }

    @Test("group distinguishes channels")
    func groupDistinguishes() {
        var s = PortState()
        s.apply(cc(74, 10, group: 0), seconds: 1)
        s.apply(cc(74, 20, group: 1), seconds: 2)
        #expect(s.channels.count == 2)
        #expect(s.channels[key(0, group: 1)]?.knobs.first?.value.raw == 20)
    }

    @Test("An NRPN makes one knob and none for 99, 98, 6 and 38")
    func nrpnOneKnob() throws {
        var s = PortState()
        s.apply(cc(99, 1), seconds: 1)
        s.apply(cc(98, 2), seconds: 1.001)
        s.apply(cc(6, 3), seconds: 1.002)
        s.apply(cc(38, 4), seconds: 1.003)
        let knobs = try #require(s.channels[key(0)]).knobs
        #expect(knobs.count == 1)
        #expect(knobs[0].key.control == .parameter(.nrpn(1 * 128 + 2)))
        #expect(knobs[0].value == ControlValue(raw: 3 << 7 | 4, bits: 14))
    }

    @Test("Data entry without a selection is an ordinary CC knob")
    func dataEntryWithoutSelection() throws {
        var s = PortState()
        s.apply(cc(6, 5), seconds: 1)
        let knobs = try #require(s.channels[key(0)]).knobs
        #expect(knobs.map(\.key.control) == [.cc(6)])
    }

    @Test("Knobs are sorted: CC by number, then NRPN, then RPN")
    func knobsSorted() throws {
        var s = PortState()
        s.apply(cc(101, 0), seconds: 1)
        s.apply(cc(100, 5), seconds: 1)
        s.apply(cc(6, 1), seconds: 1)      // RPN 5
        s.apply(cc(99, 0), seconds: 2)
        s.apply(cc(98, 9), seconds: 2)
        s.apply(cc(6, 1), seconds: 2)      // NRPN 9
        s.apply(cc(99, 0), seconds: 3)
        s.apply(cc(98, 3), seconds: 3)
        s.apply(cc(6, 1), seconds: 3)      // NRPN 3
        s.apply(cc(74, 1), seconds: 4)
        s.apply(cc(7, 1), seconds: 5)
        let controls = try #require(s.channels[key(0)]).knobs.map(\.key.control)
        #expect(controls == [.cc(7), .cc(74), .parameter(.nrpn(3)), .parameter(.nrpn(9)), .parameter(.rpn(5))])
    }

    @Test("CC 120 and 123 end the channel's notes only and are still knobs")
    func allNotesOff() throws {
        for number: UInt32 in [120, 123] {
            var s = PortState()
            s.apply(noteOn(60, channel: 0), seconds: 1)
            s.apply(noteOn(62, channel: 1), seconds: 1)
            s.apply(cc(number, 0, channel: 0), seconds: 2)
            #expect(s.notes.sounding(key(0)).isEmpty)
            #expect(s.notes.sounding(key(1)).count == 1)
            let ended = s.notes.spans(in: 0...10, channel: key(0))
            #expect(ended.first?.end == 2)
            #expect(try #require(s.channels[key(0)]).knobs.map(\.key.control) == [.cc(UInt8(number))])
        }
    }

    @Test("CC 64 does not affect notes, CC 121 and program change reset nothing")
    func sustainDoesNotAffectNotes() throws {
        var s = PortState()
        s.apply(noteOn(60), seconds: 1)
        s.apply(cc(64, 127), seconds: 2)
        s.apply(cc(64, 0), seconds: 3)
        s.apply(cc(121, 0), seconds: 4)
        s.apply(cc(74, 50), seconds: 4.5)
        s.apply(midi1(0xC, 5), seconds: 5)
        #expect(s.notes.sounding(key(0)).count == 1)
        let ch = try #require(s.channels[key(0)])
        #expect(ch.knobs.map(\.key.control) == [.cc(64), .cc(74), .cc(121)])
        #expect(ch.knobs.first { $0.key.control == .cc(74) }?.value.raw == 50)
        #expect(ch.program == 5)
    }

    @Test("Active Sensing leaves the state empty")
    func activeSensing() {
        var s = PortState()
        s.apply(packet(0x10FE_0000), seconds: 1)
        #expect(s.channels.isEmpty)
        #expect(s.seenKinds.isEmpty)
        #expect(s.history.count == 0)
    }

    @Test("Utility messages change nothing")
    func utility() {
        var s = PortState()
        s.apply(packet(0x0000_0000), seconds: 1)
        s.apply(packet(0x0020_0000), seconds: 1)
        #expect(s.channels.isEmpty)
        #expect(s.seenKinds.isEmpty)
        #expect(s.history.count == 0)
    }

    @Test("Notes are pruned together with the history, every 1,024 stored messages")
    func notesPruned() {
        var s = PortState(history: History(maxMessages: 100))
        for i in 0..<1000 {
            let t = Double(i)
            s.apply(noteOn(60), seconds: t)
            s.apply(noteOff(60), seconds: t + 0.5)
        }
        // 2,000 messages stored; the last prune ran at 1,024, the history then began near t = 462.
        let early = s.notes.spans(in: 0...100)
        #expect(early.isEmpty)
        let late = s.notes.spans(in: 0...2000)
        #expect(late.count > 400 && late.count < 1000)
    }

    @Test("Notes are not pruned per message")
    func notesNotPrunedPerMessage() {
        var s = PortState(history: History(maxMessages: 10))
        for i in 0..<100 {
            s.apply(noteOn(60), seconds: Double(i))
            s.apply(noteOff(60), seconds: Double(i) + 0.5)
        }
        #expect(s.notes.spans(in: 0...1000).count == 100)
    }

    // MARK: Decisions

    @Test("Clock updates the clock and seenKinds only")
    func clockOnly() {
        var s = PortState()
        for i in 0..<30 { s.apply(packet(0x10F8_0000), seconds: 1 + Double(i) * 0.02) }
        #expect(s.seenKinds == [.clock: 1.58])
        #expect(s.channels.isEmpty)
        #expect(s.history.count == 0)
        #expect(s.clock.bpm(now: 1.58) != nil)
    }

    @Test("Transport updates the clock, the history and seenKinds")
    func transport() {
        var s = PortState()
        s.apply(packet(0x10FA_0000), seconds: 1)
        #expect(s.clock.transport == .playing)
        s.apply(packet(0x10FB_0000), seconds: 2)
        s.apply(packet(0x10FC_0000), seconds: 3)
        #expect(s.clock.transport == .stopped)
        s.apply(packet(0x10F2_0000 | 5 << 8 | 1), seconds: 4)
        #expect(s.clock.position != nil)
        #expect(s.seenKinds[.transport] == 4)
        #expect(entries(s).map(\.message) == [.songPosition(133), .stop, .continuePlay, .start])
    }

    @Test("seenKinds holds the time of the last message of each kind")
    func seenKinds() {
        var s = PortState()
        s.apply(noteOn(60), seconds: 1)
        s.apply(noteOn(61), seconds: 2)
        s.apply(cc(1, 1), seconds: 3)
        s.apply(midi1(0xE, 0, 0x40), seconds: 4)
        s.apply(midi1(0xD, 5), seconds: 5)
        s.apply(midi1(0xA, 60, 5), seconds: 6)
        s.apply(midi1(0xC, 5), seconds: 7)
        s.apply(packet(0x5000_0000, count: 1), seconds: 8)
        #expect(s.seenKinds == [.notes: 2, .controllers: 3, .pitchBend: 4, .aftertouch: 6, .program: 7, .other: 8])
    }

    @Test("Channel activity is updated by any channel message; lastMoved also for an unchanged value")
    func activityAndLastMoved() throws {
        var s = PortState()
        s.apply(cc(74, 5), seconds: 1)
        s.apply(cc(74, 5), seconds: 2)
        s.apply(noteOn(60), seconds: 3)
        var ch = try #require(s.channels[key(0)])
        #expect(ch.knobs[0].lastMoved == 2)
        #expect(ch.lastActivity == 3)
        s.apply(midi1(0xE, 1, 2), seconds: 4)
        ch = try #require(s.channels[key(0)])
        #expect(ch.lastActivity == 4)
        #expect(ch.knobs[0].lastMoved == 2)
        #expect(ch.pitchBend == ControlValue(raw: 2 << 7 | 1, bits: 14))
    }

    @Test("Pressure, poly pressure and program are stored; poly pressure leaves at note off")
    func pressures() throws {
        var s = PortState()
        s.apply(noteOn(60), seconds: 1)
        s.apply(midi1(0xA, 60, 33), seconds: 2)
        s.apply(midi1(0xA, 62, 44), seconds: 2)
        s.apply(midi1(0xD, 12), seconds: 3)
        s.apply(midi1(0xC, 7), seconds: 3)
        var ch = try #require(s.channels[key(0)])
        #expect(ch.polyPressure[60]?.raw == 33)
        #expect(ch.polyPressure[62]?.raw == 44)
        #expect(ch.pressure?.raw == 12)
        #expect(ch.program == 7)
        s.apply(noteOff(60), seconds: 4)
        ch = try #require(s.channels[key(0)])
        #expect(ch.polyPressure[60] == nil)
        #expect(ch.polyPressure[62]?.raw == 44)
    }

    @Test("endAllNotes ends sounding notes at that time and clears poly pressure")
    func endAllNotes() throws {
        var s = PortState()
        s.apply(noteOn(60, channel: 0), seconds: 1)
        s.apply(noteOn(61, channel: 3), seconds: 1)
        s.apply(midi1(0xA, 60, 33), seconds: 2)
        s.apply(midi1(0xA, channel: 3, 61, 33), seconds: 2)
        s.endAllNotes(at: 5)
        #expect(s.notes.sounding().isEmpty)
        #expect(s.notes.spans(in: 0...10).map(\.end) == [5, 5])
        #expect(try #require(s.channels[key(0)]).polyPressure.isEmpty)
        #expect(try #require(s.channels[key(3)]).polyPressure.isEmpty)
    }

    @Test("lost is a settable counter")
    func lost() {
        var s = PortState()
        #expect(s.lost == 0)
        s.lost = 3
        #expect(s.lost == 3)
    }

    @Test("A SysEx is stored when complete, not per fragment")
    func sysEx() {
        var s = PortState()
        // start with 0x01 0x02, then end with 0x03
        s.apply(packet(0x3012_0000 | 1 << 8 | 2, 0), seconds: 1)
        #expect(s.history.count == 0)
        #expect(s.seenKinds[.sysEx] == nil)
        s.apply(packet(0x3031_0000 | 3 << 8, 0), seconds: 2)
        #expect(s.seenKinds[.sysEx] == 2)
        #expect(entries(s).map(\.message) == [.sysEx([1, 2, 3])])
        #expect(entries(s).first?.time == 2)
        #expect(s.channels.isEmpty)
    }

    // MARK: Parameters and history composition

    @Test("Raw parameter CCs are stored and composed into one line claiming the selects")
    func composedHistory() throws {
        var s = PortState()
        s.apply(cc(99, 1), seconds: 1)
        s.apply(cc(98, 2), seconds: 1.001)
        s.apply(cc(6, 3), seconds: 1.002)
        let top = entries(s)
        #expect(top.count == 1)
        let line = try #require(top.first)
        #expect(line.message == .parameter(key(0), .nrpn(130), ControlValue(raw: 3 << 7, bits: 14)))
        #expect(line.raw == .controller(key(0), number: 6, ControlValue(raw: 3, bits: 7)))
        #expect(line.rawIDs == [0, 1, 2])
        #expect(line.id == 2)
    }

    @Test("A 38 right after a 6 of the same parameter takes over the earlier composed line")
    func sixThenThirtyEight() throws {
        var s = PortState()
        s.apply(cc(99, 1), seconds: 1)
        s.apply(cc(98, 2), seconds: 1)
        s.apply(cc(6, 3), seconds: 1.002)
        s.apply(cc(38, 4), seconds: 1.008)
        let top = entries(s)
        #expect(top.count == 1)
        let line = try #require(top.first)
        #expect(line.message == .parameter(key(0), .nrpn(130), ControlValue(raw: 3 << 7 | 4, bits: 14)))
        #expect(line.rawIDs == [0, 1, 2, 3])
    }

    @Test("A 38 more than 10 ms after the 6 is a separate line")
    func sixThenLateThirtyEight() {
        var s = PortState()
        s.apply(cc(99, 1), seconds: 1)
        s.apply(cc(98, 2), seconds: 1)
        s.apply(cc(6, 3), seconds: 1.002)
        s.apply(cc(38, 4), seconds: 1.5)
        #expect(entries(s).count == 2)
    }

    @Test("Another message on the channel between 6 and 38 keeps them apart")
    func sixThenOtherThenThirtyEight() {
        var s = PortState()
        s.apply(cc(99, 1), seconds: 1)
        s.apply(cc(98, 2), seconds: 1)
        s.apply(cc(6, 3), seconds: 1.002)
        s.apply(cc(74, 1), seconds: 1.003)
        s.apply(cc(38, 4), seconds: 1.004)
        #expect(entries(s).count == 3)
    }

    @Test("A message on another channel between 6 and 38 does not separate them")
    func otherChannelBetween() {
        var s = PortState()
        s.apply(cc(99, 1), seconds: 1)
        s.apply(cc(98, 2), seconds: 1)
        s.apply(cc(6, 3), seconds: 1.002)
        s.apply(cc(74, 1, channel: 1), seconds: 1.003)
        s.apply(cc(38, 4), seconds: 1.004)
        #expect(entries(s).count == 2)
    }

    @Test("A 6 and 38 of different parameters are not joined")
    func differentParameters() {
        var s = PortState()
        s.apply(cc(99, 1), seconds: 1)
        s.apply(cc(98, 2), seconds: 1)
        s.apply(cc(6, 3), seconds: 1.002)
        s.apply(cc(99, 1), seconds: 1.003)
        s.apply(cc(98, 3), seconds: 1.004)
        s.apply(cc(38, 4), seconds: 1.005)
        #expect(entries(s).count == 2)
    }

    @Test("Selects are claimed once; a second data entry is its own line")
    func selectsClaimedOnce() throws {
        var s = PortState()
        s.apply(cc(101, 0), seconds: 1)
        s.apply(cc(100, 0), seconds: 1)
        s.apply(cc(6, 2), seconds: 1)
        s.apply(cc(74, 0), seconds: 2)
        s.apply(cc(6, 12), seconds: 3)
        let top = entries(s)   // newest first
        #expect(top.count == 3)
        #expect(top[0].rawIDs == [4])
        #expect(top[0].message == .parameter(key(0), .rpn(0), ControlValue(raw: 12 << 7, bits: 14)))
        #expect(top[1].message == .controller(key(0), number: 74, ControlValue(raw: 0, bits: 7)))
        #expect(top[2].rawIDs == [0, 1, 2])
    }

    @Test("96 and 97 compose alone, claiming unclaimed selects")
    func incrementDecrement() throws {
        var s = PortState()
        s.apply(cc(99, 0), seconds: 1)
        s.apply(cc(98, 5), seconds: 1)
        s.apply(cc(96, 0), seconds: 2)
        s.apply(cc(97, 0), seconds: 3)
        let top = entries(s)
        #expect(top.count == 2)
        #expect(top[0].message == .parameter(key(0), .nrpn(5), ControlValue(raw: 0, bits: 14)))
        #expect(top[0].rawIDs == [3])
        #expect(top[1].message == .parameter(key(0), .nrpn(5), ControlValue(raw: 1, bits: 14)))
        #expect(top[1].rawIDs == [0, 1, 2])
    }

    @Test("An ordinary CC is never composed")
    func ordinaryCCNotComposed() {
        var s = PortState()
        s.apply(cc(74, 1), seconds: 1)
        let line = entries(s).first
        #expect(line?.rawIDs == [])
        #expect(line?.message == line?.raw)
    }

    @Test("Selects of two channels are claimed separately")
    func selectsPerChannel() {
        var s = PortState()
        s.apply(cc(99, 0, channel: 0), seconds: 1)
        s.apply(cc(98, 1, channel: 0), seconds: 1)
        s.apply(cc(99, 0, channel: 1), seconds: 1)
        s.apply(cc(98, 2, channel: 1), seconds: 1)
        s.apply(cc(6, 1, channel: 1), seconds: 2)
        s.apply(cc(6, 1, channel: 0), seconds: 3)
        let top = entries(s)
        #expect(top.map(\.rawIDs) == [[0, 1, 5], [2, 3, 4]])
    }

    @Test("MIDI 2.0 parameter messages make a knob and are stored as they are")
    func midi2Parameter() throws {
        var s = PortState()
        // type 4, opcode 3 (assignable controller), bank 1, index 2, 32-bit value
        s.apply(packet(0x4030_0102, 0xABCD_0000, count: 2), seconds: 1)
        let ch = try #require(s.channels[key(0)])
        #expect(ch.knobs.map(\.key.control) == [.parameter(.nrpn(130))])
        #expect(ch.knobs[0].value == ControlValue(raw: 0xABCD_0000, bits: 32))
        let line = try #require(entries(s).first)
        #expect(line.message == line.raw)
        #expect(line.rawIDs == [])
        #expect(s.seenKinds[.controllers] == 1)
    }

    // MARK: Fix round 1

    private func polyPressure(_ s: PortState, _ note: UInt8, channel: UInt8 = 0) -> UInt32? {
        s.channels[key(channel)]?.polyPressure[note]?.raw
    }

    @Test("Poly pressure does not survive CC 123 into a new note")
    func polyPressureClearedByAllNotesOff() {
        var s = PortState()
        s.apply(noteOn(60), seconds: 1)
        s.apply(midi1(0xA, 60, 80), seconds: 2)
        s.apply(cc(123, 0), seconds: 3)
        #expect(polyPressure(s, 60) == nil)
        s.apply(noteOn(60), seconds: 4)
        #expect(polyPressure(s, 60) == nil)
    }

    @Test("CC 120 clears the channel's poly pressure only")
    func polyPressureClearedByAllSoundOff() {
        var s = PortState()
        s.apply(midi1(0xA, 60, 80), seconds: 1)
        s.apply(midi1(0xA, channel: 1, 60, 70), seconds: 1)
        s.apply(cc(120, 0), seconds: 2)
        #expect(polyPressure(s, 60) == nil)
        #expect(polyPressure(s, 60, channel: 1) == 70)
    }

    @Test("Poly pressure after a note off does not stick to the next note on")
    func polyPressureClearedAtNoteOn() {
        var s = PortState()
        s.apply(noteOn(60), seconds: 1)
        s.apply(noteOff(60), seconds: 2)
        s.apply(midi1(0xA, 60, 0), seconds: 3)
        #expect(polyPressure(s, 60) == 0)
        s.apply(noteOn(60), seconds: 4)
        #expect(polyPressure(s, 60) == nil)
    }

    @Test("A note on with velocity 0 clears poly pressure")
    func polyPressureClearedByVelocityZero() {
        var s = PortState()
        s.apply(noteOn(60), seconds: 1)
        s.apply(midi1(0xA, 60, 80), seconds: 2)
        s.apply(midi1(0x9, 60, 0), seconds: 3)
        #expect(polyPressure(s, 60) == nil)
    }

    @Test("A MIDI 2.0 CC 123 ends the channel's notes")
    func midi2AllNotesOff() {
        var s = PortState()
        s.apply(noteOn(60, channel: 0), seconds: 1)
        s.apply(noteOn(62, channel: 1), seconds: 1)
        s.apply(packet(0x40B0_7B00, 0, count: 2), seconds: 2)
        #expect(s.notes.sounding(key(0)).isEmpty)
        #expect(s.notes.sounding(key(1)).count == 1)
    }

    @Test("The 10 ms window: 10 ms joins, just over does not")
    func pairBoundary() {
        for (gap, lines) in [(0.010, 1), (0.0101, 2)] {
            var s = PortState()
            s.apply(cc(99, 1), seconds: 1)
            s.apply(cc(98, 2), seconds: 1)
            s.apply(cc(6, 3), seconds: 2)
            s.apply(cc(38, 4), seconds: 2 + gap)
            #expect(entries(s).count == lines, "gap \(gap)")
        }
    }

    @Test("A 38 before a 6 stays its own line")
    func thirtyEightBeforeSix() {
        var s = PortState()
        s.apply(cc(99, 1), seconds: 1)
        s.apply(cc(98, 2), seconds: 1)
        s.apply(cc(38, 4), seconds: 2)
        s.apply(cc(6, 3), seconds: 2.001)
        #expect(entries(s).count == 2)
    }

    @Test("The null parameter 127/127 composes nothing and CC 6 stays a CC knob")
    func nullSelect() throws {
        var s = PortState()
        s.apply(cc(101, 127), seconds: 1)
        s.apply(cc(100, 127), seconds: 1)
        s.apply(cc(6, 9), seconds: 2)
        #expect(try #require(s.channels[key(0)]).knobs.map(\.key.control) == [.cc(6)])
        #expect(entries(s).first?.rawIDs == [])
    }

    @Test("Claims of selects that left a small history are ignored")
    func claimsAfterEviction() {
        var s = PortState(history: History(maxMessages: 3))
        s.apply(cc(99, 1), seconds: 1)
        s.apply(cc(98, 2), seconds: 1)
        for i in 0..<5 { s.apply(cc(74, UInt32(i)), seconds: 2 + Double(i)) }
        s.apply(cc(6, 3), seconds: 10)
        let top = entries(s)
        #expect(top.count == 3)
        #expect(top[0].rawIDs == [7])
        #expect(top[0].message == .parameter(key(0), .nrpn(130), ControlValue(raw: 3 << 7, bits: 14)))
    }

    @Test("breakContinuity ends notes, clears pressure and ends an unfinished SysEx, which the log keeps")
    func breakContinuitySysEx() throws {
        var s = PortState()
        s.apply(noteOn(60), seconds: 1)
        s.apply(midi1(0xA, 60, 80), seconds: 1)
        s.apply(cc(74, 5), seconds: 1)
        s.apply(packet(0x3012_0000 | 1 << 8 | 2, 0), seconds: 2)
        s.breakContinuity(at: 3)
        #expect(s.notes.sounding().isEmpty)
        #expect(s.notes.spans(in: 0...10).first?.end == 3)
        #expect(polyPressure(s, 60) == nil)
        #expect(s.seenKinds[.sysEx] == 3)
        let unfinished = try #require(entries(s).first)
        #expect(unfinished.message == .sysEx([1, 2]) && unfinished.time == 3)
        #expect(unfinished.sysEx == SysExExtent(length: 2, hasStart: true, hasEnd: false))
        // Its end comes too late.
        s.apply(packet(0x3031_0000 | 3 << 8, 0), seconds: 4)
        let end = try #require(entries(s).first)
        #expect(end.message == .sysEx([3]) && end.sysEx == SysExExtent(length: 1, hasStart: false, hasEnd: true))
        s.breakContinuity(at: 5)
        // knobs, history and seenKinds stay
        #expect(try #require(s.channels[key(0)]).knobs.map(\.key.control) == [.cc(74)])
        #expect(s.seenKinds[.notes] == 1)
        #expect(s.history.count == 5)
    }

    @Test("A SysEx that does not complete leaves one line, whatever it ends with")
    func incompleteSysEx() {
        func start(_ byte: UInt32) -> RawPacket { packet(0x3011_0000 | byte << 8, 0, count: 2) }
        func more(_ byte: UInt32) -> RawPacket { packet(0x3021_0000 | byte << 8, 0, count: 2) }
        func end(_ byte: UInt32) -> RawPacket { packet(0x3031_0000 | byte << 8, 0, count: 2) }
        var s = PortState()
        // Monitoring began in the middle of a dump.
        for byte in 1...50 { s.apply(more(UInt32(byte)), seconds: 1) }
        #expect(s.history.count == 0)
        s.apply(end(51), seconds: 2)
        // A start without an end.
        s.apply(start(1), seconds: 3)
        s.apply(more(2), seconds: 3)
        s.apply(start(3), seconds: 4)
        s.apply(end(4), seconds: 5)
        #expect(entries(s).map(\.message) == [.sysEx([3, 4]), .sysEx([1, 2]), .sysEx(Array(1...51))])
        #expect(entries(s).map(\.time) == [5, 4, 2])
        #expect(entries(s).map { Formatting.log($0) } == [
            LogText(message: "SysEx", value: "4 bytes"),
            LogText(message: "SysEx, unfinished", value: "3 bytes"),
            LogText(message: "SysEx fragment", value: "52 bytes, without its start"),
        ])
    }

    @Test("A message that a SysEx cannot go on after ends it, before its own line", arguments: [
        [0x2090_3C64], [0x10F3_0500], [0x10F2_0000], [0x10F4_0000], [0x40B0_4A00, 5], [0x4001_3C01, 5],
    ] as [[UInt32]])
    func abortedSysEx(words: [UInt32]) throws {
        var s = PortState()
        s.apply(packet(0x3012_0102, 0, count: 2), seconds: 1)
        s.apply(packet(0x3112_0506, 0, count: 2), seconds: 1)
        s.apply(packet(words[0], words.count > 1 ? words[1] : 0, count: UInt8(words.count)), seconds: 2)
        let lines = entries(s)
        try #require(lines.count == 2)
        #expect(lines[1].message == .sysEx([1, 2]) && lines[1].time == 2)
        #expect(lines[1].sysEx == SysExExtent(length: 2, hasStart: true, hasEnd: false))
        #expect(lines[0].message.kind != .sysEx && s.seenKinds[.sysEx] == 2)
        // That of the other group goes on, and its end comes.
        s.apply(packet(0x3131_0700, 0, count: 2), seconds: 3)
        #expect(entries(s)[0].message == .sysEx([5, 6, 7]) && entries(s)[0].sysEx?.isWhole == true)
        // The rest of the first is a fragment.
        s.apply(packet(0x3031_0300, 0, count: 2), seconds: 4)
        #expect(Formatting.log(entries(s)[0]).message == "SysEx fragment")
    }

    @Test("Real-time and utility messages, and another group's, do not end a SysEx", arguments: [
        0x10F8_0000, 0x10FA_0000, 0x10FB_0000, 0x10FC_0000, 0x10FE_0000, 0x10FF_0000, 0x10F9_0000, 0, 0x0020_0000,
        0x2190_3C64, 0x11F6_0000,
    ] as [UInt32])
    func notAborted(word: UInt32) {
        var s = PortState()
        s.apply(packet(0x3012_0102, 0, count: 2), seconds: 1)
        s.apply(packet(word), seconds: 2)
        s.apply(packet(0x3031_0300, 0, count: 2), seconds: 3)
        #expect(entries(s).first?.message == .sysEx([1, 2, 3]) && entries(s).first?.sysEx?.isWhole == true)
    }

    @Test("A SysEx over 16 MB leaves a line with its length")
    func oversizeSysEx() {
        var s = PortState()
        var count = 6
        s.apply(packet(0x3016_0101, 0x0101_0101, count: 2), seconds: 1)
        while count <= 16 << 20 {
            s.apply(packet(0x3026_0101, 0x0101_0101, count: 2), seconds: 1)
            count += 6
        }
        s.apply(packet(0x3031_0100, 0, count: 2), seconds: 2)
        #expect(entries(s).map { Formatting.log($0) } == [LogText(message: "SysEx", value: "\(count + 3) bytes, content not kept")])
        #expect(s.history.sysExContentBytes == 0)
    }

    @Test("breakContinuity drops the parameter selection and the claims")
    func breakContinuitySelection() throws {
        var s = PortState()
        s.apply(cc(99, 1), seconds: 1)
        s.apply(cc(98, 2), seconds: 1)
        s.apply(cc(6, 3), seconds: 1.001)
        s.breakContinuity(at: 2)
        s.apply(cc(38, 4), seconds: 2.002)   // no selection any more: an ordinary CC
        let ch = try #require(s.channels[key(0)])
        #expect(ch.knobs.map(\.key.control) == [.cc(38), .parameter(.nrpn(130))])
        #expect(entries(s).count == 2)
        // a fresh selection does not claim the old selects, nor pair with the old 6
        s.apply(cc(99, 0), seconds: 3)
        s.apply(cc(98, 7), seconds: 3)
        s.apply(cc(38, 1), seconds: 3.001)
        #expect(entries(s).first?.rawIDs == [4, 5, 6])
    }

    @Test("apply says what is activity: all but Active Sensing, utility messages and NOOP")
    func activity() {
        var s = PortState()
        // Active Sensing, NOOP; clock, a CC, Start, and the start of a SysEx, which is not shown yet.
        let packets = [
            packet(0x10FE_0000), packet(0),
            packet(0x10F8_0000), cc(74, 1), packet(0x10FA_0000), packet(0x3016_0102, 0x0304_0506, count: 2),
        ]
        var results: [Bool] = []
        for p in packets { results.append(s.apply(p, seconds: 1)) }
        #expect(results == [false, false, true, true, true, true])
        #expect(s.seenKinds[.sysEx] == nil)
    }

    // MARK: What a channel has received

    @Test("A channel knows the kinds it received, each channel its own")
    func channelSeenKinds() {
        var s = PortState()
        let messages: [(RawPacket, MessageKind)] = [
            (noteOn(60), .notes), (noteOff(61, channel: 1), .notes),
            (midi1(0xA, channel: 2, 60, 5), .aftertouch), (midi1(0xD, channel: 3, 5), .aftertouch),
            (cc(74, 1, channel: 4), .controllers), (cc(99, 1, channel: 5), .controllers),
            (cc(120, 0, channel: 6), .controllers),
            (midi1(0xC, channel: 7, 5), .program), (midi1(0xE, channel: 8, 0, 64), .pitchBend),
            (packet(0x4039_0102, 5, count: 2), .controllers),
        ]
        for (channel, (message, kind)) in messages.enumerated() {
            s.apply(message, seconds: 1)
            #expect(s.channels[key(UInt8(channel))]?.seenKinds == [kind])
        }
        s.apply(cc(74, 1), seconds: 2)
        #expect(s.channels[key(0)]?.seenKinds == [.notes, .controllers])
        s.apply(packet(0x10F8_0000), seconds: 3)
        s.breakContinuity(at: 4)
        #expect(s.channels[key(0)]?.seenKinds == [.notes, .controllers])
        #expect(s.channels.count == messages.count)
    }

    @Test("A channel knows the range of the notes it played, which only grows")
    func playedRange() {
        var s = PortState()
        s.apply(cc(74, 1), seconds: 1)
        s.apply(noteOff(10), seconds: 1)
        #expect(s.channels[key(0)]?.playedNotes == nil)
        s.apply(noteOn(60), seconds: 1)
        #expect(s.channels[key(0)]?.playedNotes == 60...60)
        s.apply(noteOff(60), seconds: 2)
        for note: UInt32 in [64, 48, 50] { s.apply(noteOn(note), seconds: 3) }
        s.apply(noteOn(100, channel: 1), seconds: 3)
        s.breakContinuity(at: 4)
        #expect(s.channels[key(0)]?.playedNotes == 48...64)
    }

    @Test("A channel knows when its first note began; a note off alone, or a break, changes nothing")
    func firstNote() {
        var s = PortState()
        s.apply(noteOff(10), seconds: 1)
        s.apply(packet(0x2090_3C00), seconds: 1.5)
        #expect(s.channels[key(0)]?.firstNote == nil)
        s.apply(noteOn(60), seconds: 2)
        s.apply(noteOn(62), seconds: 3)
        s.apply(noteOn(100, channel: 1), seconds: 4)
        s.breakContinuity(at: 5)
        s.apply(noteOn(64), seconds: 6)
        #expect(s.channels[key(0)]?.firstNote == 2 && s.channels[key(1)]?.firstNote == 4)
    }
}
