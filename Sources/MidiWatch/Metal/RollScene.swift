import CoreGraphics
import MidiWatchCore
import MidiWatchLayout

/// What a keyboard with its roll shows in one frame; the view asks for it anew each frame.
struct RollInputs: Sendable {
    /// Nil when there is no roll to draw.
    var source: RollSource?
    /// The keys that are lit. They belong to `now`, so the caller empties them while `scrollBack` is over 0.
    var keys: [SoundingKey] = []
    var isRollOpen = false
    var orientation = RollOrientation.rising
    /// The seconds the roll spans.
    var window = 8.0
    var range = RollRange.automatic(PlayedOctaves())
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
        RollFrames(size: size, orientation: orientation, isRollOpen: isRollOpen, range: range)
    }
}

/// One rounded rectangle with a glow, as the shader reads it. In points, origin top left.
struct RectInstance: Equatable, Sendable {
    let origin: SIMD2<Float>
    let size: SIMD2<Float>
    /// Linear, premultiplied.
    let color: SIMD4<Float>
    /// Corner radius, glow radius, glow strength, and which corners are round; of a name its index in the last.
    let parameters: SIMD4<Float>

    struct Corners: OptionSet {
        let rawValue: Int
        static let topLeft = Corners(rawValue: 1), topRight = Corners(rawValue: 2)
        static let bottomLeft = Corners(rawValue: 4), bottomRight = Corners(rawValue: 8)
        static let all: Corners = [.topLeft, .topRight, .bottomLeft, .bottomRight]
    }

    init(
        _ rect: CGRect, radius: CGFloat = 0, corners: Corners = .all, color: SIMD4<Float>, glowRadius: Double = 0, glowStrength: Double = 0
    ) {
        origin = SIMD2(Float(rect.minX), Float(rect.minY))
        size = SIMD2(Float(rect.width), Float(rect.height))
        self.color = color
        parameters = SIMD4(Float(radius), Float(glowRadius), Float(glowStrength), Float(corners.rawValue))
    }

    /// Nil for a rectangle that is empty, null or not finite.
    init?(
        drawable rect: CGRect, radius: CGFloat = 0, corners: Corners = .all, color: SIMD4<Float>, glowRadius: Double = 0,
        glowStrength: Double = 0
    ) {
        self.init(rect, radius: radius, corners: corners, color: color, glowRadius: glowRadius, glowStrength: glowStrength)
        // As the shader gets it.
        guard size.x > 0, size.y > 0, (origin.x + size.x).isFinite, (origin.y + size.y).isFinite else { return nil }
    }

    /// The name of `OctaveName.texts[name]`.
    init(_ rect: CGRect, name: Int, color: SIMD4<Float>) {
        origin = SIMD2(Float(rect.minX), Float(rect.minY))
        size = SIMD2(Float(rect.width), Float(rect.height))
        self.color = color
        parameters = SIMD4(0, 0, 0, Float(name))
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
    /// Of octaves, in the roll or below the keys.
    var names: [RectInstance] = []
    var trails: [RectInstance] = []
    var whiteKeys: [RectInstance] = []
    /// Of octaves, on their keys; a lit key covers its name.
    var keyNames: [RectInstance] = []
    /// Below the black keys, which cover a part of them.
    var litWhiteKeys: [RectInstance] = []
    var blackKeys: [RectInstance] = []
    var litBlackKeys: [RectInstance] = []

    var layers: [[RectInstance]] { [gridLines, names, trails, whiteKeys, keyNames, litWhiteKeys, blackKeys, litBlackKeys] }

    /// One draw call: a part of what `layers[layer]` shows.
    struct Pass: Equatable, Sendable {
        enum Part: Float, Sendable {
            case shape = 0
            case glow = 1
            case name = 2
        }

        let layer: Int
        let part: Part
    }

    /// In drawing order. All glow lies below all shapes but the grid, so that it changes none of their colours.
    static let passes = [
        Pass(layer: 0, part: .shape), Pass(layer: 1, part: .name),
        Pass(layer: 2, part: .glow), Pass(layer: 5, part: .glow), Pass(layer: 7, part: .glow),
        Pass(layer: 2, part: .shape),
        Pass(layer: 3, part: .shape), Pass(layer: 4, part: .name), Pass(layer: 5, part: .shape),
        Pass(layer: 6, part: .shape), Pass(layer: 7, part: .shape),
    ]

    init(size: CGSize, scale: CGFloat) {
        self.size = size
        self.scale = scale
    }
}

// MARK: - Building

extension RollScene {

    /// Of the front corners of a key, by its width.
    private static let keyRadius: CGFloat = 0.12
    private static let trailRadius: CGFloat = 2
    /// How much a lit white key has of its channel's colour at least: ivory is bright and pale.
    private static let whiteKeyMix = 0.45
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
        if let roll = frames.roll { addRoll(inputs, spans, frames.keyboard, in: roll) }
        addKeys(inputs, frames.keyboard, in: frames.keys)
        addNames(RollLabels.octaves(frames))
    }

    private mutating func addRoll(_ inputs: RollInputs, _ spans: [NoteSpan], _ keyboard: KeyboardLayout, in frame: CGRect) {
        guard frame.width > 0, frame.height > 0 else { return }
        let now = inputs.shownNow
        let layout = RollLayout(keyboard: keyboard, size: frame.size, window: inputs.window)
        gridLines = BeatGrid.lines(clock: inputs.grid, window: layout.window, now: now).compactMap { line in
            let offset = layout.offset(of: line.time, now: now) - Self.lineWidth / 2
            let rect = switch layout.orientation {
            case .rising: CGRect(x: 0, y: offset, width: frame.width, height: Self.lineWidth)
            case .leftToRight: CGRect(x: offset, y: 0, width: Self.lineWidth, height: frame.height)
            }
            return RectInstance(
                drawable: rect.offsetBy(dx: frame.minX, dy: frame.minY),
                color: Theme.gridLine.linear * (Float(line.strength) * Self.lineOpacity)
            )
        }
        trails = layout.trails(spans: spans, now: now).compactMap { trail in
            let isRising = layout.orientation == .rising
            let margin = min(Self.trailMargin, (isRising ? trail.rect.width : trail.rect.height) / 10)
            let rect = trail.rect.insetBy(dx: isRising ? margin : 0, dy: isRising ? 0 : margin)
            var color = Theme.channel(trail.channel).linear * Float(trail.brightness)
            color.w = 1
            return RectInstance(
                drawable: rect.offsetBy(dx: frame.minX, dy: frame.minY), radius: Self.trailRadius, color: color,
                glowRadius: 3 + 9 * trail.brightness, glowStrength: 0.6 * trail.brightness
            )
        }
    }

    private mutating func addKeys(_ inputs: RollInputs, _ keyboard: KeyboardLayout, in frame: CGRect) {
        guard frame.width > 0, frame.height > 0 else { return }
        let front: RectInstance.Corners = keyboard.orientation == .rising ? [.bottomLeft, .bottomRight] : [.bottomRight, .topRight]
        let sounding = Dictionary(grouping: inputs.keys, by: \.note)
        for note in keyboard.noteRange {
            let isBlack = keyboard.isBlack(note)
            let lane = keyboard.rect(for: note), rect = isBlack ? snapped(lane, in: frame) : whiteKey(lane, keyboard, in: frame)
            let radius = Self.keyRadius * (keyboard.orientation == .rising ? lane.width : lane.height)
            let color = (isBlack ? Theme.blackKey : Theme.whiteKey).linear
            // Of very narrow keys some have no pixel.
            guard let key = RectInstance(drawable: rect, radius: radius, corners: front, color: color) else { continue }
            let rim = isBlack ? min(Self.blackKeyRim, rect.width / 6, rect.height / 6) : 0
            let lit = litKeys(
                sounding[note] ?? [], isBlack: isBlack, keyboard, rect.insetBy(dx: rim, dy: rim), max(radius - rim, 0), front, color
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
        _ keys: [SoundingKey], isBlack: Bool, _ keyboard: KeyboardLayout, _ rect: CGRect, _ radius: CGFloat,
        _ front: RectInstance.Corners, _ color: SIMD4<Float>
    ) -> [RectInstance] {
        guard !keys.isEmpty else { return [] }
        let brightness = Dictionary(keys.map { ($0.channel, $0.brightness) }, uniquingKeysWith: max)
        let isSingle = brightness.count == 1
        // The corners at the low and at the high side of a key.
        let low: RectInstance.Corners = keyboard.orientation == .rising ? .bottomLeft : .bottomRight, high = front.subtracting(low)
        let stripes = keyboard.stripes(of: rect, channels: keys.map(\.channel))
        return stripes.enumerated().compactMap { index, stripe in
            let corners = (index == 0 ? low : []).union(index == stripes.count - 1 ? high : [])
            let given = min(max(brightness[stripe.channel] ?? 0, 0), 1)
            // A key that sounds never looks as if it did not, like the trails.
            let brightness = max(given, RollLayout.brightnessFloor)
            let mix = isBlack ? brightness : Self.whiteKeyMix + (1 - Self.whiteKeyMix) * given
            return RectInstance(
                drawable: isSingle ? rect : snappedStripe(stripe.rect, keyboard.orientation),
                radius: radius, corners: corners,
                color: color + (Theme.channel(stripe.channel).linear - color) * Float(mix),
                glowRadius: Double(RollFrames.glowMargin) * brightness, glowStrength: 0.6 * brightness
            )
        }
    }

    /// Stripes thinner than a pixel stay as they are, so that none of them disappears.
    private func snappedStripe(_ rect: CGRect, _ orientation: RollOrientation) -> CGRect {
        let width = orientation == .rising ? rect.width : rect.height
        guard width * scale >= 1 else { return rect }
        return orientation == .rising
            ? CGRect(x: snap(rect.minX), y: rect.minY, width: snap(rect.maxX) - snap(rect.minX), height: rect.height)
            : CGRect(x: rect.minX, y: snap(rect.minY), width: rect.width, height: snap(rect.maxY) - snap(rect.minY))
    }

    /// Without the gaps beside it. Those of narrow keys are thinner than a pixel.
    private func whiteKey(_ lane: CGRect, _ keyboard: KeyboardLayout, in frame: CGRect) -> CGRect {
        var rect = snapped(lane, in: frame)
        let gap = KeyboardLayout.gap(keyWidth: keyboard.keyWidth) * scale
        let pixels = gap < 1 ? gap : gap.rounded(.down), before = (pixels / 2).rounded(.down)
        if keyboard.orientation == .rising {
            rect.origin.x += before / scale
            rect.size.width -= min(pixels / scale, rect.width / 4)
        } else {
            rect.origin.y += before / scale
            rect.size.height -= min(pixels / scale, rect.height / 4)
        }
        return rect
    }

    private mutating func addNames(_ octaves: [OctaveName]) {
        for octave in octaves {
            let cell = NameAtlas.cell
            let origin = CGPoint(x: snap(octave.rect.midX - cell.width / 2), y: snap(octave.rect.midY - cell.height / 2))
            let color = octave.isOnKey ? Theme.blackKey.linear : Theme.gridLine.linear
            let name = RectInstance(CGRect(origin: origin, size: cell), name: Int(octave.note) / 12, color: color)
            if octave.isOnKey { keyNames.append(name) } else { names.append(name) }
        }
    }

    /// To a whole pixel. Edges that are the same but for the last digits stay the same.
    private func snap(_ edge: CGFloat) -> CGFloat { (edge * scale + 1e-6).rounded() / scale }

    /// Moved to its place, with its edges on whole pixels, so that all gaps look the same.
    private func snapped(_ rect: CGRect, in frame: CGRect) -> CGRect {
        let x = snap(rect.minX + frame.minX), y = snap(rect.minY + frame.minY)
        return CGRect(x: x, y: y, width: snap(rect.maxX + frame.minX) - x, height: snap(rect.maxY + frame.minY) - y)
    }
}
