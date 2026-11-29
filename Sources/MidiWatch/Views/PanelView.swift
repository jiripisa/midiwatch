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
/// the environment. It reads nothing that changes with each message; the views in it do that.
struct PanelView: View {

    @Environment(MonitorModel.self) private var model
    let panel: PanelModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeader(panel: panel)
            ForEach(panel.sections) { section in
                if section.isHidden {
                    SectionStrip(panel: panel, section: section)
                } else {
                    SectionView(panel: panel, section: section)
                }
            }
            if panel.settings.isLogOpen {
                // A log belongs to the panel's data: after a reset there is a new panel.
                LogView(panel: panel)
                    .id(ObjectIdentifier(panel))
            }
        }
        // A panel is read as a whole, also when another one is beside it.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(panel.name)
    }
}
