import Testing
@testable import MidiWatchCore

@Suite("ControllerNames")
struct ControllerNamesTests {

    @Test("Standard names of the MIDI 1.0 controller list")
    func standardNames() {
        let expected: [UInt8: String] = [
            0: "Bank Select", 1: "Modulation", 6: "Data Entry MSB", 7: "Volume", 10: "Pan",
            11: "Expression", 64: "Sustain", 71: "Resonance", 72: "Release", 73: "Attack",
            74: "Brightness", 91: "Reverb", 93: "Chorus", 120: "All Sound Off",
            121: "Reset All Controllers", 122: "Local Control", 123: "All Notes Off",
        ]
        for (number, name) in expected {
            #expect(ControllerNames.standard(number) == name, "CC \(number)")
        }
    }

    @Test("An LSB 32-63 is named after its MSB plus LSB")
    func lsbNames() {
        #expect(ControllerNames.standard(32) == "Bank Select LSB")
        #expect(ControllerNames.standard(33) == "Modulation LSB")
        #expect(ControllerNames.standard(38) == "Data Entry LSB")
        #expect(ControllerNames.standard(39) == "Volume LSB")
        #expect(ControllerNames.standard(42) == "Pan LSB")
        #expect(ControllerNames.standard(43) == "Expression LSB")
    }

    @Test("Undefined numbers have no name")
    func undefined() {
        for number: UInt8 in [3, 9, 14, 15, 20, 31, 35, 41, 46, 85, 87, 89, 90, 102, 119, 128, 255] {
            #expect(ControllerNames.standard(number) == nil, "CC \(number)")
        }
    }

    @Test("Every defined number below 128 has a distinct name")
    func distinct() {
        let names = (UInt8(0)..<128).compactMap { ControllerNames.standard($0) }
        #expect(Set(names).count == names.count)
    }
}
