import MidiWatchCore
import SwiftUI

/// Name, clock and transport of a panel, its controls, and what there is to warn of.
struct PanelHeader: View {

    @Environment(MonitorModel.self) private var model
    let panel: PanelModel

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Group {
                    Text(panel.name)
                        .font(.title2.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(-1)
                        .help(panel.name)
                        .accessibilityAddTraits(.isHeader)
                    ClockView(panel: panel)
                    TransportView(panel: panel)
                }
                .opacity(panel.isOnline ? 1 : Theme.dimmedOpacity)
                Spacer(minLength: 0)
                controls($model.settings[panel.id])
            }
            PanelStatusView(panel: panel)
        }
    }

    private func controls(_ settings: Binding<PortSettings>) -> some View {
        HStack(spacing: 4) {
            FilterButton(portName: panel.name, enabledKinds: settings.enabledKinds)
                .frame(minWidth: 20, minHeight: 20)
            IconButton(
                title: "Log of \(panel.name)", systemImage: "list.bullet.rectangle",
                help: panel.settings.isLogOpen ? "Hide the message log" : "Show the message log",
                isOn: panel.settings.isLogOpen
            ) { settings.wrappedValue.isLogOpen.toggle() }
            IconButton(
                title: "Mute \(panel.name)", systemImage: panel.settings.isMuted ? "speaker.slash.fill" : "speaker.slash",
                help: panel.settings.isMuted ? "Show what is received again" : "Freeze the panel; messages are still received",
                isOn: panel.settings.isMuted
            ) { settings.wrappedValue.isMuted.toggle() }
            IconButton(
                title: "Hide \(panel.name)", systemImage: "eye.slash", help: "Hide the panel; messages are still received"
            ) { settings.wrappedValue.isHidden = true }
        }
        .fixedSize()
    }
}

/// The clock lamp and the tempo.
struct ClockView: View {

    let panel: PanelModel

    var body: some View {
        if panel.hasClock {
            HStack(spacing: 6) {
                Color.clear.frame(width: 10, height: 10)
                    .overlay { ClockLamp(panel: panel) }
                Text(Formatting.bpm(888.8))
                    .stablePlace { ClockTempo(panel: panel) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Clock")
            .accessibilityValue(panel.clock?.spoken ?? "")
        }
    }
}

extension View {
    /// Shows `content`, which changes often, in the place of this view, whose size does not. Nothing is
    /// laid out anew then: a change of a size goes up to the canvas, and all panels are measured.
    func stablePlace(alignment: Alignment = .leading, @ViewBuilder _ content: () -> some View) -> some View {
        monospacedDigit()
            .fixedSize()
            .hidden()
            .overlay(alignment: alignment, content: content)
    }
}

private struct ClockLamp: View {

    let panel: PanelModel

    var body: some View {
        if let clock = panel.clock {
            Circle()
                .fill(clock.isRunning ? Theme.accent.color : Theme.lampOff.color)
                .opacity(clock.isRunning && !clock.isOnBeat ? 0.4 : 1)
                .shadow(color: clock.isOnBeat ? Theme.accent.color : .clear, radius: 5)
        }
    }
}

private struct ClockTempo: View {

    let panel: PanelModel

    var body: some View {
        if let clock = panel.clock {
            Text(Formatting.bpm(clock.bpm))
                .monospacedDigit()
                .foregroundStyle(clock.bpm == nil ? .secondary : .primary)
                .fixedSize()
        }
    }
}

extension ClockDisplay {
    /// Without the beat, which is too fast to be spoken.
    var spoken: String {
        guard isRunning else { return "Not running" }
        return bpm == nil ? "Running" : "Running, \(Formatting.bpm(bpm))"
    }
}

/// Play or Stop, the one that is lit, and the song position.
struct TransportView: View {

    let panel: PanelModel

    var body: some View {
        if panel.hasTransport {
            HStack(spacing: 5) {
                TransportSymbols(panel: panel)
                if panel.hasPosition {
                    Text(Formatting.position(SongPosition(bar: 888, beat: 8)))
                        .stablePlace { TransportPosition(panel: panel) }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Transport")
            .accessibilityValue(panel.transport?.spoken ?? "")
        }
    }
}

private struct TransportSymbols: View {

    let panel: PanelModel

    var body: some View {
        let transport = panel.transport
        HStack(spacing: 5) {
            symbol("play.fill", isLit: transport?.state == .playing, isFlashing: transport?.isContinueFlash == true)
            symbol("stop.fill", isLit: transport?.state == .stopped)
        }
    }

    private func symbol(_ name: String, isLit: Bool, isFlashing: Bool = false) -> some View {
        Image(systemName: name)
            .foregroundStyle(isFlashing ? .white : isLit ? Theme.accent.color : Theme.lampOff.color)
            .shadow(color: isFlashing ? Theme.accent.color : .clear, radius: 5)
    }
}

private struct TransportPosition: View {

    let panel: PanelModel

    var body: some View {
        if let position = panel.transport?.position {
            Text(Formatting.position(position))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .fixedSize()
        }
    }
}

extension TransportDisplay {
    var spoken: String {
        let state = switch state {
        case .none: "Unknown"
        case .playing: "Playing"
        case .stopped: "Stopped"
        }
        return position.map { "\(state), bar \($0.bar), beat \($0.beat)" } ?? state
    }
}

/// What there is to say of a panel besides its data; nothing when all is well.
struct PanelStatusView: View {

    let panel: PanelModel
    /// For a strip, where there is little room.
    var isCompact = false

    var body: some View {
        if panel.hasStatus {
            HStack(spacing: 10) {
                if !panel.isOnline {
                    Text("Offline").foregroundStyle(.secondary)
                }
                if panel.settings.isMuted {
                    MutedLabel(isCompact: isCompact)
                }
                if panel.linkFailed {
                    Label("Not connected", systemImage: "exclamationmark.triangle.fill")
                        .labelStyle(StatusLabelStyle(isCompact: isCompact))
                        .foregroundStyle(.yellow)
                        .help("The port could not be connected, so its messages do not arrive. MidiWatch keeps trying.")
                }
                if panel.lost > 0 {
                    Text(isCompact ? "\(panel.lost) lost" : Formatting.lost(panel.lost))
                        .monospacedDigit()
                        .foregroundStyle(.orange)
                        .help("Messages lost since the last reset, because they came faster than they could be taken in")
                }
            }
            .font(.callout)
            .lineLimit(1)
            .fixedSize()
        }
    }
}

extension PanelModel {
    var hasStatus: Bool { !isOnline || settings.isMuted || linkFailed || lost > 0 }

    /// What its strip shows, in words.
    var spokenStatus: String {
        let status = [settings.isMuted ? "Muted" : nil, linkFailed ? "Not connected" : nil, lost > 0 ? Formatting.lost(lost) : nil]
        return ([lampValue] + status.compactMap(\.self)).joined(separator: ", ")
    }
}

struct MutedLabel: View {

    var isCompact = false

    var body: some View {
        Label("Muted", systemImage: "speaker.slash.fill")
            .labelStyle(StatusLabelStyle(isCompact: isCompact))
            .foregroundStyle(.secondary)
            .fixedSize()
    }
}

private struct StatusLabelStyle: LabelStyle {

    let isCompact: Bool

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            if !isCompact { configuration.title }
        }
    }
}
