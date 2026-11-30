/// Decodes Universal MIDI Packets (MIDI 2.0 UMP specification) into `MIDIMessage`.
public enum UMPDecoder {

    /// Returns nil for utility messages and NOOP (message type 0).
    public static func decode(_ p: RawPacket) -> MIDIMessage? {
        let w0 = p.words.0
        let group = UInt8((w0 >> 24) & 0xF)
        switch (w0 >> 28) & 0xF {
        case 0x0: return nil
        case 0x1: return decodeSystem(w0)
        case 0x2: return decodeMIDI1(w0, group: group)
        case 0x3: return decodeSysEx7(w0, p.words.1, group: group) ?? other(p)
        case 0x4: return decodeMIDI2(w0, p.words.1, group: group) ?? other(p)
        default: return other(p)
        }
    }

    /// The group in which the message cannot be in the middle of a SysEx: a channel voice or system common
    /// message. A status byte that aborts a SysEx is converted to such a message alone, without an end.
    static func groupWithoutSysEx(_ p: RawPacket) -> UInt8? {
        let w0 = p.words.0
        switch w0 >> 28 {
        case 0x1: guard (w0 >> 16) & 0xFF < 0xF8 else { return nil }
        case 0x2, 0x4: break
        default: return nil
        }
        return UInt8((w0 >> 24) & 0xF)
    }

    private static func other(_ p: RawPacket) -> MIDIMessage {
        let all = [p.words.0, p.words.1, p.words.2, p.words.3]
        return .other(Array(all.prefix(min(Int(p.wordCount), 4))))
    }

    // MARK: Type 1, system common and real-time

    private static func decodeSystem(_ w0: UInt32) -> MIDIMessage {
        switch UInt8((w0 >> 16) & 0xFF) {
        case 0xF8: return .clock
        case 0xFA: return .start
        case 0xFB: return .continuePlay
        case 0xFC: return .stop
        case 0xFE: return .activeSensing
        case 0xFF: return .systemReset
        case 0xF1: return .quarterFrame(piece: UInt8((w0 >> 12) & 0x7), value: UInt8((w0 >> 8) & 0xF))
        case 0xF2:
            let lsb = UInt16((w0 >> 8) & 0x7F)
            let msb = UInt16(w0 & 0x7F)
            return .songPosition(lsb + msb * 128)
        case 0xF3: return .songSelect(UInt8((w0 >> 8) & 0x7F))
        case 0xF6: return .tuneRequest
        default: return .other([w0])
        }
    }

    // MARK: Type 2, MIDI 1.0 channel voice

    private static func decodeMIDI1(_ w0: UInt32, group: UInt8) -> MIDIMessage {
        let key = ChannelKey(group: group, channel: UInt8((w0 >> 16) & 0xF))
        let data1 = UInt8((w0 >> 8) & 0x7F)
        let data2 = UInt8(w0 & 0x7F)
        func value7(_ v: UInt8) -> ControlValue { ControlValue(raw: UInt32(v), bits: 7) }
        switch (w0 >> 20) & 0xF {
        case 0x8: return .noteOff(key, note: data1, velocity: value7(data2))
        // In MIDI 1.0 a note on with velocity 0 is a note off.
        case 0x9: return data2 == 0
            ? .noteOff(key, note: data1, velocity: value7(0))
            : .noteOn(key, note: data1, velocity: value7(data2))
        case 0xA: return .polyPressure(key, note: data1, value7(data2))
        case 0xB: return .controller(key, number: data1, value7(data2))
        case 0xC: return .program(key, data1)
        case 0xD: return .channelPressure(key, value7(data1))
        case 0xE: return .pitchBend(key, ControlValue(raw: UInt32(data2) << 7 | UInt32(data1), bits: 14))
        default: return .other([w0])
        }
    }

    // MARK: Type 3, 7-bit SysEx

    /// Returns nil for a reserved status.
    private static func decodeSysEx7(_ w0: UInt32, _ w1: UInt32, group: UInt8) -> MIDIMessage? {
        let status = UInt8((w0 >> 20) & 0xF)
        guard status < 4 else { return nil }
        let count = min(Int((w0 >> 16) & 0xF), 6)
        let all: [UInt8] = [
            UInt8((w0 >> 8) & 0xFF), UInt8(w0 & 0xFF),
            UInt8((w1 >> 24) & 0xFF), UInt8((w1 >> 16) & 0xFF), UInt8((w1 >> 8) & 0xFF), UInt8(w1 & 0xFF),
        ]
        return .sysExFragment(group: group, status: status, bytes: Array(all.prefix(count)))
    }

    // MARK: Type 4, MIDI 2.0 channel voice

    /// Returns nil for opcodes decoded as `.other` (relative and per-note controllers, per-note pitch bend, ...).
    private static func decodeMIDI2(_ w0: UInt32, _ w1: UInt32, group: UInt8) -> MIDIMessage? {
        let key = ChannelKey(group: group, channel: UInt8((w0 >> 16) & 0xF))
        let byte3 = UInt8((w0 >> 8) & 0xFF)
        let byte4 = UInt8(w0 & 0xFF)
        let value32 = ControlValue(raw: w1, bits: 32)
        let velocity16 = ControlValue(raw: w1 >> 16, bits: 16)
        switch (w0 >> 20) & 0xF {
        case 0x2, 0x3:
            let index = UInt16(byte3 & 0x7F) * 128 + UInt16(byte4 & 0x7F)
            return .parameter(key, (w0 >> 20) & 0xF == 0x2 ? .rpn(index) : .nrpn(index), value32)
        case 0x8: return .noteOff(key, note: byte3 & 0x7F, velocity: velocity16)
        // Unlike MIDI 1.0, velocity 0 stays a note on.
        case 0x9: return .noteOn(key, note: byte3 & 0x7F, velocity: velocity16)
        case 0xA: return .polyPressure(key, note: byte3 & 0x7F, value32)
        case 0xB: return .controller(key, number: byte3 & 0x7F, value32)
        case 0xC: return .program(key, UInt8((w1 >> 24) & 0x7F))
        case 0xD: return .channelPressure(key, value32)
        case 0xE: return .pitchBend(key, value32)
        default: return nil
        }
    }
}
