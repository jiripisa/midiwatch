/// Composes MIDI 1.0 NRPN and RPN sequences (CC 99/98, 101/100 with data entry CC 6/38 and
/// increment/decrement CC 96/97) of one port into `.parameter` messages. Keeps state per channel
/// and group. MIDI 2.0 values arrive as `.parameter` already and are never composed here.
public struct ParameterAssembler: Sendable {

    private struct Selection {
        var nrpnMSB: UInt8?
        var nrpnLSB: UInt8?
        var rpnMSB: UInt8?
        var rpnLSB: UInt8?
        var isNRPN = true

        /// The selected parameter; nil until both select bytes are known and for the null parameter 127/127.
        var parameter: ParameterID? {
            let (msb, lsb) = isNRPN ? (nrpnMSB, nrpnLSB) : (rpnMSB, rpnLSB)
            guard let msb, let lsb, !(msb == 127 && lsb == 127) else { return nil }
            let payload = UInt16(msb) << 7 | UInt16(lsb)
            return isNRPN ? .nrpn(payload) : .rpn(payload)
        }
    }

    private struct Slot: Hashable {
        let key: ChannelKey
        let parameter: ParameterID
    }

    private var selections: [ChannelKey: Selection] = [:]
    private var values: [Slot: UInt16] = [:]

    public init() {}

    /// Feed every message of the port in order. Returns the composed `.parameter` message for every
    /// data message (CC 6, 38, 96, 97) that applies to a selected parameter, also when the value is
    /// unchanged (a device resending the same value is still logged); nil for everything else.
    public mutating func feed(_ m: MIDIMessage) -> MIDIMessage? {
        guard case .controller(let key, let number, let v) = m, v.bits == 7 else { return nil }
        let data = UInt8(truncatingIfNeeded: v.raw & 0x7F)
        var selection = selections[key] ?? Selection()
        switch number {
        case 99: selection.nrpnMSB = data; selection.isNRPN = true
        case 98: selection.nrpnLSB = data; selection.isNRPN = true
        case 101: selection.rpnMSB = data; selection.isNRPN = false
        case 100: selection.rpnLSB = data; selection.isNRPN = false
        case 6, 38, 96, 97:
            guard let parameter = selection.parameter else { return nil }
            return applyData(number, data, key, parameter)
        default: return nil
        }
        selections[key] = selection
        return nil
    }

    /// Whether the raw controller is part of a parameter sequence and so is hidden from the plain
    /// controller list: always for CC 98, 99, 100, 101; for CC 6, 38, 96, 97 only while a non-null
    /// parameter is selected on that channel. Ask it AFTER `feed` has seen the same message,
    /// because `feed` is what updates the selection.
    public func isParameterController(_ m: MIDIMessage) -> Bool {
        guard case .controller(let key, let number, let v) = m, v.bits == 7 else { return false }
        switch number {
        case 98, 99, 100, 101: return true
        case 6, 38, 96, 97: return selections[key]?.parameter != nil
        default: return false
        }
    }

    private mutating func applyData(_ number: UInt8, _ data: UInt8, _ key: ChannelKey,
                                    _ parameter: ParameterID) -> MIDIMessage? {
        let slot = Slot(key: key, parameter: parameter)
        let current = Int(values[slot] ?? 0)
        let new: Int
        switch number {
        case 6: new = Int(data) << 7 // an MSB resets the LSB to 0
        case 38: new = (current & ~0x7F) | Int(data) // MSB 0 when none was known
        case 96: new = current + 1
        default: new = current - 1
        }
        let clamped = UInt16(min(max(new, 0), 16383))
        values[slot] = clamped
        return .parameter(key, parameter, ControlValue(raw: UInt32(clamped), bits: 14))
    }
}
