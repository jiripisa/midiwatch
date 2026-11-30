import Foundation
import Testing
@testable import MidiWatchCore

@Suite("Formatting")
struct FormattingTests {

    private let key = ChannelKey(group: 0, channel: 1), grouped = ChannelKey(group: 1, channel: 1)

    private func value(_ raw: UInt32, _ bits: UInt8) -> ControlValue { ControlValue(raw: raw, bits: bits) }

    private func text(_ message: MIDIMessage, _ sysEx: SysExExtent? = nil) -> LogText {
        Formatting.log(LogEntry(id: 0, time: 0, raw: message, sysEx: sysEx))
    }

    @Test("A value is the integer in its native resolution, without separators", arguments: [
        (UInt32(88), UInt8(7), "88"), (16383, 14, "16383"), (65535, 16, "65535"), (4_294_967_295, 32, "4294967295"), (0, 7, "0"),
    ])
    func values(raw: UInt32, bits: UInt8, expected: String) {
        #expect(Formatting.value(value(raw, bits)) == expected)
    }

    @Test("Pitch bend is signed around the centre, in its native resolution", arguments: [
        (UInt32(9216), UInt8(14), "+1024"), (8192, 14, "0"), (7168, 14, "-1024"), (0, 14, "-8192"), (16383, 14, "+8191"),
        (0x8000_0000, 32, "0"), (0x8000_0001, 32, "+1"), (0, 32, "-2147483648"), (0xFFFF_FFFF, 32, "+2147483647"),
    ])
    func pitchBend(raw: UInt32, bits: UInt8, expected: String) {
        #expect(Formatting.pitchBend(value(raw, bits)) == expected)
    }

    @Test("The pitch bend bar reaches both ends exactly, and its centre", arguments: [
        (UInt32(0), UInt8(14), -1.0), (8192, 14, 0), (16383, 14, 1), (4096, 14, -0.5),
        (0, 32, -1), (0x8000_0000, 32, 0), (0xFFFF_FFFF, 32, 1),
    ])
    func pitchBendFraction(raw: UInt32, bits: UInt8, expected: Double) {
        #expect(Formatting.pitchBendFraction(value(raw, bits)) == expected)
    }

    @Test("BPM has one decimal and a point", arguments: [
        (120.0, "120.0 BPM"), (99.96, "100.0 BPM"), (87.54, "87.5 BPM"), (1000.0, "1000.0 BPM"),
    ])
    func bpm(bpm: Double, expected: String) {
        #expect(Formatting.bpm(bpm) == expected)
    }

    @Test("Without a tempo there is a dash") func noBPM() { #expect(Formatting.bpm(nil) == "– BPM") }

    @Test("The song position is bar.beat")
    func position() {
        #expect(Formatting.position(SongPosition(bar: 12, beat: 3)) == "12.3")
    }

    @Test("A time of day has milliseconds and the zone's offset")
    func time() throws {
        let date = Date(timeIntervalSince1970: 1_000_000_000.2407)
        let utc = try #require(TimeZone(secondsFromGMT: 0)), plus = try #require(TimeZone(secondsFromGMT: 5400))
        #expect(Formatting.time(date, in: utc) == "01:46:40.240")
        #expect(Formatting.time(date, in: plus) == "03:16:40.240")
        #expect(Formatting.time(Date(timeIntervalSince1970: 86_399.9999), in: utc) == "23:59:59.999")
        #expect(Formatting.time(Date(timeIntervalSince1970: 0), in: utc) == "00:00:00.000")
    }

    @Test("The group is shown only when asked for; both count from 1")
    func channels() {
        #expect(Formatting.channelNumber(key, showsGroup: false) == "2")
        #expect(Formatting.channelNumber(grouped, showsGroup: true) == "G2 2")
        #expect(Formatting.channelShort(key, showsGroup: false) == "Ch 2")
        #expect(Formatting.channelShort(grouped, showsGroup: true) == "G2 Ch 2")
        #expect(Formatting.section(.all, showsGroup: true) == "All")
        #expect(Formatting.section(.channel(key), showsGroup: false) == "Channel 2")
        #expect(Formatting.section(.channel(grouped), showsGroup: true) == "G2 Channel 2")
    }

    @Test("Controls have their number; an NRPN is one number")
    func controls() {
        #expect(Formatting.control(.cc(74)) == "CC 74")
        #expect(Formatting.control(.parameter(.nrpn(123))) == "NRPN 123")
        #expect(Formatting.control(.parameter(.rpn(0))) == "RPN 0")
    }

    @Test("Only CCs have standard names")
    func controlNames() {
        #expect(Formatting.standardName(.cc(74)) == "Brightness")
        #expect(Formatting.standardName(.cc(3)) == nil)
        #expect(Formatting.standardName(.parameter(.nrpn(74))) == nil)
    }

    @Test("Programs count from 1") func program() { #expect(Formatting.program(0) == "1" && Formatting.program(127) == "128") }

    @Test("Notes: 60 is C4", arguments: [(UInt8(60), "C4"), (0, "C-1"), (127, "G9"), (61, "C#4"), (59, "B3")])
    func notes(note: UInt8, expected: String) {
        #expect(Formatting.note(note) == expected)
    }

    @Test("Hex has two digits for each byte")
    func hex() {
        #expect(Formatting.hex([0x7E, 0x00, 0xF]) == "7E 00 0F")
        #expect(Formatting.hex([]) == "")
        #expect(Formatting.hex([UInt8](repeating: 1, count: 65)).count == 65 * 3 - 1)
    }

    @Test("A SysEx message has F0 and F7, 16 bytes in a line, and what is beyond 64 bytes is cut")
    func sysExLines() {
        #expect(Formatting.sysExLines([], SysExExtent(length: 0)) == ["F0 F7"])
        #expect(Formatting.sysExLines([0x7E, 0x7F], SysExExtent(length: 2)) == ["F0 7E 7F F7"])
        let line = Array(repeating: "07", count: 16).joined(separator: " "), start = "F0 " + line.dropFirst(3)
        let all = [UInt8](repeating: 7, count: 100)
        #expect(Formatting.sysExLines(Array(all.prefix(14)), SysExExtent(length: 14)) == [start.dropLast(2) + "F7"])
        #expect(Formatting.sysExLines(Array(all.prefix(15)), SysExExtent(length: 15)) == [start, "F7"])
        #expect(Formatting.sysExLines(Array(all.prefix(62)), SysExExtent(length: 62)) == [start, line, line, line.dropLast(2) + "F7"])
        #expect(Formatting.sysExLines(Array(all.prefix(63)), SysExExtent(length: 63)) == [start, line, line, line + " …"])
        // Only as much of the content as is shown.
        #expect(Formatting.sysExLines(Array(all.prefix(64)), SysExExtent(length: 100)) == [start, line, line, line + " …"])
    }

    @Test("The number of lines needs only the length", arguments: [0, 2, 14, 15, 62, 63, 100, 1_000_000])
    func sysExLineCount(length: Int) {
        let content = [UInt8](repeating: 7, count: min(length, 64))
        #expect(Formatting.sysExLineCount(SysExExtent(length: length)) == Formatting.sysExLines(content, SysExExtent(length: length)).count)
    }

    @Test("A copied SysEx message is whole")
    func sysExCopy() {
        #expect(Formatting.sysEx([1, 2], SysExExtent(length: 2)) == "F0 01 02 F7")
        #expect(Formatting.sysEx([UInt8](repeating: 1, count: 1000), SysExExtent(length: 1000)).count == 1002 * 3 - 1)
    }

    @Test("Scroll back says how far")
    func secondsBack() {
        #expect(Formatting.secondsBack(12.34) == "12.3 s before the end")
        #expect(Formatting.window(8) == "8 s" && Formatting.window(2.5) == "2.5 s")
    }

    @Test("Lost messages are counted")
    func lost() {
        #expect(Formatting.lost(1) == "1 message lost" && Formatting.lost(12345) == "12345 messages lost")
        #expect(Formatting.lostShort(12345) == "12345 lost")
    }

    @Test("The log names each message and gives its value as it was sent")
    func log() {
        #expect(text(.noteOn(key, note: 60, velocity: value(100, 7))) == LogText(message: "Note on 60 (C4)", value: "100"))
        #expect(text(.noteOff(key, note: 60, velocity: value(0, 16))) == LogText(message: "Note off 60 (C4)", value: "0"))
        #expect(text(.polyPressure(key, note: 61, value(9, 7))) == LogText(message: "Poly pressure 61 (C#4)", value: "9"))
        #expect(text(.channelPressure(key, value(9, 7))) == LogText(message: "Channel pressure", value: "9"))
        #expect(text(.controller(key, number: 74, value(88, 7))) == LogText(message: "CC 74", value: "88"))
        #expect(text(.parameter(key, .nrpn(123), value(456, 14))) == LogText(message: "NRPN 123", value: "456"))
        #expect(text(.program(key, 4)) == LogText(message: "Program change", value: "5"))
        #expect(text(.pitchBend(key, value(9216, 14))) == LogText(message: "Pitch bend", value: "+1024"))
        #expect(text(.start) == LogText(message: "Start", value: ""))
        #expect(text(.continuePlay) == LogText(message: "Continue", value: ""))
        #expect(text(.stop) == LogText(message: "Stop", value: ""))
        #expect(text(.songPosition(20)) == LogText(message: "Song position", value: "20 (2.2)"))
        #expect(text(.songSelect(5)) == LogText(message: "Song select", value: "5"))
        #expect(text(.quarterFrame(piece: 3, value: 5)) == LogText(message: "MTC quarter frame 3", value: "5"))
        #expect(text(.tuneRequest) == LogText(message: "Tune request", value: ""))
        #expect(text(.systemReset) == LogText(message: "System reset", value: ""))
        #expect(text(.other([0x40A0_3C00, 0xFF])) == LogText(message: "Other", value: "40A03C00 000000FF"))
    }

    @Test("A composed line is named for its parameter, and its raw message for the controller")
    func composedLog() {
        let entry = LogEntry(
            id: 3, time: 0, raw: .controller(key, number: 6, value(3, 7)), message: .parameter(key, .nrpn(5), value(384, 14)),
            rawIDs: [1, 2, 3]
        )
        #expect(Formatting.log(entry) == LogText(message: "NRPN 5", value: "384"))
        #expect(Formatting.log(entry, raw: true) == LogText(message: "CC 6", value: "3"))
    }

    @Test("SysEx has its length with F0 and F7, also when its content was dropped")
    func sysEx() {
        #expect(text(.sysEx([1, 2]), SysExExtent(length: 2)) == LogText(message: "SysEx", value: "4 bytes"))
        #expect(text(.sysEx([]), SysExExtent(length: 0)) == LogText(message: "SysEx", value: "2 bytes"))
        #expect(text(.sysEx([]), SysExExtent(length: 5)) == LogText(message: "SysEx", value: "7 bytes, content not kept"))
    }

    @Test("A SysEx that did not complete says what is missing, and has F0 and F7 only if they came")
    func incompleteSysEx() {
        let unfinished = SysExExtent(length: 2, hasStart: true, hasEnd: false)
        let headless = SysExExtent(length: 2, hasStart: false, hasEnd: true)
        let middle = SysExExtent(length: 1, hasStart: false, hasEnd: false)
        #expect(text(.sysEx([1, 2]), unfinished) == LogText(message: "SysEx, unfinished", value: "3 bytes"))
        #expect(text(.sysEx([1, 2]), headless) == LogText(message: "SysEx fragment", value: "3 bytes, without its start"))
        #expect(text(.sysEx([1]), middle) == LogText(message: "SysEx fragment", value: "1 byte, without its start and end"))
        #expect(text(.sysEx([]), unfinished) == LogText(message: "SysEx, unfinished", value: "3 bytes, content not kept"))
        #expect(Formatting.sysExLines([1, 2], unfinished) == ["F0 01 02"])
        #expect(Formatting.sysExLines([1, 2], headless) == ["01 02 F7"])
        #expect(Formatting.sysExLines([1], middle) == ["01"])
        #expect(Formatting.sysEx([1, 2], unfinished) == "F0 01 02" && Formatting.sysEx([1, 2], headless) == "01 02 F7")
        let long = [UInt8](repeating: 1, count: 64)
        #expect(Formatting.sysExLines(long, SysExExtent(length: 64, hasStart: false, hasEnd: false)).last?.hasSuffix("01 01") == true)
        #expect(Formatting.sysExLines(long, SysExExtent(length: 65, hasStart: false, hasEnd: false)).last?.hasSuffix("01 …") == true)
        for length in [0, 1, 15, 16, 17, 63, 64, 65, 1000] {
            for (start, end) in [(true, true), (true, false), (false, true), (false, false)] {
                let extent = SysExExtent(length: length, hasStart: start, hasEnd: end)
                let content = [UInt8](repeating: 7, count: min(length, 64))
                #expect(Formatting.sysExLineCount(extent) == Formatting.sysExLines(content, extent).count)
            }
        }
    }
}

@Suite("WallClock")
struct WallClockTests {

    @Test("Without a sample there is no date; with one, times before and after it are dated by it")
    func one() {
        var clock = WallClock()
        #expect(clock.date(of: 5) == nil)
        clock.sample(host: 100, wall: 1_000_100)
        #expect(clock.date(of: 100)?.timeIntervalSince1970 == 1_000_100)
        #expect(clock.date(of: 90)?.timeIntervalSince1970 == 1_000_090)
        #expect(clock.date(of: 160)?.timeIntervalSince1970 == 1_000_160)
    }

    @Test("After a sleep, earlier times keep their dates and later ones get the new ones")
    func sleep() {
        var clock = WallClock()
        clock.sample(host: 100, wall: 1000)
        clock.sample(host: 200, wall: 1100)
        // Host time stood still for an hour.
        clock.sample(host: 201, wall: 4701)
        #expect(clock.date(of: 150)?.timeIntervalSince1970 == 1050)
        #expect(clock.date(of: 201)?.timeIntervalSince1970 == 4701)
        #expect(clock.date(of: 300)?.timeIntervalSince1970 == 4800)
    }

    @Test("Small differences between samples add nothing")
    func jitter() {
        var clock = WallClock()
        for frame in 0..<1000 {
            clock.sample(host: Double(frame) / 60, wall: 1000 + Double(frame) / 60 + (frame % 2 == 0 ? 0.0005 : 0))
        }
        #expect(clock.sampleCount == 1)
    }
}
