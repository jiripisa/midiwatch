import CoreGraphics
import Testing
import MidiWatchCore
@testable import MidiWatchLayout

@Suite("RollRange")
struct RollRangeTests {

    /// The widest white key: one of 110 points.
    private let widest = 110 * 23.5 / 150 as CGFloat

    private func octaves(_ played: ClosedRange<UInt8>...) -> PlayedOctaves {
        var octaves = PlayedOctaves()
        for played in played { octaves.add(played) }
        return octaves
    }

    private func notes(_ played: ClosedRange<UInt8>..., along: CGFloat = 0) -> ClosedRange<UInt8> {
        var octaves = PlayedOctaves()
        for played in played { octaves.add(played) }
        return RollRange.automatic(octaves).notes(along: along)
    }

    @Test("the 88 and 128 keys stay whatever the room")
    func full() {
        for along in [0, 100, 5000] as [CGFloat] {
            #expect(KeyRange.full88.shown(octaves(60...60)).notes(along: along) == 21...108)
            #expect(KeyRange.full128.shown(octaves()).notes(along: along) == 0...127)
        }
        #expect(KeyRange.automatic.shown(octaves(60...60)) == .automatic(octaves(60...60)))
    }

    @Test("automatic: whole octaves, C to B, at least two, that contain what was played")
    func wholeOctaves() {
        #expect(notes() == 48...71)
        #expect(notes(60...60) == 60...83)
        #expect(notes(59...60) == 48...71)
        #expect(notes(50...80) == 48...83)
        #expect(notes(36...36) == 36...59)
        #expect(notes(0...3) == 0...23)
        #expect(notes(125...127) == 108...127)
        #expect(notes(0...127) == 0...127)
    }

    @Test("in more room there are more octaves, alternately above and below, until the keys are at most 110 points long")
    func widens() {
        // 14 keys of the widest, and a little more.
        #expect(notes(60...60, along: 14 * widest) == 60...83)
        #expect(notes(60...60, along: 14 * widest + 1) == 48...83)
        #expect(notes(60...60, along: 21 * widest + 1) == 48...95)
        #expect(notes(60...60, along: 28 * widest + 1) == 36...95)
        // What was played is two octaves already: the next one is above.
        #expect(notes(50...70, along: 14 * widest + 1) == 48...83)
        #expect(notes(along: 14 * widest + 1) == 48...83)
    }

    @Test("it stays within 0...127, and goes on at the other side")
    func edges() {
        #expect(notes(0...3, along: 21 * widest + 1) == 0...47)
        #expect(notes(120...127, along: 28 * widest + 1) == 72...127)
        #expect(notes(60...60, along: 5000) == 0...127)
        #expect(notes(0...127, along: 5000) == 0...127)
    }

    @Test("the keys are never longer than 110 points, unless all 128 are there", arguments: Array(stride(from: 50.0, through: 2000, by: 13)))
    func limit(along: Double) {
        for played in [60...60, 0...0, 127...127, 30...90] as [ClosedRange<UInt8>] {
            let range = notes(played, along: along)
            #expect(range.contains(played.lowerBound) && range.contains(played.upperBound) && range.lowerBound % 12 == 0)
            let width = along / CGFloat(KeyboardLayout.whiteKeys(in: range))
            #expect(width <= widest + 1e-9 || range == 0...127)
            // And no wider than needed: with an octave less they would be longer.
            let octaves = Int(range.upperBound) / 12 - Int(range.lowerBound) / 12 + 1
            let least = Int(played.upperBound) / 12 - Int(played.lowerBound) / 12 + 1
            if octaves > max(2, least) { #expect(along / CGFloat(KeyboardLayout.whiteKeys(in: range) - 7) > widest) }
        }
    }

    @Test("it never shrinks or jumps while notes come, whatever the room", arguments: [0, 260, 426, 598, 876, 1400])
    func grows(along: Double) {
        var state: UInt64 = 7
        func random(_ count: UInt64) -> UInt8 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return UInt8((state >> 33) % count)
        }
        for _ in 0..<200 {
            let first = random(128)
            var played = first...first, octaves = PlayedOctaves()
            octaves.add(played)
            var shown = RollRange.automatic(octaves).notes(along: along)
            for _ in 0..<30 {
                let note = random(128)
                played = min(played.lowerBound, note)...max(played.upperBound, note)
                octaves.add(played)
                let next = RollRange.automatic(octaves).notes(along: along)
                #expect(next.contains(shown.lowerBound) && next.contains(shown.upperBound))
                #expect(next.contains(note))
                if shown.contains(note) { #expect(next == shown) }
                shown = next
            }
        }
    }

    @Test("notes in the same octaves change nothing; after a reset it begins anew")
    func same() {
        #expect(octaves(60...60, 60...71) == octaves(60...60))
        #expect(octaves(60...60, 60...72) != octaves(60...60))
        var reset = octaves(60...60, 48...60)
        reset.add(84...84)
        #expect(reset == octaves(84...84), "less than before")
        reset.add(nil)
        #expect(reset == octaves())
    }
}
