import MidiWatchCore
import MidiWatchLayout
import SwiftUI

/// The keyboard of a section, and its roll when that is open.
struct RollSection: View {

    @Environment(MonitorModel.self) private var model
    let panel: PanelModel
    let section: SectionModel

    var body: some View {
        let isOpen = section.settings.rollOpen
        VStack(alignment: .leading, spacing: 4) {
            RollHeight(orientation: section.settings.view, isRollOpen: isOpen, range: section.range) {
                RollView { [model, panel, section] in model.rollInputs(section, of: panel) }
                    .accessibilityLabel(isOpen ? "Keyboard and piano roll" : "Keyboard")
                    .overlay { if section.scrollLimit > 0, isOpen { RollDrag(section: section) } }
                    .clipShape(shape)
            }
            if isOpen {
                ScrollBackSlider(section: section)
            }
        }
    }

    /// The corners of a keyboard are not round.
    private var shape: UnevenRoundedRectangle {
        let isOpen = section.settings.rollOpen, isSideways = isOpen && section.settings.view == .leftToRight
        return UnevenRoundedRectangle(
            topLeadingRadius: isOpen && !isSideways ? 6 : 0, bottomLeadingRadius: isSideways ? 0 : 6,
            bottomTrailingRadius: 6, topTrailingRadius: isOpen ? 6 : 0
        )
    }
}

/// Gives the keyboard, with its roll, all of the width, and the height that follows from it.
private struct RollHeight: Layout {

    let orientation: RollOrientation
    let isRollOpen: Bool
    let range: RollRange

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 400, height: 0)).width
        return CGSize(width: width, height: RollFrames.height(width: width, orientation: orientation, isRollOpen: isRollOpen, range: range))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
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
                                size: geometry.size, orientation: settings.view, isRollOpen: true, range: section.range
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
