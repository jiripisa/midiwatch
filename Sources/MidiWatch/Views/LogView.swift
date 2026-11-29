import MidiWatchCore
import SwiftUI

/// The message log of a panel, newest at the bottom.
struct LogView: View {

    @Environment(MonitorModel.self) private var model
    let panel: PanelModel
    @State private var log: LogModel?

    static let height = 180.0

    var body: some View {
        VStack(spacing: 0) {
            LogHeader()
            Divider()
            Group {
                // With its first page at once, so that it begins at its end.
                if let log { LogList(panel: panel, log: log) }
            }
            .frame(maxWidth: .infinity)
            .frame(height: Self.height)
        }
        .background(Theme.background.color.opacity(0.6), in: .rect(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.panelEdge.color))
        .clipShape(.rect(cornerRadius: 7))
        .opacity(panel.settings.isMuted || !panel.isOnline ? 0.6 : 1)
        .onChange(of: panel.logVersion, initial: true) {
            let log = log ?? LogModel(panel, model)
            log.versionChanged()
            self.log = log
        }
    }
}

private struct LogList: View {

    @Environment(MonitorModel.self) private var model
    let panel: PanelModel
    let log: LogModel

    var body: some View {
        LogTable(
            rows: log.pager.rows, expanded: log.expanded, isFollowing: log.pager.isFollowing, showsGroup: panel.showsGroups,
            log: log, date: { [model] in model.date(of: $0) }
        )
        .accessibilityLabel("Message log of \(panel.name)")
        .overlay(alignment: .bottomTrailing) {
            if !log.pager.isFollowing {
                Button("Newest", systemImage: "arrow.down", action: log.follow)
                    .controlSize(.small)
                    .padding(6)
                    .help("Go back to the newest messages")
            }
        }
        .overlay {
            if log.pager.rows.isEmpty {
                Text("No messages to show").foregroundStyle(.secondary)
            }
        }
    }
}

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
}

private struct LogHeader: View {
    var body: some View {
        HStack(spacing: LogColumns.spacing) {
            Text("Time")
                .padding(.leading, LogColumns.disclosure)
                .frame(width: LogColumns.time + LogColumns.disclosure, alignment: .leading)
            Text("Ch").frame(width: LogColumns.channel, alignment: .leading)
            Text("Message").frame(maxWidth: .infinity, alignment: .leading)
            Text("Value")
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.leading, LogColumns.padding)
        .padding(.trailing, LogColumns.trailing)
        .padding(.vertical, 4)
        .accessibilityHidden(true)
    }
}
