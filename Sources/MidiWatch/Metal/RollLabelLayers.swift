import AppKit
import MidiWatchLayout
import QuartzCore

/// The texts over a roll in one frame.
struct RollLabelSet: Equatable {

    let beats: [RollLabel]

    init(_ inputs: RollInputs, size: CGSize) {
        let frames = inputs.frames(size: size)
        guard let roll = frames.roll, inputs.grid != nil else {
            beats = []
            return
        }
        let layout = RollLayout(keyboard: frames.keyboard, size: roll.size, window: inputs.window, origin: inputs.origin)
        let lines = BeatGrid.lines(clock: inputs.grid, window: layout.window, now: inputs.shownNow)
        beats = RollLabels.beats(lines, layout, now: inputs.shownNow, in: roll, names: RollLabels.octaves(frames))
    }
}

/// Shows the texts over what Metal draws. A text that moves is not drawn again, and it is moved by the
/// roll's own frames, so there are none while the roll does not draw.
@MainActor
final class RollLabelLayers {

    /// Lies over the roll.
    let layer = CALayer()
    private var beats: [CATextLayer] = []
    private var shown: RollLabelSet?
    private var shownDim: Double?

    private static let size = CGSize(width: 28, height: 13)
    private static let noActions: [String: any CAAction] = Dictionary(
        uniqueKeysWithValues: ["contents", "string", "position", "hidden", "opacity", "bounds", "contentsScale"].map { ($0, NSNull()) }
    )

    init() {
        layer.isGeometryFlipped = true
    }

    func show(_ labels: RollLabelSet, dim: Double, size: CGSize, scale: CGFloat) {
        guard labels != shown || dim != shownDim || layer.bounds.size != size || layer.contentsScale != scale else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contentsScale = scale
        layer.frame = CGRect(origin: .zero, size: size)
        show(labels.beats, opacity: dim)
        CATransaction.commit()
        shown = labels
        shownDim = dim
    }

    private func show(_ labels: [RollLabel], opacity: Double) {
        while beats.count < labels.count {
            let text = CATextLayer()
            text.font = NSFont.systemFont(ofSize: 10, weight: .regular)
            text.fontSize = 10
            text.alignmentMode = .center
            text.foregroundColor = NSColor(Theme.gridLine.color).cgColor
            text.bounds.size = Self.size
            // Drawing the text comes later, out of the transaction, and would fade from one to the other.
            text.actions = Self.noActions
            layer.addSublayer(text)
            beats.append(text)
        }
        for (index, text) in beats.enumerated() {
            guard index < labels.count else {
                text.isHidden = true
                continue
            }
            text.isHidden = false
            text.opacity = Float(opacity)
            text.position = labels[index].position
            if text.contentsScale != layer.contentsScale { text.contentsScale = layer.contentsScale }
            // Setting it draws the text.
            if text.string as? String != labels[index].text { text.string = labels[index].text }
        }
    }
}
