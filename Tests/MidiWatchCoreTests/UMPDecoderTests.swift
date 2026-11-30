import Testing
@testable import MidiWatchCore

@Suite("UMPDecoder")
struct UMPDecoderTests {

    private func packet(_ w0: UInt32, _ w1: UInt32 = 0, _ w2: UInt32 = 0, _ w3: UInt32 = 0, count: UInt8 = 1) -> RawPacket {
        RawPacket(timestamp: 0, wordCount: count, words: (w0, w1, w2, w3))
    }

    private func value(_ raw: UInt32, _ bits: UInt8) -> ControlValue {
        ControlValue(raw: raw, bits: bits)
    }

    @Test("MIDI 1.0 note on")
    func midi1NoteOn() {
        #expect(UMPDecoder.decode(packet(0x2090_3C64))
            == .noteOn(ChannelKey(group: 0, channel: 0), note: 60, velocity: value(100, 7)))
    }

    @Test("MIDI 1.0 note on with velocity 0 is a note off")
    func midi1NoteOnVelocityZero() {
        #expect(UMPDecoder.decode(packet(0x2090_3C00))
            == .noteOff(ChannelKey(group: 0, channel: 0), note: 60, velocity: value(0, 7)))
    }

    @Test("MIDI 1.0 note off")
    func midi1NoteOff() {
        #expect(UMPDecoder.decode(packet(0x2180_3C40))
            == .noteOff(ChannelKey(group: 1, channel: 0), note: 60, velocity: value(64, 7)))
    }

    @Test("MIDI 2.0 note on with velocity 0 stays a note on")
    func midi2NoteOnVelocityZero() {
        #expect(UMPDecoder.decode(packet(0x4090_3C00, 0x0000_0000, count: 2))
            == .noteOn(ChannelKey(group: 0, channel: 0), note: 60, velocity: value(0, 16)))
    }

    @Test("MIDI 2.0 note on and off carry 16-bit velocity")
    func midi2Notes() {
        #expect(UMPDecoder.decode(packet(0x4093_3C00, 0xFFFF_0000, count: 2))
            == .noteOn(ChannelKey(group: 0, channel: 3), note: 60, velocity: value(0xFFFF, 16)))
        #expect(UMPDecoder.decode(packet(0x4083_3C00, 0x8000_0000, count: 2))
            == .noteOff(ChannelKey(group: 0, channel: 3), note: 60, velocity: value(0x8000, 16)))
    }

    @Test("MIDI 1.0 control change in group 1, channel 7")
    func midi1ControlChange() {
        #expect(UMPDecoder.decode(packet(0x21B7_4A58))
            == .controller(ChannelKey(group: 1, channel: 7), number: 74, value(88, 7)))
    }

    @Test("MIDI 2.0 control change carries 32 bits")
    func midi2ControlChange() {
        #expect(UMPDecoder.decode(packet(0x40B2_0700, 0x8000_0000, count: 2))
            == .controller(ChannelKey(group: 0, channel: 2), number: 7, value(0x8000_0000, 32)))
    }

    @Test("MIDI 1.0 pitch bend")
    func midi1PitchBend() {
        let message = UMPDecoder.decode(packet(0x20E0_0048))
        #expect(message == .pitchBend(ChannelKey(group: 0, channel: 0), value(9216, 14)))
    }

    @Test("MIDI 2.0 pitch bend")
    func midi2PitchBend() {
        #expect(UMPDecoder.decode(packet(0x40E1_0000, 0x8000_0000, count: 2))
            == .pitchBend(ChannelKey(group: 0, channel: 1), value(0x8000_0000, 32)))
    }

    @Test("MIDI 1.0 poly pressure, channel pressure and program change")
    func midi1PressureAndProgram() {
        #expect(UMPDecoder.decode(packet(0x20A4_3C50))
            == .polyPressure(ChannelKey(group: 0, channel: 4), note: 60, value(80, 7)))
        #expect(UMPDecoder.decode(packet(0x20D4_6000))
            == .channelPressure(ChannelKey(group: 0, channel: 4), value(96, 7)))
        #expect(UMPDecoder.decode(packet(0x20C4_0500))
            == .program(ChannelKey(group: 0, channel: 4), 5))
    }

    @Test("MIDI 2.0 poly pressure, channel pressure and program change")
    func midi2PressureAndProgram() {
        #expect(UMPDecoder.decode(packet(0x40A4_3C00, 0x1234_5678, count: 2))
            == .polyPressure(ChannelKey(group: 0, channel: 4), note: 60, value(0x1234_5678, 32)))
        #expect(UMPDecoder.decode(packet(0x40D4_0000, 0x1234_5678, count: 2))
            == .channelPressure(ChannelKey(group: 0, channel: 4), value(0x1234_5678, 32)))
        #expect(UMPDecoder.decode(packet(0x40C4_0001, 0x0A00_0102, count: 2))
            == .program(ChannelKey(group: 0, channel: 4), 10))
    }

    @Test("MIDI 2.0 registered controller becomes a parameter")
    func midi2Rpn() {
        #expect(UMPDecoder.decode(packet(0x4020_0201, 0xFFFF_FFFF, count: 2))
            == .parameter(ChannelKey(group: 0, channel: 0), .rpn(2 * 128 + 1), value(0xFFFF_FFFF, 32)))
    }

    @Test("MIDI 2.0 assignable controller becomes a parameter")
    func midi2Nrpn() {
        #expect(UMPDecoder.decode(packet(0x4132_0305, 0x0000_0100, count: 2))
            == .parameter(ChannelKey(group: 1, channel: 2), .nrpn(3 * 128 + 5), value(0x100, 32)))
    }

    @Test("MIDI 2.0 relative controllers decode as other")
    func midi2RelativeControllers() {
        let p = packet(0x4040_0201, 0x0000_0001, count: 2)
        #expect(UMPDecoder.decode(p) == .other([0x4040_0201, 0x0000_0001]))
    }

    @Test("System real-time messages")
    func systemRealTime() {
        #expect(UMPDecoder.decode(packet(0x10F8_0000)) == .clock)
        #expect(UMPDecoder.decode(packet(0x10FA_0000)) == .start)
        #expect(UMPDecoder.decode(packet(0x10FB_0000)) == .continuePlay)
        #expect(UMPDecoder.decode(packet(0x10FC_0000)) == .stop)
        #expect(UMPDecoder.decode(packet(0x10FE_0000)) == .activeSensing)
    }

    @Test("Song position is LSB + MSB * 128")
    func songPosition() {
        #expect(UMPDecoder.decode(packet(0x10F2_1000)) == .songPosition(16))
        #expect(UMPDecoder.decode(packet(0x10F2_0101)) == .songPosition(129))
    }

    @Test("System common messages and System Reset, under the filter type other")
    func systemCommon() {
        #expect(UMPDecoder.decode(packet(0x10F1_3500)) == .quarterFrame(piece: 3, value: 5))
        #expect(UMPDecoder.decode(packet(0x10F3_0500)) == .songSelect(5))
        #expect(UMPDecoder.decode(packet(0x13F6_0000)) == .tuneRequest)
        #expect(UMPDecoder.decode(packet(0x10FF_0000)) == .systemReset)
        let messages: [MIDIMessage] = [.quarterFrame(piece: 0, value: 0), .songSelect(0), .tuneRequest, .systemReset]
        #expect(messages.allSatisfy { $0.kind == .other && $0.channel == nil })
    }

    @Test("Undefined system messages decode as other", arguments: [0x10F4_0000, 0x10F5_0000, 0x10F9_0000, 0x10FD_0000] as [UInt32])
    func undefinedSystem(word: UInt32) {
        #expect(UMPDecoder.decode(packet(word)) == .other([word]))
    }

    @Test("Type 3 complete SysEx keeps only the declared bytes")
    func sysExComplete() {
        #expect(UMPDecoder.decode(packet(0x3003_7E7F, 0x0900_0000, count: 2))
            == .sysExFragment(group: 0, status: 0, bytes: [0x7E, 0x7F, 0x09]))
    }

    @Test("Type 3 start, continue and end carry their status nibble")
    func sysExFragments() {
        #expect(UMPDecoder.decode(packet(0x3116_0102, 0x0304_0506, count: 2))
            == .sysExFragment(group: 1, status: 1, bytes: [1, 2, 3, 4, 5, 6]))
        #expect(UMPDecoder.decode(packet(0x3111_0102, 0x0304_0506, count: 2))
            == .sysExFragment(group: 1, status: 1, bytes: [1]))
        #expect(UMPDecoder.decode(packet(0x3022_0102, 0x0304_0506, count: 2))
            == .sysExFragment(group: 0, status: 2, bytes: [1, 2]))
        #expect(UMPDecoder.decode(packet(0x3030_0000, 0, count: 2))
            == .sysExFragment(group: 0, status: 3, bytes: []))
    }

    @Test("Type 3 with a reserved status decodes as other, so that it is not lost")
    func sysExReserved() {
        #expect(UMPDecoder.decode(packet(0x3042_0102, 0, count: 2)) == .other([0x3042_0102, 0]))
    }

    @Test("Utility and NOOP decode to nil")
    func utility() {
        #expect(UMPDecoder.decode(packet(0x0000_0000)) == nil)
        #expect(UMPDecoder.decode(packet(0x0010_0000)) == nil)
    }

    @Test("Per-note controller decodes as other with all words")
    func perNoteController() {
        #expect(UMPDecoder.decode(packet(0x4001_3C01, 0xDEAD_BEEF, count: 2))
            == .other([0x4001_3C01, 0xDEAD_BEEF]))
    }

    @Test("Type 5 decodes as other with all words")
    func type5() {
        #expect(UMPDecoder.decode(packet(0x5001_0000, 1, 2, 3, count: 4))
            == .other([0x5001_0000, 1, 2, 3]))
    }

    @Test("Normalized value spans 0 to 1")
    func normalized() {
        #expect(ControlValue(raw: 127, bits: 7).normalized == 1)
        #expect(ControlValue(raw: 0, bits: 7).normalized == 0)
        #expect(ControlValue(raw: 0xFFFF_FFFF, bits: 32).normalized == 1)
        #expect(ControlValue(raw: 8192, bits: 14).normalized == 8192.0 / 16383.0)
    }

    @Test("Kinds and channels")
    func kindsAndChannels() {
        let key = ChannelKey(group: 2, channel: 5)
        let v = value(1, 7)
        #expect(MIDIMessage.noteOn(key, note: 1, velocity: v).kind == .notes)
        #expect(MIDIMessage.noteOff(key, note: 1, velocity: v).kind == .notes)
        #expect(MIDIMessage.polyPressure(key, note: 1, v).kind == .aftertouch)
        #expect(MIDIMessage.channelPressure(key, v).kind == .aftertouch)
        #expect(MIDIMessage.controller(key, number: 1, v).kind == .controllers)
        #expect(MIDIMessage.parameter(key, .rpn(1), v).kind == .controllers)
        #expect(MIDIMessage.program(key, 1).kind == .program)
        #expect(MIDIMessage.pitchBend(key, v).kind == .pitchBend)
        #expect(MIDIMessage.clock.kind == .clock)
        for m in [MIDIMessage.start, .continuePlay, .stop, .songPosition(0)] {
            #expect(m.kind == .transport)
        }
        #expect(MIDIMessage.activeSensing.kind == nil)
        #expect(MIDIMessage.sysExFragment(group: 0, status: 0, bytes: []).kind == .sysEx)
        #expect(MIDIMessage.sysEx([]).kind == .sysEx)
        #expect(MIDIMessage.other([]).kind == .other)
        #expect(MIDIMessage.pitchBend(key, v).channel == key)
        #expect(MIDIMessage.clock.channel == nil)
        #expect(MIDIMessage.sysEx([]).channel == nil)
    }

    @Test("Channel keys order by group, then channel")
    func channelKeyOrder() {
        #expect(ChannelKey(group: 0, channel: 15) < ChannelKey(group: 1, channel: 0))
        #expect(ChannelKey(group: 1, channel: 2) < ChannelKey(group: 1, channel: 3))
    }
}
