import CoreGraphics
import Testing
import MidiWatchCore
@testable import MidiWatchLayout

@Suite("RollLabels")
struct RollLabelsTests {

    @Test("rising: the keys are at the bottom above the glow margin, the roll over them")
    func risingFrames() {
        let frames = RollFrames(size: CGSize(width: 300, height: 200), orientation: .rising, isRollOpen: true, keyLength: 60)
        #expect(frames.keys == CGRect(x: 0, y: 132, width: 300, height: 60))
        #expect(frames.roll == CGRect(x: 0, y: 0, width: 300, height: 132))
    }

    @Test("left to right: the keys are on the left, the roll fills the rest")
    func sidewaysFrames() {
        let frames = RollFrames(size: CGSize(width: 300, height: 200), orientation: .leftToRight, isRollOpen: true, keyLength: 50)
        #expect(frames.keys == CGRect(x: 0, y: 0, width: 50, height: 200))
        #expect(frames.roll == CGRect(x: 50, y: 0, width: 250, height: 200))
    }

    @Test("a closed roll leaves everything to the keys", arguments: RollOrientation.allCases)
    func closedFrames(orientation: RollOrientation) {
        let frames = RollFrames(size: CGSize(width: 300, height: 80), orientation: orientation, isRollOpen: false, keyLength: 50)
        #expect(frames.roll == nil)
        #expect(frames.keys == CGRect(x: 0, y: 0, width: 300, height: orientation == .rising ? 72 : 80))
    }

    @Test("too little room never gives a negative size", arguments: RollOrientation.allCases)
    func tinyFrames(orientation: RollOrientation) throws {
        let frames = RollFrames(size: CGSize(width: 4, height: 4), orientation: orientation, isRollOpen: true, keyLength: 50)
        let roll = try #require(frames.roll)
        #expect(frames.keys.size.width >= 0 && frames.keys.size.height >= 0)
        #expect(roll.size.width >= 0 && roll.size.height >= 0)
    }

    @Test("every C in the range is named, 60 is C4")
    func octaves() {
        let frame = CGRect(x: 5, y: 100, width: 140, height: 60)
        let keyboard = KeyboardLayout(range: 48...71, size: frame.size, orientation: .rising)
        let labels = RollLabels.octaves(keyboard, in: frame)
        #expect(labels.map(\.text) == ["C3", "C4"])
        #expect(labels.map(\.position) == [CGPoint(x: 10, y: 150), CGPoint(x: 80, y: 150)])
    }

    @Test("left to right the names are at the keys' roll end, low ones at the bottom")
    func octavesSideways() {
        let frame = CGRect(x: 0, y: 0, width: 60, height: 140)
        let keyboard = KeyboardLayout(range: 48...71, size: frame.size, orientation: .leftToRight)
        #expect(RollLabels.octaves(keyboard, in: frame).map(\.position) == [CGPoint(x: 48, y: 135), CGPoint(x: 48, y: 65)])
    }

    private func octaves(_ range: ClosedRange<UInt8>, _ length: CGFloat, _ orientation: RollOrientation) -> [String] {
        let size = orientation == .rising ? CGSize(width: length, height: 60) : CGSize(width: 72, height: length)
        let keyboard = KeyboardLayout(range: range, size: size, orientation: orientation)
        return RollLabels.octaves(keyboard, in: CGRect(origin: .zero, size: size)).map(\.text)
    }

    @Test("crowded names are thinned evenly, C4 stays")
    func thinnedOctaves() {
        // 88 keys, 260 pt high: an octave is 35 pt, a key 5 pt.
        #expect(octaves(21...108, 260, .leftToRight) == ["C2", "C4", "C6"])
        #expect(octaves(0...127, 260, .leftToRight) == ["C0", "C2", "C4", "C6", "C8"])
        #expect(octaves(48...71, 260, .leftToRight) == ["C3", "C4"])
        #expect(octaves(36...83, 260, .leftToRight) == ["C2", "C3", "C4", "C5"], "keys of 9 pt")
        #expect(octaves(0...127, 396, .rising) == ["C0", "C1", "C2", "C3", "C4", "C5", "C6", "C7", "C8", "C9"], "the lowest key is at the edge")
        #expect(octaves(0...127, 150, .rising) == ["C0", "C2", "C4", "C6", "C8"])
        #expect(octaves(60...71, 100, .rising) == ["C4"])
        #expect(octaves(60...71, 0, .rising) == [])
    }

    @Test("a name that the edge would cut is left out")
    func cutOctaves() {
        // C8 is the highest of 88 keys, a key of 3 pt.
        #expect(octaves(21...108, 150, .leftToRight).last != "C8")
        #expect(octaves(48...71, 260, .leftToRight).first == "C3")
    }

    private func layout(_ orientation: RollOrientation) -> RollLayout {
        RollLayout(range: 60...71, size: CGSize(width: 100, height: 100), orientation: orientation, window: 10)
    }

    @Test("a time's place in the roll")
    func offsets() {
        #expect(layout(.rising).offset(of: 20, now: 20) == 100)
        #expect(layout(.rising).offset(of: 15, now: 20) == 50)
        #expect(layout(.leftToRight).offset(of: 10, now: 20) == 0)
    }

    @Test("beat numbers lie beside their lines, rising above them, left to right at their right")
    func beats() {
        let lines = [GridLine(time: 12, strength: 1, beat: 1), GridLine(time: 15, strength: 0.4, beat: 2)]
        let roll = CGRect(x: 50, y: 7, width: 100, height: 100)
        let rising = RollLabels.beats(lines, layout(.rising), now: 20, in: roll)
        #expect(rising.map(\.text) == ["1", "2"])
        #expect(rising.map(\.position) == [CGPoint(x: 60, y: 18), CGPoint(x: 60, y: 48)])
        let sideways = RollLabels.beats(lines, layout(.leftToRight), now: 20, in: roll)
        #expect(sideways.map(\.position) == [CGPoint(x: 77, y: 15), CGPoint(x: 107, y: 15)])
    }

    @Test("a number without room beside its line is left out")
    func beatsAtTheEdge() {
        let lines = [GridLine(time: 11, strength: 1, beat: 1), GridLine(time: 19.5, strength: 1, beat: 3)]
        let roll = CGRect(x: 0, y: 0, width: 100, height: 100)
        // 10 points from the top: too close. And 5 points from the right edge.
        #expect(RollLabels.beats(lines, layout(.rising), now: 20, in: roll).map(\.text) == ["3"])
        #expect(RollLabels.beats(lines, layout(.leftToRight), now: 20, in: roll).map(\.text) == ["1"])
    }

    private func labels(_ times: [(time: Double, beat: Int)]) -> [String] {
        let lines = times.enumerated().map { index, line in
            GridLine(time: line.time, strength: line.beat == 1 ? 1 : 0.4, beat: line.beat, index: index)
        }
        return RollLabels.beats(lines, layout(.leftToRight), now: 20, in: CGRect(x: 0, y: 0, width: 100, height: 100))
            .map { "\($0.text) at \(Int($0.position.x - RollLabels.beatGap))" }
    }

    /// 10 points per second, from x 0 at 10 s.
    private func beats(every interval: Double) -> [String] {
        labels((0..<9).map { (10 + Double($0) * interval, $0 % 4 + 1) })
    }

    @Test("of crowded beats every second one has a number, or only the bars, or every second bar")
    func crowdedBeats() {
        #expect(beats(every: 1).map { $0.prefix(1) } == ["1", "3", "1", "3", "1"])
        #expect(beats(every: 0.5) == ["1 at 0", "1 at 20", "1 at 40"])
        // The bars are 12 points apart.
        #expect(beats(every: 0.3) == ["1 at 0", "1 at 24"])
        #expect(beats(every: 2) == ["1 at 0", "2 at 20", "3 at 40", "4 at 60", "1 at 80"])
    }

    struct Roll: Sendable {
        let orientation: RollOrientation
        let extent: Double
        let window: Double
        let tempo: Double
    }

    private static let rolls = [
        // The default view, where a beat has 13.75 points; a beat of 16.0; only bars; every second and every fourth bar.
        Roll(orientation: .rising, extent: 220, window: 8, tempo: 120), Roll(orientation: .rising, extent: 220, window: 8, tempo: 103.125),
        Roll(orientation: .rising, extent: 220, window: 16, tempo: 120), Roll(orientation: .rising, extent: 220, window: 32, tempo: 120),
        Roll(orientation: .rising, extent: 220, window: 32, tempo: 300), Roll(orientation: .leftToRight, extent: 330, window: 8, tempo: 174),
        Roll(orientation: .leftToRight, extent: 330, window: 2, tempo: 60), Roll(orientation: .leftToRight, extent: 330, window: 32, tempo: 90),
    ]

    @Test("at a steady tempo no number vanishes or comes back while its line is in view", arguments: rolls, [0, 0.0004])
    func steadyNumbers(roll: Roll, jitter: Double) {
        let isRising = roll.orientation == .rising
        let size = isRising ? CGSize(width: 400, height: roll.extent) : CGSize(width: roll.extent, height: 260)
        let layout = RollLayout(range: 48...71, size: size, orientation: roll.orientation, window: roll.window)
        var clock = ClockTracker(), tick = 0
        clock.start(at: 0)
        // Some beats into a chunk of the clock's history, and over its end.
        func advance(to now: Double) {
            while true {
                let time = Double(tick) * 60 / roll.tempo / 24 + (tick * 7919 % 13 < 6 ? jitter : -jitter)
                guard time <= now else { return }
                clock.tick(at: time)
                tick += 1
            }
        }
        advance(to: 500 * 60 / roll.tempo)
        var shown: [Double: Bool] = [:], numbers = Set<String>()
        let from = 500 * 60 / roll.tempo
        for frame in 0..<(60 * 20) {
            let now = from + Double(frame) / 60
            advance(to: now)
            let lines = BeatGrid.lines(clock: clock, window: roll.window, now: now)
            let labels = RollLabels.beats(lines, layout, now: now, in: CGRect(origin: .zero, size: size))
            numbers.formUnion(labels.map(\.text))
            for line in lines {
                let offset = layout.offset(of: line.time, now: now)
                // With room for a number.
                let place = isRising ? offset - 9 : offset + 7
                guard isRising ? place >= 6 : place <= roll.extent - 4 else { continue }
                let isShown = labels.contains { abs((isRising ? $0.position.y : $0.position.x) - place) < 0.001 }
                #expect(shown[line.time] ?? isShown == isShown, "the number of \(line.time) at \(now)")
                shown[line.time] = isShown
            }
        }
        #expect(numbers.contains("1") && shown.values.contains(true))
    }

    @Test("the beat before a Start gives way to the bar after it, the other numbers stay")
    func start() {
        #expect(labels([(11, 1), (13, 2), (15, 3), (16, 1), (18, 2)])
            == ["1 at 10", "2 at 30", "1 at 60", "2 at 80"])
    }

    @Test("a bar wins also over a later beat, the later of two bars, and the later of two beats")
    func priority() {
        #expect(labels([(12, 1), (13, 2)]) == ["1 at 20"])
        #expect(labels([(12, 1), (13, 1)]) == ["1 at 30"])
        #expect(labels([(12, 2), (13, 3)]) == ["3 at 30"])
        // Exactly 16 points are enough.
        #expect(labels([(12, 2), (13.6, 3)]).count == 2)
    }

    @Test("seconds have no numbers")
    func seconds() {
        let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        #expect(RollLabels.beats([GridLine(time: 12, strength: 1)], layout(.rising), now: 20, in: frame).isEmpty)
    }

    @Test("the lines of a clock know their beat in the bar, also where no bar line is in the window")
    func beatNumbers() {
        var clock = ClockTracker()
        clock.start(at: 0)
        for i in 0...(24 * 12) { clock.tick(at: Double(i) / 24) }  // 60 BPM
        #expect(BeatGrid.lines(clock: clock, window: 6, now: 12).map(\.beat) == [3, 4, 1, 2, 3, 4, 1])
        #expect(BeatGrid.lines(clock: clock, window: 2, now: 11.5).map(\.beat) == [3, 4])
        #expect(BeatGrid.lines(clock: nil, window: 4, now: 4).allSatisfy { $0.beat == nil })
    }
}
