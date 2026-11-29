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

    /// 7 white keys of 10 points, 50 long; a roll of 100 points for 10 s above them.
    private let size = CGSize(width: 70, height: 158)
    private func inputs(_ change: (inout RollInputs) -> Void = { _ in }) -> RollInputs {
        var inputs = RollInputs()
        inputs.isRollOpen = true
        inputs.keyRange = 60...71
        inputs.keyLength = 50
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

    @Test("the exact rectangles of a small scene")
    func smallScene() {
        let scene = scene([span(60, 15, nil), span(61, 12, 14, 0.5)]) { $0.keys = [sounding(60), sounding(61, channel2, 0.5)] }
        #expect(scene.background == Theme.background.linear)
        // Whole seconds from 10 to 20: the line of a second is 1 point thick.
        #expect(scene.gridLines.map(\.rect) == (0...10).map { CGRect(x: 0, y: Double($0) * 10 - 0.5, width: 70, height: 1) })
        // A margin of 1 point at both sides of a trail.
        #expect(scene.trails.map(\.rect) == [CGRect(x: 1, y: 50, width: 8, height: 50), CGRect(x: 7.6, y: 20, width: 4.8, height: 20)]
            .map { rect in RectInstance(rect, color: .zero).rect })
        #expect(scene.whiteKeys.map(\.rect) == (0..<7).map { CGRect(x: Double($0) * 10, y: 100, width: 9, height: 50) })
        #expect(scene.blackKeys.map(\.rect) == [7, 17, 37, 47, 57].map { CGRect(x: $0, y: 100, width: 6, height: 31) })
        #expect(scene.litWhiteKeys.map(\.rect) == [CGRect(x: 0, y: 100, width: 9, height: 50)])
        // A dark rim of 1 point stays around it.
        #expect(scene.litBlackKeys.map(\.rect) == [CGRect(x: 8, y: 101, width: 4, height: 29)])
    }

    @Test("trails have the channel's colour scaled by the velocity, and glow with it")
    func trailColors() throws {
        let trails = scene([span(60, 15, nil, 1), span(62, 15, nil, 0.5), span(64, 15, nil, 0)]).trails
        try #require(trails.count == 3)
        let full = Theme.channels[0].linear
        #expect(trails[0].color == full)
        #expect(trails[1].color == SIMD4(full.x / 2, full.y / 2, full.z / 2, 1))
        #expect(trails[2].color == SIMD4(full.x * 0.2, full.y * 0.2, full.z * 0.2, 1))
        // Glow radius, then strength.
        #expect(trails[0].parameters.y > trails[1].parameters.y && trails[1].parameters.y > trails[2].parameters.y)
        #expect(trails[0].parameters.z > trails[1].parameters.z && trails[1].parameters.z > trails[2].parameters.z)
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
        #expect(lit.map(\.rect) == [CGRect(x: 0, y: 100, width: 5, height: 50), CGRect(x: 5, y: 100, width: 4, height: 50)])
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
                    $0.keyRange = KeyboardLayout.full128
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
        #expect(scene.whiteKeys.first?.rect == CGRect(x: 0, y: 0, width: 9, height: 150))
        #expect(scene.litWhiteKeys.count == 1)
    }

    @Test("left to right: the roll is right of the keys, the grid upright")
    func sideways() {
        let scene = RollScene(
            inputs { $0.orientation = .leftToRight; $0.keys = [sounding(60)] }, spans: [span(60, 15, nil)],
            size: CGSize(width: 150, height: 70), scale: 1
        )
        #expect(scene.trails.map(\.rect) == [CGRect(x: 100, y: 61, width: 50, height: 8)])
        #expect(scene.gridLines.first?.rect == CGRect(x: 49.5, y: 0, width: 1, height: 70))
        #expect(scene.gridLines.last?.rect == CGRect(x: 149.5, y: 0, width: 1, height: 70))
        #expect(scene.litWhiteKeys.map(\.rect) == [CGRect(x: 0, y: 60, width: 50, height: 9)])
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
        #expect(back.trails.map(\.rect) == [CGRect(x: 1, y: 30, width: 8, height: 40)])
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
        #expect(back.trails.map(\.rect) == [CGRect(x: 1, y: 30, width: 8, height: 40)])
    }

    @Test("keys outside the range are not lit")
    func outOfRange() {
        let scene = scene([span(90, 15, nil)]) { $0.keys = [sounding(90), sounding(59)] }
        #expect(scene.litWhiteKeys.isEmpty && scene.litBlackKeys.isEmpty && scene.trails.isEmpty)
    }

    @Test("the edges of the keys lie on whole pixels", arguments: [1.0, 2.0], RollOrientation.allCases)
    func wholePixels(scale: Double, orientation: RollOrientation) {
        let scene = RollScene(
            inputs { $0.orientation = orientation; $0.keyRange = KeyboardLayout.full88 }, spans: [],
            size: CGSize(width: 777, height: 543), scale: scale
        )
        #expect(scene.whiteKeys.count == 52 && scene.blackKeys.count == 36)
        for key in scene.whiteKeys + scene.blackKeys {
            for edge in [key.rect.minX, key.rect.maxX, key.rect.minY, key.rect.maxY] {
                #expect(abs(edge * scale - (edge * scale).rounded()) < 0.001)
            }
        }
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
}
