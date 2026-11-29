import MidiWatchCore
import MidiWatchLayout
import SwiftUI

/// The keyboard of a section, and its roll when that is open.
struct RollSection: View {

    @Environment(MonitorModel.self) private var model
    let panel: PanelModel
    let section: SectionModel

    static let rollHeight = 220.0
    static let keyLength = 72.0
    private static let sidewaysHeight = 260.0

    var body: some View {
        let isOpen = section.settings.rollOpen
        VStack(alignment: .leading, spacing: 4) {
            RollView { [model, panel, section] in model.rollInputs(section, of: panel) }
                .accessibilityLabel(isOpen ? "Keyboard and piano roll" : "Keyboard")
                .overlay { if section.scrollLimit > 0, isOpen { RollDrag(section: section) } }
                .frame(height: height)
                .clipShape(.rect(cornerRadius: 6))
            if isOpen {
                ScrollBackSlider(section: section)
            }
        }
    }

    private var height: Double {
        let settings = section.settings
        guard settings.rollOpen else { return Self.keyLength + RollFrames.glowMargin }
        return settings.view == .rising ? Self.rollHeight + Self.keyLength + RollFrames.glowMargin : Self.sidewaysHeight
    }
}

/// Drags the roll of a stopped or muted section along its time.
private struct RollDrag: View {

    let section: SectionModel
    @State private var start: Double?

    var body: some View {
        GeometryReader { geometry in
            Color.clear
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { drag in
                            let from = start ?? section.scrollBack
                            start = from
                            let settings = section.settings
                            let frames = RollFrames(
                                size: geometry.size, orientation: settings.view, isRollOpen: true, keyLength: RollSection.keyLength
                            )
                            let isRising = settings.view == .rising
                            section.scroll(to: ScrollBack.dragged(
                                from: from, by: isRising ? drag.translation.height : drag.translation.width,
                                extent: (isRising ? frames.roll?.height : frames.roll?.width) ?? 0, window: settings.window
                            ))
                        }
                        .onEnded { _ in start = nil }
                )
        }
        .accessibilityHidden(true)
    }
}

/// Under a roll; it keeps its place while the roll is live, so that nothing moves with Stop.
private struct ScrollBackSlider: View {

    let section: SectionModel

    var body: some View {
        let limit = section.scrollLimit
        HStack(spacing: 8) {
            // The newest is at the right, as in the left-to-right view.
            Slider(value: position, in: -max(limit, 1)...0) { Text("Scroll back") }
                .labelsHidden()
                .accessibilityValue(value)
            Text(value)
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 130, alignment: .trailing)
                .lineLimit(1)
        }
        .controlSize(.small)
        .frame(height: 18)
        .opacity(limit > 0 ? 1 : 0)
        .disabled(limit == 0)
        .accessibilityHidden(limit == 0)
        .help("Scroll the roll back")
    }

    private var value: String { section.scrollBack > 0 ? Formatting.secondsBack(section.scrollBack) : "At the end" }

    private var position: Binding<Double> {
        Binding { -section.scrollBack } set: { section.scroll(to: -$0) }
    }
}
