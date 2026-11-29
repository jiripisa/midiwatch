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

    @Test("octaves too narrow for a name have none")
    func crampedOctaves() {
        let frame = CGRect(x: 0, y: 0, width: 150, height: 60)
        let keyboard = KeyboardLayout(range: 0...127, size: frame.size, orientation: .rising)
        #expect(RollLabels.octaves(keyboard, in: frame).isEmpty)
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

    @Test("beat numbers lie on their lines")
    func beats() {
        let lines = [GridLine(time: 10, strength: 1, beat: 1), GridLine(time: 15, strength: 0.4, beat: 2)]
        let roll = CGRect(x: 50, y: 7, width: 100, height: 100)
        let rising = RollLabels.beats(lines, layout(.rising), now: 20, in: roll)
        #expect(rising.map(\.text) == ["1", "2"])
        #expect(rising.map(\.position) == [CGPoint(x: 60, y: 7), CGPoint(x: 60, y: 57)])
        let sideways = RollLabels.beats(lines, layout(.leftToRight), now: 20, in: roll)
        #expect(sideways.map(\.position) == [CGPoint(x: 50, y: 15), CGPoint(x: 100, y: 15)])
    }

    private func labels(_ times: [(time: Double, beat: Int)]) -> [String] {
        let lines = times.map { GridLine(time: $0.time, strength: $0.beat == 1 ? 1 : 0.4, beat: $0.beat) }
        return RollLabels.beats(lines, layout(.leftToRight), now: 20, in: CGRect(x: 0, y: 0, width: 100, height: 100))
            .map { "\($0.text) at \(Int($0.position.x))" }
    }

    /// 10 points per second, from x 0 at 10 s.
    private func beats(every interval: Double) -> [String] {
        labels((0..<9).map { (10 + Double($0) * interval, $0 % 4 + 1) })
    }

    @Test("of crowded beats only those that collide are left out, bars first")
    func crowdedBeats() {
        #expect(beats(every: 1).map { $0.prefix(1) } == ["1", "3", "1", "3", "1"])
        #expect(beats(every: 0.5) == ["1 at 0", "1 at 20", "1 at 40"])
        // The bars are 12 points apart: the last one, and the one before the last but one.
        #expect(beats(every: 0.3) == ["1 at 0", "1 at 24"])
        #expect(beats(every: 2).count == 5 + 4)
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
