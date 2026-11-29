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
                if let log { LogList(panel: panel, log: log) }
            }
            .frame(maxWidth: .infinity)
            .frame(height: Self.height)
        }
        .background(Theme.background.color.opacity(0.6), in: .rect(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.panelEdge.color))
        .clipShape(.rect(cornerRadius: 7))
        .opacity(panel.settings.isMuted || !panel.isOnline ? Theme.dimmedOpacity : 1)
        .onAppear {
            if log == nil { log = LogModel(panel, model) }
        }
    }
}

private struct LogList: View {

    let panel: PanelModel
    let log: LogModel

    var body: some View {
        LogTable(log: log, showsGroup: panel.showsGroups)
            .accessibilityLabel("Message log of \(panel.name)")
            .overlay(alignment: .bottomTrailing) {
                if !log.isFollowing {
                    Button("Newest", systemImage: "arrow.down", action: log.follow)
                        .controlSize(.small)
                        .background(Theme.panel.color, in: .capsule)
                        .padding(6)
                        .help("Go back to the newest messages")
                }
            }
            .overlay {
                if log.isEmpty {
                    Text("No messages to show").foregroundStyle(.secondary)
                }
            }
    }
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
