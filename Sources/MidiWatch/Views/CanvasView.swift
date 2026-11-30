import MidiWatchCore
import MidiWatchLayout
import SwiftUI

/// The panels, and the strips of the hidden ones below them.
struct CanvasView: View {

    @Environment(MonitorModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            // Keeps the panels out from under the toolbar, where "Follow activity" would scroll them.
            Divider()
            if let file = model.keptSettings { SettingsNotice(file: file) }
            if let empty = model.emptyCanvas {
                EmptyCanvasView(reason: empty)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                PanelGrid()
            }
            if !model.hiddenPanels.isEmpty { HiddenStrips() }
        }
        .background(Theme.background.color, ignoresSafeAreaEdges: .all)
    }
}

/// Says that the settings could not be used, until the user closes it.
private struct SettingsNotice: View {

    @Environment(MonitorModel.self) private var model
    let file: URL

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("MidiWatch started with default settings, as it could not use the saved ones: they are damaged or of a newer version.")
                Text(verbatim: "They are kept in \((file.path as NSString).abbreviatingWithTildeInPath)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            IconButton(title: "Close", systemImage: "xmark", help: "Close this message", action: model.dismissSettingsNotice)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.panel.color)
        .overlay(alignment: .bottom) { Divider() }
    }
}

private struct EmptyCanvasView: View {

    @Environment(MonitorModel.self) private var model
    let reason: EmptyCanvas

    var body: some View {
        ContentUnavailableView {
            Label(reason == .allHidden ? "All panels are hidden" : "Nothing received yet", systemImage: "pianokeys")
        } description: {
            switch reason {
            case .nothingSelected: Text("Select ports to monitor in the Ports list\(model.isRunning ? "." : ", then press Start.")")
            case .stopped: Text("Press Start to monitor the selected ports.")
            case .waiting: Text("A port's panel appears with its first message.")
            case .allHidden: Text("Click a strip below to show its panel.")
            }
        } actions: {
            if reason == .stopped {
                Button("Start", systemImage: "play.fill", action: model.start)
            }
        }
    }
}

private struct PanelGrid: View {

    @Environment(MonitorModel.self) private var model

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                PanelColumns(grid: CanvasGrid(minimumWidth: 420, spacing: 12)) {
                    ForEach(model.shownPanels) { panel in
                        PanelContainer { PanelView(panel: panel) }
                    }
                }
                .padding(12)
            }
            .onScrollPhaseChange { _, phase in
                model.userScrolling(phase != .idle && phase != .animating)
            }
            .onDisappear(perform: model.canvasDisappeared)
            .onScrollGeometryChange(for: CGFloat.self, of: \.contentOffset.y) { _, _ in
                model.canvasMoved()
            }
            .onChange(of: model.scrollRequest) { _, request in
                guard let request else { return }
                withAnimation(.easeInOut(duration: FollowActivity.animationTime)) {
                    // As little as needed to see all of it.
                    proxy.scrollTo(request.port)
                }
            }
        }
    }
}

/// Lays the panels out in columns; a panel stays the same view when its column changes.
struct PanelColumns: Layout {

    let grid: CanvasGrid

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? grid.minimumWidth
        return CGSize(width: width, height: grid.height(of: frames(width: width, subviews)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(width: bounds.width, subviews)) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private func frames(width: Double, _ subviews: Subviews) -> [CGRect] {
        let column = grid.columnWidth(width: width, count: subviews.count)
        return grid.frames(
            heights: subviews.map { $0.sizeThatFits(ProposedViewSize(width: column, height: nil)).height }, width: width
        )
    }
}

/// The strips of the hidden panels. They stay in sight, so that their lamps can be seen.
private struct HiddenStrips: View {

    @Environment(MonitorModel.self) private var model
    @State private var width = 0.0

    private static let grid = CanvasGrid(minimumWidth: 220, spacing: 8)
    private static let stripHeight = 34.0
    /// More of them scroll.
    private static let maximumRows = 3

    var body: some View {
        ScrollView {
            PanelColumns(grid: Self.grid) {
                ForEach(model.hiddenPanels) { panel in
                    HiddenStrip(panel: panel)
                        .frame(height: Self.stripHeight)
                }
            }
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = Double($0) }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: height)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .overlay(alignment: .top) { Divider() }
    }

    private var height: Double {
        let count = model.hiddenPanels.count, columns = Self.grid.columns(width: width, count: count)
        let rows = Double(min((count + columns - 1) / columns, Self.maximumRows))
        return rows * Self.stripHeight + (rows - 1) * Self.grid.spacing
    }
}

private struct HiddenStrip: View {

    @Environment(MonitorModel.self) private var model
    let panel: PanelModel

    var body: some View {
        Button {
            model.settings[panel.id].isHidden = false
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Group {
                    LampView(isLit: panel.isActive)
                    Text(panel.name)
                        .fontWeight(.semibold)
                        .lineLimit(1)
                }
                .opacity(panel.isOnline ? 1 : Theme.dimmedOpacity)
                Spacer(minLength: 0)
                PanelStatusView(panel: panel, isCompact: true)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.panel.color, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.panelEdge.color))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Show the panel of \(panel.name)")
        .accessibilityLabel("Show \(panel.name)")
        .accessibilityValue(panel.spokenStatus)
    }
}
