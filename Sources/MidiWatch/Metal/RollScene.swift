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
    /// Where the section's roll begins, with its first note: left to right, the roll fills from there.
    var origin: Double?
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

/// One rounded rectangle, or the glow of one, as the shader reads it. In points, origin top left.
struct RectInstance: Equatable, Sendable {
    let origin: SIMD2<Float>
    let size: SIMD2<Float>
    /// Linear, premultiplied.
    let color: SIMD4<Float>
    /// Corner radius, glow radius, glow strength, and which corners are round; of a name its index in the last.
    let parameters: SIMD4<Float>
    /// Left, top, right and bottom of where a glow is; not used for a shape.
    let bounds: SIMD4<Float>

    struct Corners: OptionSet {
        let rawValue: Int
        static let topLeft = Corners(rawValue: 1), topRight = Corners(rawValue: 2)
        static let bottomLeft = Corners(rawValue: 4), bottomRight = Corners(rawValue: 8)
        static let all: Corners = [.topLeft, .topRight, .bottomLeft, .bottomRight]
    }

    init(
        _ rect: CGRect, radius: CGFloat = 0, corners: Corners = .all, color: SIMD4<Float>, glowRadius: Double = 0, glowStrength: Double = 0,
        area: CGRect = .zero
    ) {
        origin = SIMD2(Float(rect.minX), Float(rect.minY))
        size = SIMD2(Float(rect.width), Float(rect.height))
        self.color = color
        parameters = SIMD4(Float(radius), Float(glowRadius), Float(glowStrength), Float(corners.rawValue))
        bounds = SIMD4(Float(area.minX), Float(area.minY), Float(area.maxX), Float(area.maxY))
    }

    /// Nil for a rectangle that is empty, null or not finite.
    init?(
        drawable rect: CGRect, radius: CGFloat = 0, corners: Corners = .all, color: SIMD4<Float>, glowRadius: Double = 0,
        glowStrength: Double = 0, area: CGRect = .zero
    ) {
        self.init(rect, radius: radius, corners: corners, color: color, glowRadius: glowRadius, glowStrength: glowStrength, area: area)
        // As the shader gets it.
        guard size.x > 0, size.y > 0, (origin.x + size.x).isFinite, (origin.y + size.y).isFinite else { return nil }
    }

    /// The name of `OctaveName.texts[name]`.
    init(_ rect: CGRect, name: Int, color: SIMD4<Float>) {
        origin = SIMD2(Float(rect.minX), Float(rect.minY))
        size = SIMD2(Float(rect.width), Float(rect.height))
        self.color = color
        parameters = SIMD4(0, 0, 0, Float(name))
        bounds = .zero
    }

    /// Where its glow is.
    var area: CGRect {
        CGRect(x: Double(bounds.x), y: Double(bounds.y), width: Double(bounds.z - bounds.x), height: Double(bounds.w - bounds.y))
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
    /// Of what sounds now.
    var glow: [RectInstance] = []
    /// Marks now while the roll fills.
    var playhead: [RectInstance] = []
    /// Of octaves, in the roll or below the keys.
    var names: [RectInstance] = []
    var trails: [RectInstance] = []
    var whiteKeys: [RectInstance] = []
    /// Of octaves, on their keys, also on lit ones.
    var keyNames: [RectInstance] = []
    /// Below the black keys, which cover a part of them.
    var litWhiteKeys: [RectInstance] = []
    var blackKeys: [RectInstance] = []
    var litBlackKeys: [RectInstance] = []

    var layers: [[RectInstance]] { [gridLines, glow, names, trails, whiteKeys, keyNames, litWhiteKeys, blackKeys, litBlackKeys, playhead] }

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

    /// In drawing order. The glow lies below all but the lines, so that it changes none of the colours.
    static let passes = [
        Pass(layer: 0, part: .shape), Pass(layer: 9, part: .shape), Pass(layer: 1, part: .glow), Pass(layer: 2, part: .name), Pass(layer: 3, part: .shape),
        Pass(layer: 4, part: .shape), Pass(layer: 6, part: .shape), Pass(layer: 5, part: .name),
        Pass(layer: 7, part: .shape), Pass(layer: 8, part: .shape),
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
    /// Between trails of neighbouring lanes: a share of their thickness, at most a point and at least a pixel;
    /// that of a black key has a pixel at least on both sides.
    private static let trailGap: CGFloat = 0.12
    private static let maximumTrailGap: CGFloat = 1
    /// Of a trail that still sounds.
    private static let trailGlowRadius: CGFloat = 3
    private static let trailGlowStrength = 0.25
    private static let keyGlowStrength = 0.3
    /// Around the light of a black key, so that it stands out from lit white keys beside it.
    private static let blackKeyRim: CGFloat = 1
    private static let lineWidth: CGFloat = 1
    private static let lineOpacity: Float = 0.25
    private static let playheadOpacity: Float = 0.5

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
        let layout = RollLayout(keyboard: keyboard, size: frame.size, window: inputs.window, origin: inputs.origin)
        gridLines = BeatGrid.lines(clock: inputs.grid, window: layout.window, now: now, origin: layout.origin).compactMap { line in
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
        // Up to now.
        var frame = frame
        if layout.isFilling(now: now) {
            let x = frame.minX + layout.offset(of: now, now: now)
            let line = CGRect(x: x, y: frame.minY, width: Self.lineWidth, height: frame.height).intersection(frame)
            if !line.isNull, let line = RectInstance(drawable: line, color: Theme.gridLine.linear * Self.playheadOpacity) { playhead = [line] }
            frame.size.width = x - frame.minX
        }
        for trail in layout.trails(spans: spans, now: now) {
            let lane = trail.rect.offsetBy(dx: frame.minX, dy: frame.minY)
            let isBlack = keyboard.isBlack(trail.note)
            let (rect, area) = crisp(lane, layout.orientation, minimumGap: isBlack ? 2 : 1)
            let isRising = layout.orientation == .rising, thickness = isRising ? lane.width : lane.height
            let radius = min(Self.trailRadius, thickness / 4)
            var color = Theme.channel(trail.channel).linear * Float(trail.brightness)
            color.w = 1
            guard let shape = RectInstance(drawable: rect, radius: radius, color: color) else { continue }
            if trail.isHeld {
                let glowRadius = min(Self.trailGlowRadius, thickness / 2)
                // Within its lane.
                let around = lane.insetBy(dx: isRising ? 0 : -glowRadius, dy: isRising ? -glowRadius : 0).intersection(frame)
                if let glow = RectInstance(
                    drawable: rect, radius: radius, color: color, glowRadius: Double(glowRadius), glowStrength: Self.trailGlowStrength, area: around
                ), !around.isEmpty { self.glow.append(glow) }
            }
            // A black key's lane lies over those of its neighbours.
            if isBlack {
                let around = area.insetBy(dx: isRising ? 0 : -1 / scale, dy: isRising ? -1 / scale : 0).intersection(frame)
                if let rim = RectInstance(drawable: around, radius: radius, color: undimmedBackground) { trails.append(rim) }
            }
            trails.append(shape)
        }
    }

    /// The shape of a trail in its part of a lane, without the gap beside it, with its edges on whole pixels so that all
    /// gaps look the same; and all of that part. `minimumGap` is in pixels, on both sides together. Where there is no
    /// pixel for the trail between them, the gaps are thinner than a pixel.
    private func crisp(_ lane: CGRect, _ orientation: RollOrientation, minimumGap: CGFloat) -> (rect: CGRect, area: CGRect) {
        let isRising = orientation == .rising
        let from = isRising ? lane.minX : lane.minY, thickness = isRising ? lane.width : lane.height
        func rect(_ from: CGFloat, _ to: CGFloat) -> CGRect {
            isRising
                ? CGRect(x: from, y: lane.minY, width: to - from, height: lane.height)
                : CGRect(x: lane.minX, y: from, width: lane.width, height: to - from)
        }
        var low = snap(from), count = ((snap(from + thickness) - low) * scale).rounded()
        if count <= minimumGap, (thickness * scale).rounded() > minimumGap {
            // Rounded the other way, it has a pixel for the trail.
            count = minimumGap + 1
            low = snap(from + (thickness - count / scale) / 2)
        }
        guard count > minimumGap else {
            let margin = min(minimumGap / 4 / scale, thickness * minimumGap / 8)
            return (rect(from + margin, from + thickness - margin), lane)
        }
        let wanted = (min(Self.maximumTrailGap, thickness * Self.trailGap) * scale).rounded(.down)
        let gap = max(minimumGap, min(wanted, count - 1)), before = (gap / 2).rounded(.down)
        return (rect(low + before / scale, low + (count - gap + before) / scale), rect(low, low + count / scale))
    }

    /// The shader dims all shapes, but not the background.
    private var undimmedBackground: SIMD4<Float> {
        var color = background / max(dim, 0.01)
        color.w = 1
        return color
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
                glow += lit.compactMap { keyGlow($0, keyboard.orientation) }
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
                glowRadius: Double(RollFrames.glowMargin) * brightness, glowStrength: Self.keyGlowStrength * brightness
            )
        }
    }

    /// The glow of a lit white key, or of a stripe of it, before its front end.
    private func keyGlow(_ lit: RectInstance, _ orientation: RollOrientation) -> RectInstance? {
        let radius = Double(lit.parameters.y), rect = lit.rect
        let area = orientation == .rising
            ? CGRect(x: rect.minX, y: rect.maxY, width: rect.width, height: radius)
            : CGRect(x: rect.maxX, y: rect.minY, width: radius, height: rect.height)
        return RectInstance(drawable: rect, color: lit.color, glowRadius: radius, glowStrength: Double(lit.parameters.z), area: area)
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
