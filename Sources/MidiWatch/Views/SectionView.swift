import MidiWatchCore
import SwiftUI

/// A section of a panel that is expanded.
struct SectionView: View {

    @Environment(MonitorModel.self) private var model
    let panel: PanelModel
    let section: SectionModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(panel: panel, section: section)
            if section.id == .all {
                ChannelLegend(panel: panel)
                    .opacity(panel.isOnline ? 1 : Theme.dimmedOpacity)
            }
            if section.hasNotes { RollSection(panel: panel, section: section) }
            Group {
                KnobsView(panel: panel, section: section)
                IndicatorsView(panel: panel, section: section)
            }
            // The roll dims itself.
            .opacity(model.isDimmed(section, of: panel) ? Theme.dimmedOpacity : 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(Formatting.section(section.id, showsGroup: panel.showsGroups)) of \(panel.name)")
    }
}

private struct SectionHeader: View {

    @Environment(MonitorModel.self) private var model
    let panel: PanelModel
    let section: SectionModel

    var body: some View {
        @Bindable var model = model
        let settings = $model.settings[panel.id][section.id]
        // In a narrow column the controls of an open roll have a row of their own.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                name
                Spacer(minLength: 0)
                if section.hasNotes { rollControls(settings) }
                controls(settings)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    name
                    Spacer(minLength: 0)
                    controls(settings)
                }
                if section.hasNotes { rollControls(settings) }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .sectionBox()
    }

    private var title: String { Formatting.section(section.id, showsGroup: panel.showsGroups) }

    private var name: some View {
        HStack(spacing: 8) {
            SectionLamp(section: section)
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if section.settings.isMuted { MutedLabel().font(.callout) }
        }
        .opacity(panel.isOnline ? 1 : Theme.dimmedOpacity)
        .fixedSize()
    }

    private func controls(_ settings: Binding<SectionSettings>) -> some View {
        HStack(spacing: 4) {
            IconButton(
                title: "Mute \(title) of \(panel.name)",
                systemImage: section.settings.isMuted ? "speaker.slash.fill" : "speaker.slash",
                help: section.settings.isMuted ? "Show what is received again" : "Freeze the section; messages are still received",
                isOn: section.settings.isMuted
            ) { settings.wrappedValue.isMuted.toggle() }
            IconButton(
                title: "Hide \(title) of \(panel.name)", systemImage: "eye.slash",
                help: "Hide the section; messages are still received"
            ) { settings.wrappedValue.isHidden = true }
        }
    }

    private func rollControls(_ settings: Binding<SectionSettings>) -> some View {
        let shown = section.settings
        return HStack(spacing: 4) {
            IconButton(
                title: "Piano roll", systemImage: "chart.bar.xaxis",
                help: shown.rollOpen ? "Close the piano roll" : "Open the piano roll", isOn: shown.rollOpen
            ) { settings.wrappedValue.rollOpen.toggle() }
            if shown.rollOpen {
                menu("Direction of the roll", shown.view.shortTitle) {
                    Picker("Direction of the roll", selection: settings.view) {
                        ForEach(RollOrientation.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
                menu("Time window", Formatting.window(shown.window)) {
                    Picker("Time window", selection: settings.window) {
                        ForEach([2.0, 4, 8, 16, 32], id: \.self) { Text(Formatting.window($0)).tag($0) }
                    }
                }
            }
            menu("Key range", shown.range.title) {
                Picker("Key range", selection: settings.range) {
                    ForEach(KeyRange.allCases, id: \.self) { Text($0.longTitle).tag($0) }
                }
            }
        }
        .fixedSize()
    }

    private func menu(_ name: String, _ value: String, @ViewBuilder _ picker: () -> some View) -> some View {
        Menu {
            picker().pickerStyle(.inline).labelsHidden()
        } label: {
            Text(value).font(.callout)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityValue(value)
    }
}

/// A section that is hidden: minimised, with its lamp.
struct SectionStrip: View {

    @Environment(MonitorModel.self) private var model
    let panel: PanelModel
    let section: SectionModel

    var body: some View {
        Button {
            model.settings[panel.id][section.id].isHidden = false
        } label: {
            HStack(spacing: 8) {
                Group {
                    SectionLamp(section: section)
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if section.settings.isMuted { MutedLabel().font(.callout) }
                }
                .opacity(panel.isOnline ? 1 : Theme.dimmedOpacity)
                Spacer(minLength: 0)
                Image(systemName: "eye")
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 20)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .sectionBox()
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Show the section")
        .accessibilityLabel("Show \(title) of \(panel.name)")
        .accessibilityValue(section.spokenStatus(of: panel))
    }

    private var title: String { Formatting.section(section.id, showsGroup: panel.showsGroups) }
}

/// A view of its own, as it changes with each message.
private struct SectionLamp: View {
    let section: SectionModel
    var body: some View {
        Color.clear.frame(width: 9, height: 9)
            .overlay { Lamp(section: section) }
    }

    private struct Lamp: View {
        let section: SectionModel
        var body: some View { LampView(isLit: section.isActive) }
    }
}

/// The colours of the channels in All.
private struct ChannelLegend: View {

    let panel: PanelModel

    var body: some View {
        FlowLayout(spacing: 12) {
            ForEach(panel.channels, id: \.self) { channel in
                HStack(spacing: 5) {
                    Circle()
                        .fill(Theme.channel(channel).color)
                        .frame(width: 9, height: 9)
                    Text(Formatting.channelNumber(channel, showsGroup: panel.showsGroups))
                        .font(.callout)
                        .monospacedDigit()
                }
                .accessibilityElement()
                .accessibilityLabel(Formatting.section(.channel(channel), showsGroup: panel.showsGroups))
            }
        }
        .padding(.horizontal, 10)
    }
}

extension SectionModel {
    /// What its strip shows, in words.
    func spokenStatus(of panel: PanelModel) -> String {
        if settings.isMuted { return panel.isOnline ? "Muted" : "Offline, Muted" }
        return panel.isOnline ? LampView.value(isLit: isActive) : "Offline"
    }
}

extension PanelModel {
    /// Of its channel sections.
    var channels: [ChannelKey] {
        sections.compactMap { if case .channel(let key) = $0.id { key } else { nil } }
    }
}

private extension View {
    /// The box of a section's header, or of its strip.
    func sectionBox() -> some View {
        background(Theme.background.color.opacity(0.6), in: .rect(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.panelEdge.color))
    }
}

private extension RollOrientation {
    var title: String {
        switch self {
        case .rising: "Rising"
        case .leftToRight: "Left to right"
        }
    }

    /// So that the header fits in a narrow column.
    var shortTitle: String {
        switch self {
        case .rising: "Rising"
        case .leftToRight: "L to R"
        }
    }
}

private extension KeyRange {
    var title: String {
        switch self {
        case .automatic: "Auto"
        case .full88: "88"
        case .full128: "128"
        }
    }

    var longTitle: String {
        switch self {
        case .automatic: "Auto (what is played)"
        case .full88: "88 keys"
        case .full128: "All 128 keys"
        }
    }
}
