import AppKit
import MidiWatchLayout
import QuartzCore

/// The texts of a keyboard with its roll in one frame.
struct RollLabelSet: Equatable {

    let octaves: [RollLabel]
    let beats: [RollLabel]

    init(_ inputs: RollInputs, size: CGSize) {
        let frames = inputs.frames(size: size)
        let keyboard = KeyboardLayout(range: inputs.keyRange, size: frames.keys.size, orientation: inputs.orientation)
        octaves = RollLabels.octaves(keyboard, in: frames.keys)
        guard let roll = frames.roll, inputs.grid != nil else {
            beats = []
            return
        }
        let layout = RollLayout(range: inputs.keyRange, size: roll.size, orientation: inputs.orientation, window: inputs.window)
        let lines = BeatGrid.lines(clock: inputs.grid, window: layout.window, now: inputs.shownNow)
        beats = RollLabels.beats(lines, layout, now: inputs.shownNow, in: roll)
    }
}

/// Shows the texts over what Metal draws. A text that moves is not drawn again, and it is moved by the
/// roll's own frames, so there are none while the roll does not draw.
@MainActor
final class RollLabelLayers {

    /// Lies over the roll.
    let layer = CALayer()
    private var octaves: [CATextLayer] = []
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
        show(labels.octaves, in: &octaves, weight: .semibold, Theme.blackKey, opacity: 0.7 * max(dim, 0.6))
        show(labels.beats, in: &beats, weight: .regular, Theme.gridLine, opacity: dim)
        CATransaction.commit()
        shown = labels
        shownDim = dim
    }

    private func show(_ labels: [RollLabel], in layers: inout [CATextLayer], weight: NSFont.Weight, _ color: ThemeColor, opacity: Double) {
        while layers.count < labels.count {
            let text = CATextLayer()
            text.font = NSFont.systemFont(ofSize: 10, weight: weight)
            text.fontSize = 10
            text.alignmentMode = .center
            text.foregroundColor = NSColor(color.color).cgColor
            text.bounds.size = Self.size
            // Drawing the text comes later, out of the transaction, and would fade from one to the other.
            text.actions = Self.noActions
            layer.addSublayer(text)
            layers.append(text)
        }
        for (index, text) in layers.enumerated() {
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
