import MidiWatchCore
import MidiWatchLayout
import SwiftUI

/// The knobs of a section.
struct KnobsView: View {

    let panel: PanelModel
    let section: SectionModel

    var body: some View {
        let names = panel.settings
        if !section.knobs.isEmpty {
            KnobGrid(grid: CanvasGrid(minimumWidth: 92, spacing: 6)) {
                ForEach(section.knobs, id: \.key) { knob in
                    KnobCell(
                        port: panel.id, section: section.id, knob: knob.key, value: knob.value, userName: names[knob.key],
                        isLastMoved: knob.key == section.lastMovedKnob, showsChannel: section.id == .all,
                        showsGroup: panel.showsGroups
                    )
                    .equatable()
                }
            }
        }
    }
}

/// Cells of one width and height, in rows.
private struct KnobGrid: Layout {

    let grid: CanvasGrid

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? grid.minimumWidth
        let rows = (subviews.count + columns(width) - 1) / columns(width)
        let height = cellHeight(width, subviews)
        return CGSize(width: width, height: max(0, Double(rows) * (height + grid.spacing) - grid.spacing))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let cell = CGSize(width: cellWidth(bounds.width), height: cellHeight(bounds.width, subviews))
        for (index, subview) in subviews.enumerated() {
            let (row, column) = index.quotientAndRemainder(dividingBy: columns(bounds.width))
            subview.place(
                at: CGPoint(
                    x: bounds.minX + Double(column) * (cell.width + grid.spacing),
                    y: bounds.minY + Double(row) * (cell.height + grid.spacing)
                ),
                proposal: ProposedViewSize(cell)
            )
        }
    }

    // As many as fit, however few knobs there are, so that a new one does not change the others' size.
    private func columns(_ width: Double) -> Int { grid.columns(width: width, count: .max) }
    private func cellWidth(_ width: Double) -> Double { grid.columnWidth(width: width, count: .max) }

    /// All knobs are equally high.
    private func cellHeight(_ width: Double, _ subviews: Subviews) -> Double {
        Double(subviews.first?.sizeThatFits(ProposedViewSize(width: cellWidth(width), height: nil)).height ?? 0)
    }
}

/// One knob. Equal ones are not drawn again when another one moves.
private struct KnobCell: View, Equatable {

    let port: PortID
    let section: SectionID
    let knob: KnobKey
    let value: ControlValue
    let userName: String?
    let isLastMoved: Bool
    let showsChannel: Bool
    let showsGroup: Bool

    private static let nameHeight = 16.0

    var body: some View {
        VStack(spacing: 2) {
            VStack(spacing: 2) {
                // What turns is over a place of a fixed size, see `stablePlace`.
                Color.clear.frame(width: 62, height: 62)
                    .overlay { KnobDial(fraction: value.normalized, color: Theme.channel(knob.channel).color) }
                if showsChannel {
                    Text(channel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.channel(knob.channel).color)
                }
                Text(Formatting.control(knob.control))
                    .font(.callout.weight(.semibold))
                Text("0")
                    .font(.title2.weight(.bold))
                    .hidden()
                    .frame(maxWidth: .infinity)
                    .overlay {
                        Text(Formatting.value(value))
                            .font(.title2.weight(.bold))
                            .monospacedDigit()
                    }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .accessibilityElement()
            .accessibilityLabel(spokenLabel)
            .accessibilityValue(Formatting.value(value))
            KnobName(port: port, section: section, knob: knob, name: name)
                .frame(height: Self.nameHeight)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .overlay {
            if isLastMoved {
                RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.accent.color, lineWidth: 2)
            }
        }
    }

    private var name: String? { userName ?? Formatting.standardName(knob.control) }

    private var channel: String { Formatting.channelShort(knob.channel, showsGroup: showsGroup) }

    private var spokenLabel: String {
        let channel = showsChannel ? Formatting.section(.channel(knob.channel), showsGroup: showsGroup) : nil
        return [Formatting.control(knob.control), name, channel, isLastMoved ? "last moved" : nil]
            .compactMap(\.self).joined(separator: ", ")
    }
}

/// The name of a knob; a click edits it.
private struct KnobName: View {

    @Environment(MonitorModel.self) private var model
    let port: PortID
    let section: SectionID
    let knob: KnobKey
    let name: String?

    var body: some View {
        if isEditing {
            RenameField(
                title: "Name", text: text, commit: { model.commitKnobRename(knob, in: section, on: port) },
                cancel: { model.cancelKnobRename() }
            )
            .textFieldStyle(.plain)
            .multilineTextAlignment(.center)
            .font(.caption)
            .background(Theme.background.color, in: .rect(cornerRadius: 3))
        } else {
            Button {
                model.beginRename(knob, in: section, on: port)
            } label: {
                Text(name ?? "Add name")
                    .font(.caption)
                    .foregroundStyle(name == nil ? .tertiary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(name.map { "\($0)\nClick to rename" } ?? "Click to give it a name")
            .accessibilityLabel("Name of \(Formatting.control(knob.control))")
            .accessibilityValue(name ?? "None")
        }
    }

    private var isEditing: Bool {
        guard let renaming = model.knobRenaming else { return false }
        return renaming.port == port && renaming.section == section && renaming.knob == knob
    }

    private var text: Binding<String> {
        Binding {
            model.knobRenaming?.text ?? ""
        } set: {
            // The field may still report its text when the rename is over.
            if isEditing { model.knobRenaming?.text = $0 }
        }
    }
}

/// The dial of a knob: an arc and a pointer.
struct KnobDial: View {

    /// 0...1.
    let fraction: Double
    let color: Color

    var body: some View {
        let angle = KnobLayout.angle(fraction)
        ZStack {
            KnobArc(end: KnobLayout.angle(1)).stroke(Theme.lampOff.color, style: style)
            KnobArc(end: angle).stroke(color, style: style)
            Capsule()
                .fill(.white)
                .frame(width: 3, height: 14)
                .offset(y: -14)
                .rotationEffect(.degrees(angle))
        }
        .padding(4)
    }

    private var style: StrokeStyle { StrokeStyle(lineWidth: 7, lineCap: .round) }
}

/// From the lowest value clockwise to `end`, in degrees from 12 o'clock.
private struct KnobArc: Shape {

    let end: Double

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.addArc(
                center: CGPoint(x: rect.midX, y: rect.midY), radius: min(rect.width, rect.height) / 2,
                startAngle: .degrees(KnobLayout.angle(0) - 90), endAngle: .degrees(end - 90), clockwise: false
            )
        }
    }
}
