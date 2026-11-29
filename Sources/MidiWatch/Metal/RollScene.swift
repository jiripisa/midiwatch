import CoreGraphics
import MidiWatchCore
import MidiWatchLayout

/// What a keyboard with its roll shows in one frame; the view asks for it anew each frame.
struct RollInputs: Sendable {
    /// Nil when there is no roll to draw.
    var source: RollSource?
    var keys: [SoundingKey] = []
    var isRollOpen = false
    var orientation = RollOrientation.rising
    /// The seconds the roll spans.
    var window = 8.0
    var keyRange = KeyboardLayout.defaultAutoRange
    /// How long the white keys are while the roll is open; without it they fill the view.
    var keyLength = 72.0
    /// The clock the grid follows; nil for seconds.
    var grid: ClockTracker?
    var now = 0.0
    /// How many seconds before `now` the roll ends.
    var scrollBack = 0.0
    /// The light left, 1 for all. See `Theme.dimmed`.
    var dim = 1.0
    /// Whether time moves: monitoring runs and the section is not muted.
    var isLive = true

    /// The time the roll shows as now.
    var shownNow: Double { now - max(scrollBack, 0) }

    func frames(size: CGSize) -> RollFrames {
        RollFrames(size: size, orientation: orientation, isRollOpen: isRollOpen, keyLength: keyLength)
    }
}

/// One rounded rectangle with a glow, as the shader reads it. In points, origin top left.
struct RectInstance: Equatable, Sendable {
    let origin: SIMD2<Float>
    let size: SIMD2<Float>
    /// Linear, premultiplied.
    let color: SIMD4<Float>
    /// Corner radius, glow radius, glow strength; the last is not used.
    let parameters: SIMD4<Float>

    init(_ rect: CGRect, radius: CGFloat = 0, color: SIMD4<Float>, glowRadius: Double = 0, glowStrength: Double = 0) {
        origin = SIMD2(Float(rect.minX), Float(rect.minY))
        size = SIMD2(Float(rect.width), Float(rect.height))
        self.color = color
        parameters = SIMD4(Float(radius), Float(glowRadius), Float(glowStrength), 0)
    }

    var rect: CGRect {
        CGRect(x: Double(origin.x), y: Double(origin.y), width: Double(size.x), height: Double(size.y))
    }
}

/// All that is drawn in one frame, in layers from the back to the front.
struct RollScene: Equatable, Sendable {
    /// In points.
    var size: CGSize
    /// Pixels per point.
    var scale: CGFloat
    var background = Theme.background.linear
    /// The light left of everything but the background.
    var dim: Float = 1

    var gridLines: [RectInstance] = []
    var trails: [RectInstance] = []
    var whiteKeys: [RectInstance] = []
    /// Below the black keys, which cover a part of them.
    var litWhiteKeys: [RectInstance] = []
    var blackKeys: [RectInstance] = []
    var litBlackKeys: [RectInstance] = []

    var layers: [[RectInstance]] { [gridLines, trails, whiteKeys, litWhiteKeys, blackKeys, litBlackKeys] }

    /// One draw call: a part of what `layers[layer]` shows.
    struct Pass: Equatable, Sendable {
        enum Part: Float, Sendable {
            case shape = 0
            case glow = 1
        }

        let layer: Int
        let part: Part
    }

    /// In drawing order. All glow lies below all shapes but the grid, so that it changes none of their colours.
    static let passes = [
        Pass(layer: 0, part: .shape),
        Pass(layer: 1, part: .glow), Pass(layer: 3, part: .glow), Pass(layer: 5, part: .glow),
        Pass(layer: 1, part: .shape),
        Pass(layer: 2, part: .shape), Pass(layer: 3, part: .shape),
        Pass(layer: 4, part: .shape), Pass(layer: 5, part: .shape),
    ]

    init(size: CGSize, scale: CGFloat) {
        self.size = size
        self.scale = scale
    }
}

// MARK: - Building

extension RollScene {

    private static let whiteKeyRadius: CGFloat = 3
    private static let blackKeyRadius: CGFloat = 2
    private static let trailRadius: CGFloat = 2
    /// Between two white keys.
    private static let keyGap: CGFloat = 1
    /// Beside a trail in its lane.
    private static let trailMargin: CGFloat = 1
    /// Around the light of a black key, so that it stands out from lit white keys beside it.
    private static let blackKeyRim: CGFloat = 1
    private static let lineWidth: CGFloat = 1
    private static let lineOpacity: Float = 0.25

    /// The scene with the spans of the source.
    init(_ inputs: RollInputs, size: CGSize, scale: CGFloat) {
        let now = inputs.shownNow
        let window = RollLayout.clamped(inputs.window)
        let spans = inputs.isRollOpen ? inputs.source?.spans(in: now - window ... now) : nil
        self.init(inputs, spans: spans ?? [], size: size, scale: scale)
    }

    init(_ inputs: RollInputs, spans: [NoteSpan], size: CGSize, scale: CGFloat) {
        self.init(size: size, scale: scale)
        dim = Float(min(max(inputs.dim, 0), 1))
        guard size.width > 0, size.height > 0 else { return }
        let frames = inputs.frames(size: size)
        if let roll = frames.roll { addRoll(inputs, spans, in: roll) }
        addKeys(inputs, in: frames.keys)
    }

    private mutating func addRoll(_ inputs: RollInputs, _ spans: [NoteSpan], in frame: CGRect) {
        guard frame.width > 0, frame.height > 0 else { return }
        let now = inputs.shownNow
        let layout = RollLayout(range: inputs.keyRange, size: frame.size, orientation: inputs.orientation, window: inputs.window)
        gridLines = BeatGrid.lines(clock: inputs.grid, window: layout.window, now: now).map { line in
            let offset = layout.offset(of: line.time, now: now) - Self.lineWidth / 2
            let rect = switch inputs.orientation {
            case .rising: CGRect(x: 0, y: offset, width: frame.width, height: Self.lineWidth)
            case .leftToRight: CGRect(x: offset, y: 0, width: Self.lineWidth, height: frame.height)
            }
            return RectInstance(
                rect.offsetBy(dx: frame.minX, dy: frame.minY),
                color: Theme.gridLine.linear * (Float(line.strength) * Self.lineOpacity)
            )
        }
        trails = layout.trails(spans: spans, now: now).map { trail in
            let isRising = inputs.orientation == .rising
            let margin = min(Self.trailMargin, (isRising ? trail.rect.width : trail.rect.height) / 10)
            let rect = trail.rect.insetBy(dx: isRising ? margin : 0, dy: isRising ? 0 : margin)
            var color = Theme.channel(trail.channel).linear * Float(trail.brightness)
            color.w = 1
            return RectInstance(
                rect.offsetBy(dx: frame.minX, dy: frame.minY), radius: Self.trailRadius, color: color,
                glowRadius: 3 + 9 * trail.brightness, glowStrength: 0.6 * trail.brightness
            )
        }
    }

    private mutating func addKeys(_ inputs: RollInputs, in frame: CGRect) {
        guard frame.width > 0, frame.height > 0 else { return }
        let keyboard = KeyboardLayout(range: inputs.keyRange, size: frame.size, orientation: inputs.orientation)
        let sounding = Dictionary(grouping: inputs.keys, by: \.note)
        for note in keyboard.noteRange {
            let isBlack = keyboard.isBlack(note)
            let rect = keyRect(keyboard.rect(for: note), isBlack, inputs.orientation, in: frame)
            let radius = isBlack ? Self.blackKeyRadius : Self.whiteKeyRadius
            let color = (isBlack ? Theme.blackKey : Theme.whiteKey).linear
            let key = RectInstance(rect, radius: radius, color: color)
            let rim = isBlack ? min(Self.blackKeyRim, rect.width / 6, rect.height / 6) : 0
            let lit = litKeys(
                sounding[note] ?? [], note, keyboard, rect.insetBy(dx: rim, dy: rim), radius - rim, color, in: frame
            )
            if isBlack {
                blackKeys.append(key)
                litBlackKeys += lit
            } else {
                whiteKeys.append(key)
                litWhiteKeys += lit
            }
        }
    }

    /// `rect`, the part of the key that is lit, or a stripe of it for each channel.
    private func litKeys(
        _ keys: [SoundingKey], _ note: UInt8, _ keyboard: KeyboardLayout, _ rect: CGRect, _ radius: CGFloat,
        _ color: SIMD4<Float>, in frame: CGRect
    ) -> [RectInstance] {
        guard !keys.isEmpty else { return [] }
        let brightness = Dictionary(keys.map { ($0.channel, $0.brightness) }, uniquingKeysWith: max)
        let stripes = keyboard.stripes(for: note, channels: keys.map(\.channel))
        return stripes.map { stripe in
            // A key that sounds never looks as if it did not, like the trails.
            let brightness = min(max(brightness[stripe.channel] ?? 0, RollLayout.brightnessFloor), 1)
            return RectInstance(
                stripes.count == 1 ? rect : snapped(stripe.rect, in: frame).intersection(rect),
                radius: stripes.count == 1 ? radius : 0,
                color: color + (Theme.channel(stripe.channel).linear - color) * Float(brightness),
                glowRadius: Double(RollFrames.glowMargin) * brightness, glowStrength: 0.6 * brightness
            )
        }
    }

    private func keyRect(_ rect: CGRect, _ isBlack: Bool, _ orientation: RollOrientation, in frame: CGRect) -> CGRect {
        var rect = snapped(rect, in: frame)
        guard !isBlack else { return rect }
        // Narrow keys have narrow gaps.
        if orientation == .rising {
            rect.size.width -= min(Self.keyGap, rect.width / 4)
        } else {
            rect.size.height -= min(Self.keyGap, rect.height / 4)
        }
        return rect
    }

    /// Moved to its place, with its edges on whole pixels, so that all gaps look the same.
    private func snapped(_ rect: CGRect, in frame: CGRect) -> CGRect {
        func snap(_ edge: CGFloat) -> CGFloat { (edge * scale).rounded() / scale }
        let x = snap(rect.minX + frame.minX), y = snap(rect.minY + frame.minY)
        return CGRect(x: x, y: y, width: snap(rect.maxX + frame.minX) - x, height: snap(rect.maxY + frame.minY) - y)
    }
}
