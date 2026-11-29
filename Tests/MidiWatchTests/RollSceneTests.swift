import CoreGraphics
import Foundation
import MidiWatchCore
import MidiWatchLayout
import Testing
@testable import MidiWatch

let channel1 = ChannelKey(group: 0, channel: 0), channel2 = ChannelKey(group: 0, channel: 1)

func sounding(_ note: UInt8, _ channel: ChannelKey = channel1, _ brightness: Double = 1) -> SoundingKey {
    SoundingKey(note: note, channel: channel, velocity: brightness, brightness: brightness)
}

func isClose(_ a: SIMD4<Float>, _ b: SIMD4<Float>) -> Bool {
    let d = a - b
    return (d * d).sum() < 1e-10
}

@Suite("RollScene")
struct RollSceneTests {

    /// Of keys 10 points wide.
    private static let keyLength = 1500 / 23.5, blackWidth = 137 / 23.5
    /// 7 white keys of 10 points; a roll of 100 points for 10 s above them.
    private let size = CGSize(width: 70, height: 100 + keyLength + 8)
    private func inputs(_ change: (inout RollInputs) -> Void = { _ in }) -> RollInputs {
        var inputs = RollInputs()
        inputs.isRollOpen = true
        inputs.range = .fixed(60...71)
        inputs.window = 10
        inputs.now = 20
        change(&inputs)
        return inputs
    }

    private func scene(_ spans: [NoteSpan] = [], scale: CGFloat = 1, _ change: (inout RollInputs) -> Void = { _ in }) -> RollScene {
        RollScene(inputs(change), spans: spans, size: size, scale: scale)
    }

    private func span(_ note: UInt8, _ start: Double, _ end: Double?, _ velocity: Double = 1) -> NoteSpan {
        NoteSpan(note: note, channel: channel1, velocity: velocity, start: start, end: end)
    }

    private func expect(_ instances: [RectInstance], _ rects: [CGRect]) {
        #expect(instances.map(\.rect) == rects.map { RectInstance($0, color: .zero).rect })
    }

    @Test("the exact rectangles of a small scene")
    func smallScene() {
        let scene = scene([span(60, 15, nil), span(61, 12, 14, 0.5)]) { $0.keys = [sounding(60), sounding(61, channel2, 0.5)] }
        #expect(scene.background == Theme.background.linear)
        // Whole seconds from 10 to 20: the line of a second is 1 point thick.
        #expect(scene.gridLines.map(\.rect) == (0...10).map { CGRect(x: 0, y: Double($0) * 10 - 0.5, width: 70, height: 1) })
        // A gap of a pixel beside a trail; a black key's has a rim of the background around it.
        expect(scene.trails, [CGRect(x: 0, y: 50, width: 9, height: 50), CGRect(x: 6, y: 19, width: 6, height: 22), CGRect(x: 7, y: 20, width: 4, height: 20)])
        #expect(scene.trails[1].color == scene.background)
        // In pixels of 1 point; but the gaps are 8 % of a key.
        expect(scene.whiteKeys, (0..<7).map { CGRect(x: Double($0) * 10, y: 100, width: 9.2, height: 64) })
        expect(scene.blackKeys, [(6, 6), (18, 6), (36, 5), (47, 6), (59, 5)].map { CGRect(x: $0.0, y: 100, width: $0.1, height: 40) })
        expect(scene.litWhiteKeys, [CGRect(x: 0, y: 100, width: 9.2, height: 64)])
        // A dark rim of 1 point stays around it.
        expect(scene.litBlackKeys, [CGRect(x: 7, y: 101, width: 4, height: 38)])
        // Too narrow for the name.
        #expect(scene.keyNames.isEmpty && scene.names.map(\.parameters.w) == [5])
    }

    @Test("trails have the channel's colour, darker for softer notes")
    func trailColors() throws {
        let trails = scene([span(60, 15, nil, 1), span(62, 15, nil, 0.25), span(64, 15, nil, 0)]).trails
        try #require(trails.count == 3)
        let full = Theme.channels[0].linear
        #expect(trails[0].color == full)
        // 0.2 and an eighth of the other 0.8.
        #expect(isClose(trails[1].color, SIMD4(full.x * 0.3, full.y * 0.3, full.z * 0.3, 1)))
        #expect(isClose(trails[2].color, SIMD4(full.x * 0.2, full.y * 0.2, full.z * 0.2, 1)))
    }

    // MARK: Glow

    /// All views and sizes of the app: the thinnest lanes are those of the 128 keys left to right, the thickest are of keys 110 points long.
    private func everyRoom(_ body: (RollInputs, CGSize) -> Void) {
        for range in [RollRange.automatic(PlayedOctaves(60...60)), .fixed(KeyboardLayout.full88), .fixed(KeyboardLayout.full128)] {
            for orientation in RollOrientation.allCases {
                for width in [426.0, 876, 2000] {
                    let size = CGSize(width: width, height: RollFrames.height(width: width, orientation: orientation, isRollOpen: true, range: range))
                    body(inputs { $0.orientation = orientation; $0.range = range }, size)
                }
            }
        }
    }

    @Test("a note that has ended does not glow")
    func noGlow() {
        everyRoom { inputs, size in
            let spans = (48..<84).map { span($0, 12, 19.9, Double($0) / 84) }
            let scene = RollScene(inputs, spans: spans, size: size, scale: 2)
            #expect(scene.trails.count >= 36 && scene.glow.isEmpty)
            #expect(scene.trails.allSatisfy { $0.parameters.y == 0 && $0.parameters.z == 0 })
        }
    }

    @Test("a note that sounds has a small glow within its own lane: at most 3 points, half the lane, and a quarter of its light")
    func heldGlow() {
        everyRoom { inputs, size in
            let frames = inputs.frames(size: size), isRising = inputs.orientation == .rising
            for note in 60...71 as ClosedRange<UInt8> {
                for channels in [[channel1], [channel1, channel2]] {
                    let spans = channels.map { NoteSpan(note: note, channel: $0, velocity: 1, start: 15, end: nil) }
                    let glow = RollScene(inputs, spans: spans, size: size, scale: 2).glow
                    #expect(glow.count == channels.count)
                    let lane = frames.keyboard.rect(for: note).offsetBy(dx: frames.keys.minX, dy: frames.keys.minY)
                    let thickness = Double(isRising ? lane.width : lane.height) / Double(channels.count)
                    for glow in glow {
                        #expect(glow.parameters.y > 0 && Double(glow.parameters.y) <= min(3, thickness / 2) + 0.001)
                        #expect(glow.parameters.z > 0 && glow.parameters.z <= 0.25)
                        // Edges are on whole pixels.
                        let (low, high) = isRising ? (glow.area.minX - lane.minX, lane.maxX - glow.area.maxX) : (glow.area.minY - lane.minY, lane.maxY - glow.area.maxY)
                        #expect(low >= -0.26 && high >= -0.26, "\(glow.area) of \(lane)")
                    }
                }
            }
        }
    }

    @Test("a sounding key glows only outside the keyboard, at its front end, and not beside its lane")
    func keyGlow() {
        everyRoom { inputs, size in
            let frames = inputs.frames(size: size), isRising = inputs.orientation == .rising
            var inputs = inputs
            inputs.keys = (60...71).map { sounding($0) }
            let glow = RollScene(inputs, spans: [], size: size, scale: 2).glow
            #expect(glow.count == 7, "black keys end on white ones")
            for glow in glow {
                #expect(!frames.keys.insetBy(dx: 0.3, dy: 0.3).intersects(glow.area))
                #expect(glow.parameters.z > 0 && glow.parameters.z <= 0.3 && Double(glow.parameters.y) <= Double(RollFrames.glowMargin))
                #expect(Double(isRising ? glow.area.width : glow.area.height) <= Double(frames.keyboard.keyWidth) + 0.5)
            }
        }
    }

    @Test("between trails of neighbouring white keys there is a gap of a pixel to a point", arguments: [1.0, 2.0])
    func laneGaps(scale: Double) {
        everyRoom { inputs, size in
            let keyboard = inputs.frames(size: size).keyboard, isRising = inputs.orientation == .rising
            let whites = keyboard.noteRange.filter { !keyboard.isBlack($0) }
            let scene = RollScene(inputs, spans: whites.map { span($0, 15, 18) }, size: size, scale: scale)
            let lanes = scene.trails.map { isRising ? ($0.rect.minX, $0.rect.maxX) : ($0.rect.minY, $0.rect.maxY) }.sorted { $0.0 < $1.0 }
            for (lane, next) in zip(lanes, lanes.dropFirst()) {
                let gap = next.0 - lane.1
                #expect(gap >= 1 / scale - 0.001 && gap <= 1.001, "\(gap) at \(keyboard.keyWidth)")
                // Crisp.
                #expect(abs(lane.0 * scale - (lane.0 * scale).rounded()) < 0.01 && abs(lane.1 * scale - (lane.1 * scale).rounded()) < 0.01)
            }
        }
    }

    @Test("around the trail of a black key there is at least a pixel of the background on both sides, within its lane", arguments: [1.0, 2.0])
    func blackLaneGaps(scale: Double) throws {
        everyRoom { inputs, size in
            let frames = inputs.frames(size: size), keyboard = frames.keyboard, isRising = inputs.orientation == .rising
            for note in keyboard.noteRange where keyboard.isBlack(note) {
                let scene = RollScene(inputs, spans: (note - 1...note + 1).map { span($0, 15, 18) }, size: size, scale: scale)
                guard scene.trails.count == 4 else { Issue.record("\(scene.trails.count) shapes"); return }
                func ends(_ rect: CGRect) -> (Double, Double) { isRising ? (rect.minX, rect.maxX) : (rect.minY, rect.maxY) }
                let lane = ends(keyboard.rect(for: note).offsetBy(dx: frames.keys.minX, dy: frames.keys.minY))
                let rim = ends(scene.trails[2].rect), shape = ends(scene.trails[3].rect)
                #expect(scene.trails[2].color == scene.background)
                #expect(rim.0 > lane.0 - 0.76 / scale && rim.1 < lane.1 + 0.76 / scale)
                // Two pixels cannot have a line, a fill and a line; only left to right, 128 keys, at one pixel per point.
                guard ((lane.1 - lane.0) * scale).rounded() >= 3 else {
                    #expect(scale == 1 && !isRising && keyboard.noteRange == 0...127)
                    #expect(abs((shape.0 - rim.0) - (rim.1 - shape.1)) < 0.01 && shape.0 - rim.0 > 0)
                    continue
                }
                #expect(shape.1 - shape.0 >= 1 / scale - 0.001, "the fill of \(lane)")
                #expect(shape.0 - rim.0 >= 1 / scale - 0.001 && rim.1 - shape.1 >= 1 / scale - 0.001, "\(rim) \(shape)")
                for edge in [shape.0, shape.1, rim.0, rim.1] { #expect(abs(edge * scale - (edge * scale).rounded()) < 0.01) }
            }
        }
    }

    @Test("the rim of a black key's trail is the background also in a dim section", arguments: [0.3, 1, 0])
    func dimRim(dim: Double) throws {
        let scene = scene([span(61, 15, 18)]) { $0.dim = dim }
        let rim = try #require(scene.trails.first).color
        // As the shader dims it.
        let shown = SIMD4(rim.x * scene.dim, rim.y * scene.dim, rim.z * scene.dim, rim.w)
        if dim > 0 { #expect(isClose(shown, scene.background)) }
        #expect(rim.x.isFinite && rim.w == 1)
    }

    @Test("a sounding key is its colour mixed with the channel's by the brightness, white ones at least by 0.45, black ones by 0.2")
    func keyColors() throws {
        let lit = scene { $0.keys = [sounding(60), sounding(62, channel1, 0.5), sounding(64, channel1, 0)] }.litWhiteKeys
        let ivory = Theme.whiteKey.linear, mint = Theme.channels[0].linear
        try #require(lit.count == 3)
        #expect(isClose(lit[0].color, mint))
        // From 0.45 to 1, so that a soft note is seen on ivory.
        #expect(isClose(lit[1].color, ivory + (mint - ivory) * 0.725))
        #expect(isClose(lit[2].color, ivory + (mint - ivory) * 0.45))
        let black = scene { $0.keys = [sounding(61, channel1, 0.5)] }.litBlackKeys
        try #require(black.count == 1)
        #expect(black[0].color == Theme.blackKey.linear + (mint - Theme.blackKey.linear) * 0.5)
    }

    @Test("a key of several channels has a stripe for each, within the key")
    func stripes() throws {
        let lit = scene { $0.keys = [sounding(60, channel1), sounding(60, channel2)] }.litWhiteKeys
        expect(lit, [CGRect(x: 0, y: 100, width: 5, height: 64), CGRect(x: 5, y: 100, width: 4, height: 64)])
        try #require(lit.count == 2)
        #expect(isClose(lit[0].color, Theme.channels[0].linear) && isClose(lit[1].color, Theme.channels[1].linear))
    }

    @Test("each stripe has its own channel's brightness, in channel order")
    func stripeBrightness() throws {
        let lit = scene { $0.keys = [sounding(60, channel2, 0.5), sounding(60, channel1, 1)] }.litWhiteKeys
        let ivory = Theme.whiteKey.linear, amber = Theme.channels[1].linear
        try #require(lit.count == 2)
        #expect(isClose(lit[0].color, Theme.channels[0].linear) && isClose(lit[1].color, ivory + (amber - ivory) * 0.725))
    }

    @Test("16 channels on a narrow key all have a stripe within it", arguments: RollOrientation.allCases, [60, 61] as [UInt8])
    func manyStripes(orientation: RollOrientation, note: UInt8) throws {
        let channels = (0..<16).map { ChannelKey(group: 0, channel: $0) }
        // White keys of 7.5 points.
        let size = orientation == .rising ? CGSize(width: 52.5, height: 158) : CGSize(width: 158, height: 52.5)
        let scene = RollScene(
            inputs { $0.orientation = orientation; $0.keys = channels.map { sounding(note, $0) } }, spans: [], size: size, scale: 2
        )
        let lit = note == 60 ? scene.litWhiteKeys : scene.litBlackKeys
        let key = try #require(note == 60 ? scene.whiteKeys.first : scene.blackKeys.first).rect
        #expect(lit.count == 16)
        for stripe in lit {
            #expect(stripe.rect.width > 0 && stripe.rect.height > 0)
            #expect(key.insetBy(dx: -0.001, dy: -0.001).contains(stripe.rect), "\(stripe.rect)")
        }
        // They share the key evenly, next to each other.
        let widths = lit.map { orientation == .rising ? $0.rect.width : $0.rect.height }
        #expect(widths.min()! > 0.5 * widths.max()!)
    }

    @Test(
        "keys narrower than their gap, and other extremes, give no empty or infinite rectangle",
        arguments: [0.2, 1, 3, 20, 52.5], RollOrientation.allCases
    )
    func extremes(length: Double, orientation: RollOrientation) {
        for scale in [1.0, 2.0] {
            let size = orientation == .rising ? CGSize(width: length, height: 158) : CGSize(width: 158, height: length)
            let scene = RollScene(
                inputs {
                    $0.orientation = orientation
                    $0.range = .fixed(KeyboardLayout.full128)
                    $0.keys = (0..<128).flatMap { note in (0..<16).map { sounding(note, ChannelKey(group: 0, channel: $0)) } }
                },
                spans: [span(60, 15, nil), span(61, 19.99, 20)], size: size, scale: scale
            )
            for instance in scene.layers.joined() {
                let numbers = [instance.origin.x, instance.origin.y, instance.size.x, instance.size.y]
                #expect(numbers.allSatisfy { $0.isFinite } && instance.size.x > 0 && instance.size.y > 0, "\(instance.rect)")
            }
        }
    }

    @Test("a closed roll has no trails and no grid, only the keys")
    func keyboardOnly() {
        let scene = scene([span(60, 15, nil)]) { $0.isRollOpen = false; $0.keys = [sounding(60)] }
        #expect(scene.trails.isEmpty && scene.gridLines.isEmpty)
        // It is not stretched.
        expect([scene.whiteKeys[0]], [CGRect(x: 0, y: 0, width: 9.2, height: 64)])
        #expect(scene.litWhiteKeys.count == 1)
        let sideways = self.scene([span(60, 15, nil)]) { $0.isRollOpen = false; $0.keys = [sounding(60)]; $0.orientation = .leftToRight }
        #expect(sideways == scene, "also in the other view")
    }

    @Test("left to right: the roll is right of the keys, the grid upright")
    func sideways() {
        let scene = RollScene(
            inputs { $0.orientation = .leftToRight; $0.keys = [sounding(60)] }, spans: [span(60, 15, nil)],
            size: CGSize(width: Self.keyLength + 100, height: 70), scale: 1
        )
        expect(scene.trails, [CGRect(x: Self.keyLength + 50, y: 60, width: 50, height: 9)])
        #expect(scene.gridLines.first.map { abs($0.rect.minX - Self.keyLength + 0.5) < 0.001 && $0.rect.height == 70 } == true)
        #expect(scene.gridLines.last.map { abs($0.rect.maxX - Self.keyLength - 100.5) < 0.001 } == true)
        expect(scene.litWhiteKeys, [CGRect(x: 0, y: 60, width: 64, height: 9.2)])
    }

    @Test("bars are stronger than beats")
    func gridStrength() throws {
        let lines = scene().gridLines
        try #require(lines.count == 11)
        // 12 s and 16 s are every 4th second; the last line is 20 s.
        #expect(lines[2].color.w > lines[3].color.w && lines[3].color.w > 0)
        #expect(lines[2].color.x <= lines[2].color.w)
    }

    @Test("scrolling back shows what was: now minus the offset")
    func scrollBack() {
        let spans = [span(60, 5, 9), span(62, 15, 19)]
        let back = scene(spans) { $0.scrollBack = 8 }, then = scene(spans) { $0.now = 12 }
        #expect(back.trails == then.trails && back.gridLines == then.gridLines)
        #expect(back.trails.map(\.rect) == [CGRect(x: 0, y: 30, width: 9, height: 40)])
        #expect(scene(spans) { $0.scrollBack = -5 } == scene(spans))
    }

    @Test("the spans come from the source, of the shown time")
    func source() throws {
        var state = PortState()
        _ = state.apply(RawPacket(timestamp: 0, wordCount: 1, words: (0x2090_3C7F, 0, 0, 0)), seconds: 5)
        _ = state.apply(RawPacket(timestamp: 0, wordCount: 1, words: (0x2080_3C00, 0, 0, 0)), seconds: 9)
        let source = try #require(RollSource(.all, PortSnapshot(state), enabled: [.notes]))
        let now = RollScene(inputs { $0.source = source }, size: size, scale: 1)
        #expect(now.trails.isEmpty)
        let back = RollScene(inputs { $0.source = source; $0.scrollBack = 8 }, size: size, scale: 1)
        #expect(back.trails.map(\.rect) == [CGRect(x: 0, y: 30, width: 9, height: 40)])
    }

    @Test("keys outside the range are not lit")
    func outOfRange() {
        let scene = scene([span(90, 15, nil)]) { $0.keys = [sounding(90), sounding(59)] }
        #expect(scene.litWhiteKeys.isEmpty && scene.litBlackKeys.isEmpty && scene.trails.isEmpty)
    }

    @Test("the edges of the keys lie on whole pixels", arguments: [1.0, 2.0], RollOrientation.allCases)
    func wholePixels(scale: Double, orientation: RollOrientation) {
        let scene = RollScene(
            inputs { $0.orientation = orientation; $0.range = .fixed(KeyboardLayout.full88) }, spans: [],
            size: CGSize(width: 777, height: 543), scale: scale
        )
        #expect(scene.whiteKeys.count == 52 && scene.blackKeys.count == 36)
        for (keys, isWhite) in [(scene.whiteKeys, true), (scene.blackKeys, false)] {
            for key in keys.map(\.rect) {
                // A gap thinner than a pixel is at the far end of a white key.
                let far = isWhite && orientation == .leftToRight && scale == 1 ? [key.minY] : [key.minY, key.maxY]
                for edge in [key.minX, key.maxX] + far { #expect(abs(edge * scale - (edge * scale).rounded()) < 0.001) }
            }
        }
    }

    /// The default panel, a wide one, and the sideways roll; at 1 and 2 pixels per point.
    @Test(
        "as drawn, within a pixel: the keys' proportions, gaps of at most 1 point and 8 %, front corners of at most 12 %",
        arguments: [260, 426, 598, 876, 2000], [1.0, 2.0]
    )
    func drawnProportions(width: Double, scale: Double) throws {
        for range in [RollRange.automatic(PlayedOctaves(60...60)), .fixed(KeyboardLayout.full88), .fixed(KeyboardLayout.full128)] {
            for orientation in RollOrientation.allCases {
                let size = CGSize(width: width, height: RollFrames.height(width: width, orientation: orientation, isRollOpen: true, range: range))
                let scene = RollScene(inputs { $0.orientation = orientation; $0.range = range }, spans: [], size: size, scale: scale)
                let keyWidth = RollFrames(size: size, orientation: orientation, isRollOpen: true, range: range).keyboard.keyWidth
                func sides(_ key: RectInstance) -> (low: Double, width: Double, length: Double) {
                    orientation == .rising ? (key.rect.minX, key.rect.width, key.rect.height) : (-key.rect.maxY, key.rect.height, key.rect.width)
                }
                let pixel = 1 / scale + 0.001, gap = min(1, 0.08 * keyWidth)
                for key in scene.whiteKeys.map(sides) {
                    #expect(abs(key.length - keyWidth * 150 / 23.5) <= pixel)
                }
                for key in scene.blackKeys.map(sides) {
                    #expect(abs(key.width - keyWidth * 13.7 / 23.5) <= pixel && abs(key.length - keyWidth * 95 / 23.5) <= pixel)
                }
                let lows = scene.whiteKeys.map(sides).sorted { $0.low < $1.low }
                for (key, next) in zip(lows, lows.dropFirst()) {
                    let between = next.low - key.low - key.width
                    #expect(between > 0 && between <= gap + 0.001, "\(between) of \(gap)")
                    #expect(abs(next.low - key.low - keyWidth) <= pixel)
                }
                for key in scene.whiteKeys { #expect(Double(key.parameters.x) <= 0.12 * keyWidth + 0.001) }
                for key in scene.blackKeys { #expect(Double(key.parameters.x) <= 0.12 * keyWidth * 13.7 / 23.5 + 0.001) }
            }
        }
    }

    @Test("only the front corners of a key are round, of stripes only those of the key")
    func corners() throws {
        let rising = scene { $0.keys = [sounding(60), sounding(60, channel2), sounding(62), sounding(61)] }
        func corners(_ instances: [RectInstance]) -> [Float] { instances.map(\.parameters.w) }
        #expect(Set(corners(rising.whiteKeys + rising.blackKeys + rising.litBlackKeys)) == [12])
        #expect(corners(rising.litWhiteKeys) == [4, 8, 12])
        let sideways = scene { $0.orientation = .leftToRight; $0.keys = [sounding(60), sounding(60, channel2)] }
        #expect(Set(corners(sideways.whiteKeys)) == [10] && corners(sideways.litWhiteKeys) == [8, 2])
    }

    @Test("a name is below the trails or on its key, also when that is lit")
    func nameLayers() throws {
        let order = RollScene.passes.map { [$0.layer, Int($0.part.rawValue)] }
        func place(_ layer: Int, _ part: RollScene.Pass.Part = .shape) throws -> Int { try #require(order.firstIndex(of: [layer, Int(part.rawValue)])) }
        // As in `layers`: glow 1, names 2, trails 3, white keys 4, names on keys 5, lit white keys 6, black keys 7; the playhead is last.
        #expect(try place(1, .glow) < place(2, .name) && place(2, .name) < place(3))
        #expect(try place(4) < place(6) && place(6) < place(5, .name) && place(5, .name) < place(7))
        let wide = RollScene(
            inputs { $0.range = .automatic(PlayedOctaves(60...60)) }, spans: [], size: CGSize(width: 426, height: 325), scale: 2
        )
        #expect(wide.names.isEmpty && wide.keyNames.map(\.parameters.w) == [4, 5, 6, 7])
        for name in wide.keyNames { #expect((name.rect.minX * 2).rounded() == name.rect.minX * 2 && (name.rect.minY * 2).rounded() == name.rect.minY * 2) }
    }

    @Test("the dim factor, within 0...1")
    func dim() {
        #expect(scene { $0.dim = 0.3 }.dim == 0.3)
        #expect(scene { $0.dim = 7 }.dim == 1)
        #expect(scene { $0.dim = -1 }.dim == 0)
    }

    @Test("no size, no content", arguments: [CGSize.zero, CGSize(width: 100, height: 0), CGSize(width: -5, height: 10)])
    func noSize(size: CGSize) {
        let scene = RollScene(inputs { $0.keys = [sounding(60)] }, spans: [span(60, 15, nil)], size: size, scale: 2)
        #expect(scene.layers.allSatisfy { $0.isEmpty })
    }

    // MARK: Filling

    private func fillingScene(now: Double, _ spans: [NoteSpan], origin: Double? = 20, _ change: (inout RollInputs) -> Void = { _ in }) -> RollScene {
        RollScene(
            inputs { $0.orientation = .leftToRight; $0.now = now; $0.origin = origin; change(&$0) }, spans: spans,
            size: CGSize(width: Self.keyLength + 100, height: 70), scale: 2
        )
    }

    @Test("while a roll fills, a line marks now; nothing but that is beyond it, and nothing before the first note")
    func playhead() throws {
        let spans = [span(60, 20, 22), span(61, 21, nil), span(64, 23, nil)]
        for now in [23.5, 25, 29.9] {
            let scene = fillingScene(now: now, spans) { $0.keys = [sounding(61), sounding(64)] }
            let nowX = Self.keyLength + (now - 20) * 10
            let line = try #require(scene.playhead.first).rect
            #expect(scene.playhead.count == 1 && line.width <= 1 && line.height == 70 && line.minX <= nowX + 0.001 && line.maxX >= nowX - 0.001)
            #expect(scene.gridLines.allSatisfy { $0.rect.minX >= Self.keyLength - 0.6 && $0.rect.maxX <= nowX + 0.6 })
            for instance in scene.trails {
                #expect(instance.rect.minX >= Self.keyLength - 0.001 && instance.rect.maxX <= nowX + 0.001)
            }
            // The keys' own is at the keys.
            for glow in scene.glow where glow.area.minX > Self.keyLength + 0.001 { #expect(glow.area.maxX <= nowX + 0.001) }
        }
        for now in [30.0, 31, 50] { #expect(fillingScene(now: now, spans).playhead.isEmpty) }
    }

    @Test("a full roll is as it was without a first note, and so is a rising one")
    func fillingIsOver() {
        let spans = [span(60, 20, 26), span(61, 28, nil)]
        for now in [30.0, 33, 45] { #expect(fillingScene(now: now, spans) == fillingScene(now: now, spans, origin: nil)) }
        for now in [20.0, 25, 45] {
            #expect(scene(spans) { $0.now = now; $0.origin = 20 } == scene(spans) { $0.now = now })
        }
        // Closed, it is a keyboard.
        #expect(fillingScene(now: 25, spans) { $0.isRollOpen = false }.playhead.isEmpty)
    }

    @Test("a roll that fills changes with each frame, also without notes, so that it goes on")
    func fillingMoves() {
        #expect(fillingScene(now: 25, []) != fillingScene(now: 25 + 1.0 / 60, []))
    }
}
