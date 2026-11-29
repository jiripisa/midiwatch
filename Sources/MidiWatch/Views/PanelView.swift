import MidiWatchCore
import SwiftUI

/// The box of a panel on the canvas.
struct PanelContainer<Content: View>: View {

    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(Theme.panel.color, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.panelEdge.color))
    }
}

/// The content of a panel. It has the width of its column and the height it needs; the model is in
/// the environment.
struct PanelView: View {

    @Environment(MonitorModel.self) private var model
    let panel: PanelModel

    // A placeholder, until the sections are there.
    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(panel.name)
                    .font(.title2.weight(.semibold))
                    .lineLimit(1)
                LampView(isLit: panel.isActive)
                if let bpm = panel.clock?.bpm {
                    Text("\(bpm, format: .number.precision(.fractionLength(1))) BPM")
                        .monospacedDigit()
                }
                Spacer(minLength: 0)
                FilterButton(portName: panel.name, enabledKinds: $model.settings[panel.id].enabledKinds)
                Button("Hide \(panel.name)", systemImage: "eye.slash") { model.settings[panel.id].isHidden = true }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .help("Hide the panel")
            }
            ForEach(panel.sections) { section in
                Text(section.id.title)
                    .foregroundStyle(.secondary)
            }
        }
        .opacity(panel.isOnline ? 1 : 0.5)
    }
}

private extension SectionID {
    var title: String {
        switch self {
        case .all: "All"
        case .channel(let key): "Channel \(key.channel + 1)"
        }
    }
}
