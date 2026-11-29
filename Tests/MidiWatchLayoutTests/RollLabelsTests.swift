import CoreGraphics
import Testing
import MidiWatchCore
@testable import MidiWatchLayout

@Suite("RollLabels")
struct RollLabelsTests {

    private static let ranges: [RollRange] = [
        .fixed(KeyboardLayout.full88), .fixed(KeyboardLayout.full128), .automatic(PlayedOctaves(60...60)), .automatic(PlayedOctaves(0...127)),
        .automatic(PlayedOctaves(30...60)), .fixed(48...71),
    ]
    private static let longest = KeyboardLayout.maximumKeyLength, widest = longest * 23.5 / 150

    /// In a view of the height it asks for.
    private func frames(_ range: RollRange, width: CGFloat, _ orientation: RollOrientation = .rising, isRollOpen: Bool = true) -> RollFrames {
        let height = RollFrames.height(width: width, orientation: orientation, isRollOpen: isRollOpen, range: range)
        return RollFrames(size: CGSize(width: width, height: height), orientation: orientation, isRollOpen: isRollOpen, range: range)
    }

    private func isClose(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 1e-6 }

    // MARK: Frames

    @Test("rising: the keyboard is as wide as the section, its length follows, the roll over it has 220 points")
    func risingFrames() {
        let frames = frames(.fixed(KeyboardLayout.full88), width: 520)
        let length = 10 * 150 / 23.5 as CGFloat
        #expect(frames.size.height == (220 + length + RollFrames.glowMargin).rounded(.up))
        #expect(isClose(frames.keys.minX, 0) && isClose(frames.keys.width, 520))
        #expect(frames.keys.minY >= 220 && frames.keys.minY < 221 && isClose(frames.keys.height, length))
        #expect(frames.roll.map { $0.height == frames.keys.minY && $0.minY == 0 && $0.minX == frames.keys.minX && $0.width == frames.keys.width } == true)
        #expect(frames.keyboard.keyWidth == 10)
    }

    @Test("left to right: the keyboard is as high as the roll, its width follows, the roll takes the rest")
    func sidewaysFrames() throws {
        let frames = frames(.fixed(KeyboardLayout.full88), width: 500, .leftToRight)
        let length = 5 * 150 / 23.5 as CGFloat
        #expect(frames.size.height == 260)
        #expect(frames.keys.minX == 0 && isClose(frames.keys.width, length) && isClose(frames.keys.minY, 0) && isClose(frames.keys.height, 260))
        let roll = try #require(frames.roll)
        #expect(isClose(roll.minX, length) && isClose(roll.maxX, 500) && roll.minY == frames.keys.minY && roll.height == frames.keys.height)
    }

    @Test("a closed roll is a horizontal keyboard in both views")
    func closedFrames() {
        for range in Self.ranges {
            let one = frames(range, width: 426, .rising, isRollOpen: false), other = frames(range, width: 426, .leftToRight, isRollOpen: false)
            #expect(one == other && one.orientation == .rising && one.roll == nil)
            #expect(isClose(one.keys.width, min(426, one.keys.width)) && one.keys.minY == 0)
            #expect(one.size.height - one.keys.height >= RollFrames.glowMargin)
        }
    }

    @Test(
        "the keyboard never stretches, whatever the room; its keys are at most 110 points long", arguments: ranges,
        [CGSize(width: 4, height: 4), CGSize(width: 400, height: 90), CGSize(width: 90, height: 400), CGSize(width: 3000, height: 300), CGSize(width: 876, height: 900)]
    )
    func neverStretches(range: RollRange, size: CGSize) {
        for orientation in RollOrientation.allCases {
            for isRollOpen in [true, false] {
                let frames = RollFrames(size: size, orientation: orientation, isRollOpen: isRollOpen, range: range)
                let keyboard = frames.keyboard
                #expect(isClose(keyboard.size.width, frames.keys.width) && isClose(keyboard.size.height, frames.keys.height))
                #expect(CGRect(origin: .zero, size: size).insetBy(dx: -1e-6, dy: -1e-6).contains(frames.keys))
                #expect(keyboard.keyWidth >= 0 && keyboard.keyWidth <= Self.widest + 1e-9)
                if let roll = frames.roll { #expect(roll.width >= 0 && roll.height >= 0) }
            }
        }
    }

    @Test("in a very wide panel keyboard and roll are centred", arguments: [KeyboardLayout.full88, KeyboardLayout.full128])
    func centred(notes: ClosedRange<UInt8>) throws {
        let frames = frames(.fixed(notes), width: 2000)
        #expect(isClose(frames.keys.height, 110) && isClose(frames.keys.midX, 1000))
        #expect(isClose(frames.keys.width, Self.widest * CGFloat(KeyboardLayout.whiteKeys(in: notes))))
        let roll = try #require(frames.roll)
        #expect(roll.minX == frames.keys.minX && roll.width == frames.keys.width)
        #expect(self.frames(.fixed(notes), width: 2000, isRollOpen: false).keys.minX == frames.keys.minX)
    }

    @Test("the keyboard is as wide as its section at every width, also when the view is rounded", arguments: ranges)
    func roundedViews(range: RollRange) {
        for width in stride(from: 300, through: 1250, by: 0.25) {
            for isRollOpen in [true, false] {
                // Whole points, so that nothing is rounded again.
                let size = RollFrames.size(width: width, orientation: .rising, isRollOpen: isRollOpen, range: range)
                #expect(size.width == width.rounded(.down) && size.height == size.height.rounded())
                // Should it be rounded all the same, the keys do not shrink.
                for dy in [0, -0.5, -1, 1] as [CGFloat] {
                    let frames = RollFrames(size: CGSize(width: size.width, height: size.height + dy), orientation: .rising, isRollOpen: isRollOpen, range: range)
                    let full = min(size.width, CGFloat(KeyboardLayout.whiteKeys(in: frames.keyboard.noteRange)) * Self.widest)
                    #expect(isClose(frames.keys.width, full), "\(frames.keys.width) of \(full)")
                    #expect(frames.size.height - frames.keys.maxY >= 7 - 1e-6, "the margin gives way, some of it stays")
                }
            }
        }
    }

    @Test("the height depends on the range and the width only, and follows the keys")
    func heights() {
        func height(_ range: RollRange, _ width: CGFloat, _ orientation: RollOrientation, _ isOpen: Bool) -> CGFloat {
            RollFrames.height(width: width, orientation: orientation, isRollOpen: isOpen, range: range)
        }
        #expect(height(.fixed(KeyboardLayout.full88), 520, .rising, true) == (220 + 1500 / 23.5 + 8).rounded(.up))
        #expect(isClose(height(.fixed(KeyboardLayout.full88), 5000, .rising, true), 220 + 110 + 8))
        #expect(height(.fixed(KeyboardLayout.full88), 520, .leftToRight, true) == 260)
        // With names on the keys, and with a row for them below.
        #expect(isClose(height(.automatic(PlayedOctaves(60...60)), 426, .rising, false), 106))
        #expect(height(.fixed(KeyboardLayout.full88), 520, .leftToRight, false) == (1500 / 23.5 + 14).rounded(.up))
        #expect(isClose(height(.fixed(48...71), 0, .rising, true), 228))
        // As asked while SwiftUI looks for the limits.
        #expect(isClose(height(.automatic(PlayedOctaves(60...60)), .infinity, .rising, true), 338))
    }

    // MARK: Names of the octaves

    /// All that names may be in.
    private static let rooms: [(range: RollRange, width: CGFloat, orientation: RollOrientation, isRollOpen: Bool)] = ranges.flatMap { range in
        stride(from: 60, through: 1500, by: 47).flatMap { width in
            [(range, CGFloat(width), .rising, true), (range, CGFloat(width), .leftToRight, true), (range, CGFloat(width), .rising, false)]
        }
    }

    @Test("a name is on the free front part of its own key, or outside of all keys, never cut, never on another name")
    func names() {
        var onKeys = 0, outside = 0
        for room in Self.rooms {
            let frames = frames(room.range, width: room.width, room.orientation, isRollOpen: room.isRollOpen), keyboard = frames.keyboard
            let names = RollLabels.octaves(frames)
            for (index, name) in names.enumerated() {
                #expect(name.note % 12 == 0 && name.text == "C\(Int(name.note) / 12 - 1)")
                let key = keyboard.rect(for: name.note).offsetBy(dx: frames.keys.minX, dy: frames.keys.minY)
                #expect(CGRect(origin: .zero, size: frames.size).contains(name.rect), "\(name) is cut in \(room)")
                if name.isOnKey {
                    onKeys += 1
                    #expect(key.contains(name.rect), "\(name) in \(room)")
                    let black = keyboard.rect(for: name.note + 1).offsetBy(dx: frames.keys.minX, dy: frames.keys.minY)
                    #expect(!black.intersects(name.rect))
                } else {
                    outside += 1
                    #expect(!frames.keys.intersects(name.rect), "\(name) in \(room)")
                    if let roll = frames.roll { #expect(roll.contains(name.rect)) }
                }
                // It is beside its own key, not another.
                let isRising = frames.orientation == .rising
                #expect(isRising ? key.minX <= name.rect.midX && name.rect.midX <= key.maxX : key.minY <= name.rect.midY && name.rect.midY <= key.maxY)
                for other in names[(index + 1)...] { #expect(!other.rect.insetBy(dx: -1, dy: -1).intersects(name.rect)) }
            }
        }
        #expect(onKeys > 100 && outside > 100)
    }

    private func texts(_ range: RollRange, width: CGFloat, _ orientation: RollOrientation, isRollOpen: Bool = true) -> [String] {
        RollLabels.octaves(frames(range, width: width, orientation, isRollOpen: isRollOpen)).map { $0.text + ($0.isOnKey ? "" : " outside") }
    }

    @Test("which names there are, and where; note 60 is C4")
    func places() {
        let one = RollRange.automatic(PlayedOctaves(60...60)), wide = RollRange.automatic(PlayedOctaves(24...107))
        // Keys of 15, 12 and 5 points.
        #expect(texts(one, width: 426, .rising) == ["C3", "C4", "C5", "C6"])
        #expect(texts(one, width: 426, .leftToRight) == ["C3", "C4", "C5"])
        #expect(texts(wide, width: 426, .leftToRight) == (1...7).map { "C\($0) outside" })
        #expect(texts(wide, width: 426, .rising) == (1...7).map { "C\($0) outside" })
        #expect(texts(.fixed(KeyboardLayout.full88), width: 426, .rising) == (1...8).map { "C\($0) outside" })
        #expect(texts(.fixed(KeyboardLayout.full88), width: 426, .rising, isRollOpen: false) == (1...8).map { "C\($0) outside" })
        #expect(texts(.fixed(KeyboardLayout.full88), width: 426, .leftToRight) == (1...7).map { "C\($0) outside" }, "C8 would be among the beat numbers")
        #expect(texts(.fixed(KeyboardLayout.full128), width: 426, .rising).count == 10)
        #expect(texts(one, width: 426, .leftToRight, isRollOpen: false) == ["C3", "C4", "C5", "C6"])
    }

    @Test("crowded names are thinned evenly, C4 stays")
    func thinnedNames() {
        #expect(texts(.fixed(KeyboardLayout.full128), width: 120, .rising) == ["C0", "C2", "C4", "C6", "C8"].map { $0 + " outside" })
    }

    @Test("no names without room", arguments: RollOrientation.allCases)
    func noSize(orientation: RollOrientation) {
        for size in [CGSize.zero, CGSize(width: 3, height: 3)] {
            #expect(RollLabels.octaves(RollFrames(size: size, orientation: orientation, isRollOpen: true, range: Self.ranges[0])).isEmpty)
        }
    }

    @Test("a beat number never lies on a name", arguments: ranges, RollOrientation.allCases)
    func beatsAndNames(range: RollRange, orientation: RollOrientation) {
        for width in [426, 598, 876] as [CGFloat] {
            let frames = frames(range, width: width, orientation), roll = frames.roll!
            let layout = RollLayout(keyboard: frames.keyboard, size: roll.size, window: 8), names = RollLabels.octaves(frames)
            for step in 0..<480 {
                let line = GridLine(time: 12 + Double(step) / 60, strength: 1, beat: 1)
                for beat in RollLabels.beats([line], layout, now: 20, in: roll, names: names) {
                    let rect = CGRect(x: beat.position.x - 4, y: beat.position.y - 6, width: 8, height: 12)
                    for name in names { #expect(!name.rect.intersects(rect), "\(name) and \(beat)") }
                }
            }
        }
    }

    // MARK: Beats

    private func layout(_ orientation: RollOrientation) -> RollLayout {
        RollLayout(
            keyboard: KeyboardLayout(range: 60...71, keyWidth: 100 / 7, orientation: orientation), size: CGSize(width: 100, height: 100), window: 10
        )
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
        let layout = RollLayout(keyboard: KeyboardLayout(range: 48...71, keyWidth: 10, orientation: roll.orientation), size: size, window: roll.window)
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

    @Test("in a roll that fills a beat number is between the first note and now, and stays where it is")
    func fillingBeats() {
        let keyboard = KeyboardLayout(range: 48...71, keyWidth: 10, orientation: .leftToRight), size = CGSize(width: 400, height: 260)
        let layout = RollLayout(keyboard: keyboard, size: size, window: 8, origin: 20.2)
        var clock = ClockTracker()
        clock.start(at: 0)
        for tick in 0...(48 * 40) { clock.tick(at: Double(tick) / 48) }
        var places: [String: [CGFloat]] = [:]
        for frame in 0..<480 {
            let now = 20.2 + Double(frame) / 60
            let lines = BeatGrid.lines(clock: clock, window: 8, now: now)
            let labels = RollLabels.beats(lines, layout, now: now, in: CGRect(x: 60, y: 0, width: 400, height: 260))
            for label in labels {
                #expect(label.position.x >= 60 && label.position.x <= 60 + layout.offset(of: now, now: now) - 4 + 0.001)
            }
            let current = labels.map(\.position.x)
            if let before = places["x"] {
                #expect(current.count >= before.count && zip(current, before).allSatisfy { abs($0 - $1) < 0.001 }, "\(now)")
            }
            places["x"] = current
        }
        #expect((places["x"] ?? []).count >= 14)
    }
}
