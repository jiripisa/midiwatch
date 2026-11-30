import Foundation

/// What the log says of a message.
public struct LogText: Equatable, Sendable {
    public let message: String
    public let value: String

    public init(message: String, value: String) {
        self.message = message
        self.value = value
    }
}

/// The texts of numbers and names. They do not depend on the user's locale, as the UI is in English;
/// and numbers have no separators, so that they look as in the manual of a device.
public enum Formatting {

    // MARK: Values

    /// The integer as it was sent, in its native resolution.
    public static func value(_ value: ControlValue) -> String { String(value.raw) }

    /// Signed, from the centre, in its native resolution.
    public static func pitchBend(_ value: ControlValue) -> String {
        let offset = pitchBendOffset(value)
        return offset > 0 ? "+\(offset)" : String(offset)
    }

    /// -1...1, both ends and the centre exact.
    public static func pitchBendFraction(_ value: ControlValue) -> Double {
        let offset = Double(pitchBendOffset(value)), centre = Double(pitchBendCentre(value))
        return offset < 0 ? offset / centre : offset / (centre - 1)
    }

    private static func pitchBendOffset(_ value: ControlValue) -> Int64 { Int64(value.raw) - pitchBendCentre(value) }

    private static func pitchBendCentre(_ value: ControlValue) -> Int64 { 1 << (Int64(value.bits) - 1) }

    /// From 1, as devices show it.
    public static func program(_ program: UInt8) -> String { String(Int(program) + 1) }

    /// 60 is C4.
    public static func note(_ note: UInt8) -> String {
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        return "\(names[Int(note) % 12])\(Int(note) / 12 - 1)"
    }

    /// Two digits for each byte.
    public static func hex(_ bytes: some Sequence<UInt8>) -> String {
        let digits = Array("0123456789ABCDEF".utf8)
        var text: [UInt8] = []
        for byte in bytes {
            if !text.isEmpty { text.append(UInt8(ascii: " ")) }
            text.append(digits[Int(byte >> 4)])
            text.append(digits[Int(byte & 0xF)])
        }
        return String(decoding: text, as: UTF8.self)
    }

    /// All of a SysEx message as it was sent, with F0 and F7 as far as they arrived.
    public static func sysEx(_ content: [UInt8], _ extent: SysExExtent) -> String { hex(sent(content, extent)) }

    private static func sent(_ content: [UInt8], _ extent: SysExExtent) -> [UInt8] {
        (extent.hasStart ? [0xF0] : []) + content + (extent.hasEnd ? [0xF7] : [])
    }

    /// How many bytes of a SysEx message the log shows, 16 in a line.
    public static let sysExShown = 64
    private static let bytesPerLine = 16

    public static func sysExLineCount(_ extent: SysExExtent) -> Int {
        (min(extent.size, sysExShown) + bytesPerLine - 1) / bytesPerLine
    }

    /// The beginning of a SysEx message with F0 and F7; ` …` stands for what is beyond. `content` is at
    /// least as much of the content as is shown, `extent` what it was all together.
    public static func sysExLines(_ content: [UInt8], _ extent: SysExExtent) -> [String] {
        let isCut = extent.size > sysExShown
        let shown = Array(sent(content, extent).prefix(sysExShown))
        var lines = stride(from: 0, to: shown.count, by: bytesPerLine).map {
            hex(shown[$0..<min($0 + bytesPerLine, shown.count)])
        }
        if isCut { lines[lines.count - 1] += " …" }
        return lines
    }

    private static func hex(_ value: some BinaryInteger, digits: Int) -> String {
        let text = String(value, radix: 16, uppercase: true)
        return String(repeating: "0", count: max(digits - text.count, 0)) + text
    }

    // MARK: Clock and time

    /// With one decimal and a point.
    public static func bpm(_ bpm: Double?) -> String {
        "\(bpm.map { decimal($0) } ?? "–") BPM"
    }

    /// As bar.beat.
    public static func position(_ position: SongPosition) -> String { "\(position.bar).\(position.beat)" }

    /// The time of day as HH:mm:ss.SSS.
    public static func time(_ date: Date, in zone: TimeZone = .current) -> String {
        let milliseconds = Int64((date.timeIntervalSince1970 * 1000).rounded(.down)) + Int64(zone.secondsFromGMT(for: date)) * 1000
        let day: Int64 = 86_400_000
        let rest = (milliseconds % day + day) % day
        func padded(_ number: Int64, _ digits: Int) -> String {
            let text = String(number)
            return String(repeating: "0", count: max(digits - text.count, 0)) + text
        }
        return "\(padded(rest / 3_600_000, 2)):\(padded(rest / 60_000 % 60, 2)):\(padded(rest / 1000 % 60, 2)).\(padded(rest % 1000, 3))"
    }

    public static func secondsBack(_ seconds: Double) -> String { "\(decimal(seconds)) s before the end" }

    /// Of a roll.
    public static func window(_ seconds: Double) -> String {
        seconds == seconds.rounded() ? "\(Int(seconds)) s" : "\(decimal(seconds)) s"
    }

    private static func decimal(_ value: Double) -> String { String(format: "%.1f", value) }

    public static func lost(_ count: Int) -> String { count == 1 ? "1 message lost" : "\(count) messages lost" }

    public static func lostShort(_ count: Int) -> String { "\(count) lost" }

    // MARK: Channels and controls

    /// "2", or "G1 2" with the group.
    public static func channelNumber(_ key: ChannelKey, showsGroup: Bool) -> String {
        group(key, showsGroup) + String(key.channel + 1)
    }

    /// "Ch 2", or "G1 Ch 2" with the group.
    public static func channelShort(_ key: ChannelKey, showsGroup: Bool) -> String {
        group(key, showsGroup) + "Ch \(key.channel + 1)"
    }

    /// The title of a section.
    public static func section(_ section: SectionID, showsGroup: Bool) -> String {
        switch section {
        case .all: "All"
        case .channel(let key): group(key, showsGroup) + "Channel \(key.channel + 1)"
        }
    }

    private static func group(_ key: ChannelKey, _ isShown: Bool) -> String { isShown ? "G\(key.group + 1) " : "" }

    public static func control(_ control: Control) -> String {
        switch control {
        case .cc(let number): "CC \(number)"
        case .parameter(.nrpn(let number)): "NRPN \(number)"
        case .parameter(.rpn(let number)): "RPN \(number)"
        }
    }

    /// Nil when there is none.
    public static func standardName(_ control: Control) -> String? {
        if case .cc(let number) = control { ControllerNames.standard(number) } else { nil }
    }

    // MARK: The log

    /// Of the displayed message, which is the composed one of a composed line; or of the one that arrived.
    public static func log(_ entry: LogEntry, raw: Bool = false) -> LogText {
        switch raw ? entry.raw : entry.message {
        case .noteOn(_, let note, let velocity):
            LogText(message: "Note on \(named(note))", value: value(velocity))
        case .noteOff(_, let note, let velocity):
            LogText(message: "Note off \(named(note))", value: value(velocity))
        case .polyPressure(_, let note, let pressure):
            LogText(message: "Poly pressure \(named(note))", value: value(pressure))
        case .channelPressure(_, let pressure):
            LogText(message: "Channel pressure", value: value(pressure))
        case .controller(_, let number, let controlValue):
            LogText(message: control(.cc(number)), value: value(controlValue))
        case .parameter(_, let id, let controlValue):
            LogText(message: control(.parameter(id)), value: value(controlValue))
        case .program(_, let number):
            LogText(message: "Program change", value: program(number))
        case .pitchBend(_, let bend):
            LogText(message: "Pitch bend", value: pitchBend(bend))
        case .clock: LogText(message: "Clock", value: "")
        case .start: LogText(message: "Start", value: "")
        case .continuePlay: LogText(message: "Continue", value: "")
        case .stop: LogText(message: "Stop", value: "")
        case .songPosition(let sixteenths):
            LogText(message: "Song position", value: "\(sixteenths) (\(position(SongPosition(sixteenths: sixteenths))))")
        case .songSelect(let number): LogText(message: "Song select", value: String(number))
        case .tuneRequest: LogText(message: "Tune request", value: "")
        case .quarterFrame(let piece, let bits): LogText(message: "MTC quarter frame \(piece)", value: String(bits))
        case .systemReset: LogText(message: "System reset", value: "")
        case .activeSensing: LogText(message: "Active Sensing", value: "")
        case .sysEx(let bytes), .sysExFragment(_, _, let bytes):
            sysEx(entry.sysEx ?? SysExExtent(length: bytes.count), isKept: !bytes.isEmpty)
        case .other(let words):
            LogText(message: "Other", value: words.map { hex($0, digits: 8) }.joined(separator: " "))
        }
    }

    private static func named(_ note: UInt8) -> String { "\(note) (\(self.note(note)))" }

    private static func sysEx(_ extent: SysExExtent, isKept: Bool) -> LogText {
        var value = extent.size == 1 ? "1 byte" : "\(extent.size) bytes"
        if !extent.hasStart { value += extent.hasEnd ? ", without its start" : ", without its start and end" }
        // As too long, or dropped for newer ones.
        if extent.length > 0, !isKept { value += ", content not kept" }
        return LogText(message: extent.isWhole ? "SysEx" : extent.hasStart ? "SysEx, unfinished" : "SysEx fragment", value: value)
    }
}
