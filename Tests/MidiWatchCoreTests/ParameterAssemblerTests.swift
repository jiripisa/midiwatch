import Testing
@testable import MidiWatchCore

@Suite("ParameterAssembler")
struct ParameterAssemblerTests {

    private let ch0 = ChannelKey(group: 0, channel: 0)
    private let ch1 = ChannelKey(group: 0, channel: 1)

    private func cc(_ n: UInt8, _ v: UInt8, _ key: ChannelKey? = nil) -> MIDIMessage {
        .controller(key ?? ch0, number: n, ControlValue(raw: UInt32(v), bits: 7))
    }

    private func param(_ id: ParameterID, _ v: UInt32, _ key: ChannelKey? = nil) -> MIDIMessage {
        .parameter(key ?? ch0, id, ControlValue(raw: v, bits: 14))
    }

    private func feed(_ a: inout ParameterAssembler, _ messages: [MIDIMessage]) -> [MIDIMessage?] {
        messages.map { a.feed($0) }
    }

    @Test("NRPN select then MSB and LSB composes 14 bits")
    func nrpnMSBThenLSB() {
        var a = ParameterAssembler()
        #expect(a.feed(cc(99, 0)) == nil)
        #expect(a.feed(cc(98, 123)) == nil)
        #expect(a.feed(cc(6, 3)) == param(.nrpn(123), 384))
        #expect(a.feed(cc(38, 72)) == param(.nrpn(123), 456))
    }

    @Test("a later MSB alone gives MSB * 128")
    func msbAloneResetsLSB() {
        var a = ParameterAssembler()
        _ = feed(&a, [cc(99, 0), cc(98, 1), cc(6, 3), cc(38, 72)])
        #expect(a.feed(cc(6, 4)) == param(.nrpn(1), 512))
    }

    @Test("LSB before MSB uses MSB 0")
    func lsbFirst() {
        var a = ParameterAssembler()
        _ = feed(&a, [cc(99, 0), cc(98, 5)])
        #expect(a.feed(cc(38, 72)) == param(.nrpn(5), 72))
        #expect(a.feed(cc(6, 3)) == param(.nrpn(5), 384))
    }

    @Test("LSB uses the last known MSB of the parameter")
    func lsbUsesLastMSB() {
        var a = ParameterAssembler()
        _ = feed(&a, [cc(99, 0), cc(98, 5), cc(6, 3), cc(99, 0), cc(98, 6), cc(99, 0), cc(98, 5)])
        #expect(a.feed(cc(38, 10)) == param(.nrpn(5), 394))
    }

    @Test("data increment and decrement change by one")
    func incrementDecrement() {
        var a = ParameterAssembler()
        _ = feed(&a, [cc(99, 0), cc(98, 1), cc(6, 1), cc(38, 127)])
        #expect(a.feed(cc(96, 0)) == param(.nrpn(1), 256))
        #expect(a.feed(cc(97, 0)) == param(.nrpn(1), 255))
    }

    @Test("increment without a known value starts from 0; clamps")
    func incrementFromZeroAndClamp() {
        var a = ParameterAssembler()
        _ = feed(&a, [cc(101, 0), cc(100, 2)])
        #expect(a.feed(cc(96, 0)) == param(.rpn(2), 1))
        #expect(a.feed(cc(97, 0)) == param(.rpn(2), 0))
        #expect(a.feed(cc(97, 0)) == param(.rpn(2), 0))
        _ = a.feed(cc(6, 127))
        _ = a.feed(cc(38, 127))
        #expect(a.feed(cc(96, 0)) == param(.rpn(2), 16383))
    }

    @Test("RPN uses 101 and 100")
    func rpn() {
        var a = ParameterAssembler()
        _ = feed(&a, [cc(101, 0), cc(100, 0)])
        #expect(a.feed(cc(6, 12)) == param(.rpn(0), 1536))
    }

    @Test("a new select message replaces the selection type")
    func selectionTypeSwitch() {
        var a = ParameterAssembler()
        _ = feed(&a, [cc(99, 1), cc(98, 2), cc(101, 0), cc(100, 3)])
        #expect(a.feed(cc(6, 1)) == param(.rpn(3), 128))
        _ = a.feed(cc(98, 2))
        #expect(a.feed(cc(6, 1)) == param(.nrpn(130), 128))
    }

    @Test("127/127 selects nothing and CC 6 is ordinary")
    func nullParameter() {
        var a = ParameterAssembler()
        _ = feed(&a, [cc(101, 127), cc(100, 127)])
        #expect(a.feed(cc(6, 5)) == nil)
        #expect(a.isParameterController(cc(6, 5)) == false)
        #expect(a.isParameterController(cc(100, 127)))
    }

    @Test("CC 6 with nothing selected is ordinary")
    func nothingSelected() {
        var a = ParameterAssembler()
        #expect(a.feed(cc(6, 5)) == nil)
        #expect(a.isParameterController(cc(6, 5)) == false)
        _ = a.feed(cc(99, 1))
        #expect(a.feed(cc(6, 5)) == nil)
        #expect(a.isParameterController(cc(6, 5)) == false)
    }

    @Test("isParameterController after selection")
    func isParameterController() {
        var a = ParameterAssembler()
        for n: UInt8 in [98, 99, 100, 101] { #expect(a.isParameterController(cc(n, 0))) }
        _ = feed(&a, [cc(99, 0), cc(98, 1)])
        for n: UInt8 in [6, 38, 96, 97] { #expect(a.isParameterController(cc(n, 0))) }
        #expect(a.isParameterController(cc(7, 0)) == false)
        #expect(a.isParameterController(cc(6, 0, ch1)) == false)
        #expect(a.isParameterController(.noteOn(ch0, note: 6, velocity: ControlValue(raw: 1, bits: 7))) == false)
    }

    @Test("channels and groups do not mix")
    func interleaved() {
        var a = ParameterAssembler()
        let g1 = ChannelKey(group: 1, channel: 0)
        _ = a.feed(cc(99, 0)); _ = a.feed(cc(99, 0, ch1)); _ = a.feed(cc(99, 0, g1))
        _ = a.feed(cc(98, 1)); _ = a.feed(cc(98, 2, ch1)); _ = a.feed(cc(98, 3, g1))
        #expect(a.feed(cc(6, 1, ch1)) == param(.nrpn(2), 128, ch1))
        #expect(a.feed(cc(6, 1)) == param(.nrpn(1), 128))
        #expect(a.feed(cc(6, 1, g1)) == param(.nrpn(3), 128, g1))
    }

    @Test("an unchanged value is reported again")
    func unchanged() {
        var a = ParameterAssembler()
        _ = feed(&a, [cc(99, 0), cc(98, 1)])
        #expect(a.feed(cc(6, 3)) == param(.nrpn(1), 384))
        #expect(a.feed(cc(6, 3)) == param(.nrpn(1), 384))
    }

    @Test("other messages and non-7-bit controllers are ignored")
    func ignored() {
        var a = ParameterAssembler()
        let wide = MIDIMessage.controller(ch0, number: 99, ControlValue(raw: 0, bits: 32))
        #expect(a.feed(wide) == nil)
        #expect(a.feed(.clock) == nil)
        #expect(a.isParameterController(wide) == false)
    }
}
