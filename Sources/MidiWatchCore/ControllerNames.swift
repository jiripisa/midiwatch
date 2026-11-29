/// The standard names of the MIDI 1.0 controller list.
public enum ControllerNames {

    /// The name of controller number `cc`; nil for undefined numbers. An LSB (32-63) is named
    /// after its MSB plus " LSB".
    public static func standard(_ cc: UInt8) -> String? {
        if let name = names[cc] { return name }
        if (32...63).contains(cc), let msb = names[cc - 32] {
            // CC 6 is already called "Data Entry MSB".
            return cc == 38 ? "Data Entry LSB" : msb + " LSB"
        }
        return nil
    }

    private static let names: [UInt8: String] = [
        0: "Bank Select", 1: "Modulation", 2: "Breath Controller", 4: "Foot Controller",
        5: "Portamento Time", 6: "Data Entry MSB", 7: "Volume", 8: "Balance", 10: "Pan",
        11: "Expression", 12: "Effect Control 1", 13: "Effect Control 2",
        16: "General Purpose 1", 17: "General Purpose 2", 18: "General Purpose 3", 19: "General Purpose 4",
        64: "Sustain", 65: "Portamento", 66: "Sostenuto", 67: "Soft Pedal", 68: "Legato Footswitch",
        69: "Hold 2", 70: "Sound Variation", 71: "Resonance", 72: "Release", 73: "Attack",
        74: "Brightness", 75: "Decay", 76: "Vibrato Rate", 77: "Vibrato Depth", 78: "Vibrato Delay",
        79: "Sound Controller 10",
        80: "General Purpose 5", 81: "General Purpose 6", 82: "General Purpose 7", 83: "General Purpose 8",
        84: "Portamento Control", 88: "High Resolution Velocity Prefix",
        91: "Reverb", 92: "Tremolo", 93: "Chorus", 94: "Detune", 95: "Phaser",
        96: "Data Increment", 97: "Data Decrement", 98: "NRPN LSB", 99: "NRPN MSB",
        100: "RPN LSB", 101: "RPN MSB",
        120: "All Sound Off", 121: "Reset All Controllers", 122: "Local Control", 123: "All Notes Off",
        124: "Omni Mode Off", 125: "Omni Mode On", 126: "Mono Mode On", 127: "Poly Mode On",
    ]
}
