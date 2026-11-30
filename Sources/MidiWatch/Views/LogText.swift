import AppKit
import MidiWatchCore

/// The columns of the log.
enum LogColumns {
    static let rowHeight = 19.0
    static let padding = 8.0
    /// Keeps the values clear of the scroller.
    static let trailing = 18.0
    static let disclosure = 12.0
    static let time = 92.0
    static let channel = 42.0
    static let spacing = 8.0
    static let hexLineHeight = 13.0
    /// Below the bytes of a SysEx message.
    static let hexMargin = 5.0
}

extension LogEntry {

    /// Of a SysEx message, nil for another one and when it is no longer kept.
    var keptSysEx: (content: [UInt8], extent: SysExExtent)? {
        guard case .sysEx(let content) = message, let sysEx, sysEx.length == 0 || !content.isEmpty else { return nil }
        return (content, sysEx)
    }
}

/// What a row of the log says.
struct LogRowText: Equatable {

    struct Line: Equatable {
        var time = "", channel = "", message = "", value = ""

        init(_ entry: LogEntry, raw: Bool, showsGroup: Bool, date: (Double) -> Date?) {
            let text = Formatting.log(entry, raw: raw)
            time = date(entry.time).map { Formatting.time($0) } ?? ""
            channel = (raw ? entry.raw : entry.message).channel.map { Formatting.channelNumber($0, showsGroup: showsGroup) } ?? ""
            message = text.message
            value = text.value
        }

        var spoken: String {
            [time, channel.isEmpty ? "" : "Channel \(channel)", message, value].filter { !$0.isEmpty }.joined(separator: ", ")
        }
    }

    /// The history knows that there was an interruption, not why.
    static let gap = "Interruption"

    /// Of an interruption or a loss, which have nothing else.
    let marker: String?
    let isLoss: Bool
    /// The line of the entry, then the raw messages of a composed line.
    let lines: [Line]
    let hex: [String]

    init(_ entry: LogEntry, raw: [LogEntry]?, showsGroup: Bool, date: (Double) -> Date?) {
        marker = !entry.isGap ? nil : entry.lost > 0 ? Formatting.lost(entry.lost) : Self.gap
        isLoss = entry.lost > 0
        lines = entry.isGap ? [] : [Line(entry, raw: false, showsGroup: showsGroup, date: date)]
            + (raw ?? []).map { Line($0, raw: true, showsGroup: showsGroup, date: date) }
        hex = entry.keptSysEx.map { Formatting.sysExLines($0.content, $0.extent) } ?? []
    }

    var spoken: String { marker ?? (lines.map(\.spoken) + hex).joined(separator: "; ") }

    /// What the row takes, without its text.
    static func height(_ entry: LogEntry, rawCount: Int) -> Double {
        let hexLines = entry.keptSysEx.map { Formatting.sysExLineCount($0.extent) } ?? 0
        return Double(1 + rawCount) * LogColumns.rowHeight
            + (hexLines > 0 ? Double(hexLines) * LogColumns.hexLineHeight + LogColumns.hexMargin : 0)
    }
}

/// Draws text of one monospaced font at equal steps, so there is nothing to lay out. That takes a small
/// part of the time of AppKit's text.
struct MonospacedText {

    let font: NSFont
    let advance: Double
    private let baseline: Double
    private let glyphs: [CGGlyph]
    private let ellipsis: CGGlyph

    init(size: Double) {
        font = .monospacedSystemFont(ofSize: size, weight: .regular)
        advance = Double(font.maximumAdvancement.width)
        baseline = Double(font.ascender + font.descender) / 2
        glyphs = Self.glyphs(Array(0..<128), font)
        ellipsis = Self.glyphs(Array("…".utf16), font)[0]
    }

    private static func glyphs(_ characters: [UniChar], _ font: NSFont) -> [CGGlyph] {
        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
        CTFontGetGlyphsForCharacters(font as CTFont, characters, &glyphs, characters.count)
        return glyphs
    }

    func width(_ text: String) -> Double { Double(text.unicodeScalars.count) * advance }

    /// From `x`, in the middle of `y` and `height`, in a flipped context with its colour set. What is
    /// wider than `width` is cut and ends with an ellipsis.
    func draw(_ text: String, x: Double, y: Double, height: Double, width: Double, in context: CGContext) {
        var drawn = text.unicodeScalars.map { $0.isASCII ? glyphs[Int($0.value)] : ellipsis }
        let room = Int((width / advance + 0.01).rounded(.down))
        guard room > 0, !drawn.isEmpty else { return }
        if drawn.count > room { drawn = drawn.prefix(room - 1) + [ellipsis] }
        // The text matrix turns the glyphs over, so their positions are upwards.
        let line = -(y + height / 2 + baseline).rounded()
        let positions = drawn.indices.map { CGPoint(x: x + Double($0) * advance, y: line) }
        CTFontDrawGlyphs(font as CTFont, drawn, positions, drawn.count, context)
    }
}
