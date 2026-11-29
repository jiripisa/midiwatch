import AppKit
import MidiWatchCore
import SwiftUI

/// A line of the log, or a line across it where the stream was interrupted.
struct LogRow: View {

    let entry: LogEntry
    /// The raw messages of a composed line, while they are shown.
    let raw: [LogEntry]?
    let showsGroup: Bool
    let date: (Double) -> Date?
    let toggle: () -> Void

    /// What `body` takes; the table must know it without drawing the row.
    static func height(_ entry: LogEntry, rawCount: Int) -> Double {
        let hexLines = entry.sysExBytes.map(SysExContent.lines)?.count ?? 0
        return Double(1 + rawCount) * LogColumns.rowHeight
            + (hexLines > 0 ? Double(hexLines) * SysExContent.lineHeight + SysExContent.margin : 0)
    }

    var body: some View {
        if entry.isGap {
            LogGap()
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    ZStack { disclosure }
                        .frame(width: LogColumns.disclosure, alignment: .leading)
                    LogLine(entry: entry, text: Formatting.log(entry), showsGroup: showsGroup, date: date)
                }
                if let bytes = entry.sysExBytes { SysExContent(bytes: bytes) }
                if let raw {
                    ForEach(raw) { part in
                        LogLine(entry: part, text: Formatting.log(part, raw: true), showsGroup: showsGroup, date: date)
                            .padding(.leading, LogColumns.disclosure)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.leading, LogColumns.padding)
            .padding(.trailing, LogColumns.trailing)
        }
    }

    @ViewBuilder
    private var disclosure: some View {
        if !entry.rawIDs.isEmpty {
            Button(action: toggle) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .rotationEffect(.degrees(raw == nil ? 0 : 90))
                    .frame(width: LogColumns.disclosure, height: LogColumns.rowHeight, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(raw == nil ? "Show the controllers it was sent with" : "Hide the controllers it was sent with")
            .accessibilityLabel("Raw messages of \(Formatting.log(entry).message)")
            .accessibilityValue(raw == nil ? "Hidden" : "Shown")
        }
    }
}

extension LogEntry {

    /// Nil for another message, and when they are no longer kept.
    var sysExBytes: [UInt8]? {
        if case .sysEx(let bytes) = message, !bytes.isEmpty { bytes } else { nil }
    }
}

private struct LogLine: View {

    let entry: LogEntry
    let text: LogText
    let showsGroup: Bool
    let date: (Double) -> Date?

    var body: some View {
        HStack(spacing: LogColumns.spacing) {
            Text(date(entry.time).map { Formatting.time($0) } ?? "")
                .frame(width: LogColumns.time, alignment: .leading)
            Text(entry.message.channel.map { Formatting.channelNumber($0, showsGroup: showsGroup) } ?? "")
                .frame(width: LogColumns.channel, alignment: .leading)
            Text(text.message)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(text.value)
        }
        .font(.system(size: 11, design: .monospaced))
        .lineLimit(1)
        .frame(height: LogColumns.rowHeight)
        .accessibilityElement(children: .combine)
    }
}

private struct SysExContent: View {

    let bytes: [UInt8]

    static let lineHeight = 13.0
    static let margin = 5.0
    private static let shownBytes = 64

    static func lines(_ bytes: [UInt8]) -> [String] { Formatting.hexLines(bytes, limit: shownBytes) }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(Self.lines(bytes).enumerated()), id: \.offset) { _, line in
                    Text(line).frame(height: Self.lineHeight)
                }
            }
            .font(.system(size: 10, design: .monospaced))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(Formatting.hex(bytes), forType: .string)
            }
            .controlSize(.mini)
            .help("Copy all \(bytes.count) bytes as hexadecimal numbers")
            .accessibilityLabel("Copy the SysEx message")
        }
        .padding(.leading, LogColumns.disclosure)
        .padding(.bottom, Self.margin)
    }
}

/// History knows that there was an interruption, not why.
private struct LogGap: View {
    var body: some View {
        HStack(spacing: 8) {
            line
            Text("Interruption").font(.caption).foregroundStyle(.secondary).fixedSize()
            line
        }
        .padding(.horizontal, LogColumns.padding)
        .frame(height: LogColumns.rowHeight)
        .help("Monitoring was stopped, or the port was away")
        .accessibilityElement(children: .combine)
    }

    private var line: some View { Rectangle().fill(Theme.panelEdge.color).frame(height: 1) }
}
