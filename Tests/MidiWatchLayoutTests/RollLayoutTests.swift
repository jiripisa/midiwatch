import CoreGraphics
import Testing
import MidiWatchCore
@testable import MidiWatchLayout

@Suite("RollLayout")
struct RollLayoutTests {

    private let ch0 = ChannelKey(group: 0, channel: 0)
    private let ch1 = ChannelKey(group: 0, channel: 1)

    /// 70 wide (7 white keys of 10), 100 tall, 10 seconds: 10 points per second.
    private func rising(window: Double = 10) -> RollLayout {
        RollLayout(keyboard: KeyboardLayout(range: 60...71, keyWidth: 10, orientation: .rising), size: CGSize(width: 70, height: 100), window: window)
    }

    private func sideways(window: Double = 10) -> RollLayout {
        RollLayout(keyboard: KeyboardLayout(range: 60...71, keyWidth: 10, orientation: .leftToRight), size: CGSize(width: 100, height: 70), window: window)
    }

    @Test("the window is clamped to 2...32 seconds")
    func windowClamp() {
        #expect(rising(window: 0.5).window == 2)
        #expect(rising(window: 8).window == 8)
        #expect(rising(window: 100).window == 32)
    }

    @Test("rising: a held note touches the keys and has no end")
    func risingHeld() {
        let span = NoteSpan(note: 60, channel: ch0, velocity: 0.5, start: 7, end: nil)
        let t = rising().trails(spans: [span], now: 10)
        #expect(t.count == 1)
        // Three seconds old: 30 points, from the bottom edge (the keys) upward.
        #expect(t[0].rect == CGRect(x: 0, y: 70, width: 10, height: 30))
        #expect(t[0].channel == ch0)
        #expect(t[0].note == 60)
        #expect(t[0].isHeld)
    }

    @Test("rising: a finished note has detached from the keys by the time since its note off")
    func risingFinished() {
        let span = NoteSpan(note: 62, channel: ch0, velocity: 1, start: 4, end: 7)
        let t = rising().trails(spans: [span], now: 10)
        // Far end 6 s old (60 points), near end 3 s old (30 points): y 40...70.
        #expect(t[0].rect == CGRect(x: 10, y: 40, width: 10, height: 30))
        #expect(!t[0].isHeld)
    }

    @Test("rising: trail length is proportional to the gate")
    func gateProportional() {
        let a = NoteSpan(note: 60, channel: ch0, velocity: 1, start: 1, end: 2)
        let b = NoteSpan(note: 62, channel: ch0, velocity: 1, start: 1, end: 3)
        let t = rising().trails(spans: [a, b], now: 5)
        #expect(t[0].rect.height == 10)
        #expect(t[1].rect.height == 20)
    }

    @Test("left to right: now is at the right edge, older to the left, pitch aligned with the key rects")
    func sidewaysGeometry() {
        let layout = sideways()
        let held = NoteSpan(note: 60, channel: ch0, velocity: 1, start: 7, end: nil)
        let done = NoteSpan(note: 71, channel: ch0, velocity: 1, start: 4, end: 7)
        let t = layout.trails(spans: [held, done], now: 10)
        #expect(t[0].rect == CGRect(x: 70, y: 60, width: 30, height: 10))
        #expect(t[1].rect == CGRect(x: 40, y: 0, width: 30, height: 10))
        let keys = KeyboardLayout(range: 60...71, keyWidth: 10, orientation: .leftToRight)
        #expect(t[0].rect.minY == keys.rect(for: 60).minY)
        #expect(t[0].rect.height == keys.rect(for: 60).height)
    }

    @Test("lanes follow the key's own extent, black keys narrower")
    func lanes() {
        let span = NoteSpan(note: 61, channel: ch0, velocity: 1, start: 9, end: nil)
        let t = rising().trails(spans: [span], now: 10)
        // C# begins where C's tail ends, left of the middle between C and D.
        let black = 10 * 13.7 / 23.5, tail = 10 - 2 * black / 3
        #expect(abs(t[0].rect.minX - tail) < 1e-9 && abs(t[0].rect.width - black) < 1e-9)
        #expect(t[0].rect.minY == 90 && t[0].rect.height == 10)
    }

    @Test("every lane is the extent of its key", arguments: RollOrientation.allCases)
    func allLanes(orientation: RollOrientation) {
        let layout = orientation == .rising ? rising() : sideways()
        for note in 60...71 as ClosedRange<UInt8> {
            let key = layout.keyboard.rect(for: note)
            let trail = layout.trails(spans: [NoteSpan(note: note, channel: ch0, velocity: 1, start: 9, end: nil)], now: 10)[0].rect
            #expect(orientation == .rising
                ? trail.minX == key.minX && trail.width == key.width : trail.minY == key.minY && trail.height == key.height)
        }
    }

    @Test("output order draws black keys after white keys")
    func order() {
        let black = NoteSpan(note: 61, channel: ch0, velocity: 1, start: 9, end: nil)
        let white = NoteSpan(note: 60, channel: ch0, velocity: 1, start: 9, end: nil)
        let t = rising().trails(spans: [black, white], now: 10)
        #expect(t.map(\.note) == [60, 61])
    }

    @Test("brightness rises strictly with the velocity, from a floor of 0.2 to 1")
    func brightness() {
        let spans = [
            NoteSpan(note: 60, channel: ch0, velocity: 0.8, start: 9, end: nil),
            NoteSpan(note: 62, channel: ch0, velocity: 0.05, start: 9, end: nil),
            NoteSpan(note: 64, channel: ch0, velocity: 1.5, start: 9, end: nil),
        ]
        let t = rising().trails(spans: spans, now: 10)
        #expect(t[1].brightness > 0.2 && t[1].brightness < t[0].brightness && t[2].brightness == 1)
        let all = (0...127).map { NoteSpan(note: 60, channel: ch0, velocity: Double($0) / 127, start: Double($0) * 0.05, end: Double($0) * 0.05 + 0.01) }
        let rising = self.rising().trails(spans: all, now: 8).map(\.brightness)
        #expect(rising.first == 0.2 && rising.last == 1 && zip(rising, rising.dropFirst()).allSatisfy { $0 < $1 })
    }

    @Test("two notes of one key that touch in time have a gap between them; with a pause they keep their ends", arguments: RollOrientation.allCases)
    func touching(orientation: RollOrientation) {
        let layout = orientation == .rising ? rising() : sideways()
        func gap(_ pause: Double, channel: ChannelKey = ChannelKey(group: 0, channel: 0), length: Double = 2) -> (gap: CGFloat, first: CGFloat) {
            let t = layout.trails(spans: [
                NoteSpan(note: 60, channel: ch0, velocity: 1, start: 4, end: 4 + length),
                NoteSpan(note: 60, channel: channel, velocity: 1, start: 4 + length + pause, end: nil),
            ], now: 10)
            return orientation == .rising ? (t[1].rect.minY - t[0].rect.maxY, t[0].rect.height) : (t[1].rect.minX - t[0].rect.maxX, t[0].rect.width)
        }
        // 10 points per second.
        #expect(abs(gap(0).gap - 1) < 1e-9 && abs(gap(0).first - 19) < 1e-9)
        #expect(abs(gap(0.05).gap - 1) < 1e-9)
        #expect(abs(gap(0.1).gap - 1) < 1e-9 && abs(gap(0.1).first - 20) < 1e-9)
        #expect(abs(gap(0.5).gap - 5) < 1e-9 && abs(gap(0.5).first - 20) < 1e-9)
        #expect(abs(gap(0, channel: ch1).gap - 1) < 1e-9)
        // What has no length at all is 2 points long, like any short note; it does not give way to itself.
        let none = layout.trails(spans: [NoteSpan(note: 60, channel: ch0, velocity: 1, start: 4, end: 4)], now: 10)[0].rect
        #expect(abs((orientation == .rising ? none.height : none.width) - 2) < 1e-9)
        // What is very short keeps half of its length.
        #expect(gap(0, length: 0.1).first >= 0.5)
    }

    @Test("trails are clipped to the roll area")
    func clipping() {
        let span = NoteSpan(note: 60, channel: ch0, velocity: 1, start: -5, end: nil)
        let t = rising().trails(spans: [span], now: 10)
        #expect(t[0].rect == CGRect(x: 0, y: 0, width: 10, height: 100))
        let side = sideways().trails(spans: [span], now: 10)
        #expect(side[0].rect == CGRect(x: 0, y: 60, width: 100, height: 10))
    }

    @Test("trails entirely outside the window or the range are omitted")
    func omitted() {
        let old = NoteSpan(note: 60, channel: ch0, velocity: 1, start: 0, end: 1)
        let off = NoteSpan(note: 30, channel: ch0, velocity: 1, start: 9, end: nil)
        let ok = NoteSpan(note: 60, channel: ch0, velocity: 1, start: 0, end: 2)
        #expect(rising().trails(spans: [old, off], now: 11.5).isEmpty)
        #expect(rising().trails(spans: [ok], now: 11.5).count == 1)
    }

    @Test("a trail is at least 2 points long")
    func minimumLength() {
        let blip = NoteSpan(note: 60, channel: ch0, velocity: 1, start: 9, end: 9.01)
        let t = rising().trails(spans: [blip], now: 10)
        #expect(t[0].rect.height == 2)
        #expect(abs(t[0].rect.maxY - 90.1) < 1e-9)  // the near end stays where the note off put it
        let zero = NoteSpan(note: 60, channel: ch0, velocity: 1, start: 10, end: nil)
        #expect(rising().trails(spans: [zero], now: 10)[0].rect == CGRect(x: 0, y: 98, width: 10, height: 2))
    }

    @Test("channels sounding together on one note share the lane side by side")
    func sharedLane() {
        let a = NoteSpan(note: 60, channel: ch1, velocity: 1, start: 6, end: 9)
        let b = NoteSpan(note: 60, channel: ch0, velocity: 1, start: 7, end: nil)
        let t = rising().trails(spans: [a, b], now: 10)
        #expect(t[0].channel == ch1)
        #expect(t[0].rect.minX == 5 && t[0].rect.width == 5)
        #expect(t[1].channel == ch0)
        #expect(t[1].rect.minX == 0 && t[1].rect.width == 5)
    }

    @Test("channels that do not overlap in time take the full lane, as do repeated notes on one channel")
    func fullLane() {
        let a = NoteSpan(note: 60, channel: ch0, velocity: 1, start: 1, end: 2)
        let b = NoteSpan(note: 60, channel: ch1, velocity: 1, start: 3, end: 4)
        let c = NoteSpan(note: 60, channel: ch0, velocity: 1, start: 3.5, end: 5)
        let t = rising().trails(spans: [a, b], now: 6)
        #expect(t.allSatisfy { $0.rect.width == 10 })
        let same = rising().trails(spans: [b, c], now: 6)
        #expect(same[0].rect.width == 5 && same[1].rect.width == 5)
        let own = rising().trails(spans: [a, c], now: 6)
        #expect(own.allSatisfy { $0.rect.width == 10 })
    }

    @Test("overlap outside the visible window does not split the lane")
    func overlapOutsideWindow() {
        let a = NoteSpan(note: 60, channel: ch0, velocity: 1, start: -10, end: 1)
        let b = NoteSpan(note: 60, channel: ch1, velocity: 1, start: -5, end: 2)
        // Window 10 s at now = 12 covers 2...12: both ended at or before 2, so only b touches it.
        let t = rising().trails(spans: [a, b], now: 12)
        #expect(t.allSatisfy { $0.rect.width == 10 })
    }

    @Test("sub-lanes on a vertical roll divide the height")
    func sharedLaneSideways() {
        let a = NoteSpan(note: 60, channel: ch0, velocity: 1, start: 6, end: nil)
        let b = NoteSpan(note: 60, channel: ch1, velocity: 1, start: 6, end: nil)
        let t = sideways().trails(spans: [a, b], now: 10)
        #expect(t[0].rect.minY == 65 && t[0].rect.height == 5)
        #expect(t[1].rect.minY == 60 && t[1].rect.height == 5)
    }

    @Test("a roll of 2,000 spans lays out quickly")
    func volume() {
        var spans: [NoteSpan] = []
        for i in 0..<2000 {
            spans.append(NoteSpan(note: UInt8(60 + i % 12), channel: ChannelKey(group: 0, channel: UInt8(i % 4)),
                                  velocity: 0.7, start: Double(i) * 0.004, end: Double(i) * 0.004 + 0.3))
        }
        let t = rising().trails(spans: spans, now: 8)
        #expect(!t.isEmpty)
    }

    private func overlapsInBothAxes(_ a: CGRect, _ b: CGRect) -> Bool {
        a.minX < b.maxX - 1e-9 && b.minX < a.maxX - 1e-9 && a.minY < b.maxY - 1e-9 && b.minY < a.maxY - 1e-9
    }

    @Test("a chain of overlapping channels on one note never draws over itself")
    func chain() {
        let ch2 = ChannelKey(group: 0, channel: 2)
        let spans = [
            NoteSpan(note: 60, channel: ch0, velocity: 1, start: 0, end: 1),
            NoteSpan(note: 60, channel: ch1, velocity: 1, start: 0.5, end: 1.5),
            NoteSpan(note: 60, channel: ch2, velocity: 1, start: 1.2, end: 2),
        ]
        let t = rising().trails(spans: spans, now: 3)
        #expect(t.count == 3)
        for a in t { #expect(abs(a.rect.width - 10.0 / 3) < 1e-9) }
        for (i, a) in t.enumerated() {
            for b in t[(i + 1)...] { #expect(!overlapsInBothAxes(a.rect, b.rect)) }
        }
        #expect(t.map(\.rect.minX).map { ($0 / (10.0 / 3)).rounded() } == [0, 1, 2])
    }

    @Test("20 spans trilling on one note across three channels keep to their own lanes")
    func trill() {
        let channels = (0..<3).map { ChannelKey(group: 0, channel: UInt8($0)) }
        let spans = (0..<20).map { i in
            NoteSpan(note: 60, channel: channels[i % 3], velocity: 1, start: Double(i) * 0.3, end: Double(i) * 0.3 + 0.5)
        }
        let t = rising(window: 8).trails(spans: spans, now: 7)
        #expect(t.count == 20)
        #expect(t.allSatisfy { abs($0.rect.width - 10.0 / 3) < 1e-9 })
        for (i, a) in t.enumerated() {
            for b in t[(i + 1)...] { #expect(!overlapsInBothAxes(a.rect, b.rect)) }
        }
    }

    @Test("a cluster that ends and a new one that starts without overlap get the full lane again")
    func clustersSeparate() {
        let spans = [
            NoteSpan(note: 60, channel: ch0, velocity: 1, start: 0, end: 1),
            NoteSpan(note: 60, channel: ch1, velocity: 1, start: 0.5, end: 1.5),
            NoteSpan(note: 60, channel: ch1, velocity: 1, start: 2, end: 3),
        ]
        let t = rising().trails(spans: spans, now: 4)
        #expect(t[0].rect.width == 5 && t[1].rect.width == 5)
        #expect(t[2].rect.width == 10)
    }

    @Test("one channel alone in a cluster takes the full lane even with several spans")
    func oneChannelCluster() {
        let spans = [
            NoteSpan(note: 60, channel: ch0, velocity: 1, start: 0, end: 1),
            NoteSpan(note: 60, channel: ch0, velocity: 1, start: 0.5, end: 1.5),
        ]
        #expect(rising().trails(spans: spans, now: 3).allSatisfy { $0.rect.width == 10 })
    }

    @Test("a worst case of 2,000 spans on one note stays linear and correct")
    func worstCase() {
        let channels = (0..<3).map { ChannelKey(group: 0, channel: UInt8($0)) }
        // Every span overlaps its neighbours: one cluster of 2,000 spans.
        let spans = (0..<2000).map { i in
            NoteSpan(note: 60, channel: channels[i % 3], velocity: 1, start: Double(i) * 0.004, end: Double(i) * 0.004 + 1)
        }
        var examined = 0
        let t = rising(window: 32).layout(spans: spans, now: 9, examined: &examined)
        #expect(examined <= 4 * spans.count)
        #expect(t.count == 2000)
        #expect(t.allSatisfy { abs($0.rect.width - 10.0 / 3) < 1e-9 })
        for trail in t {
            #expect(abs(trail.rect.minX - 10.0 / 3 * Double(trail.channel.channel)) < 1e-9)
        }
    }

    @Test("a span that starts after now is dropped")
    func future() {
        let span = NoteSpan(note: 60, channel: ch0, velocity: 1, start: 11, end: nil)
        #expect(rising().trails(spans: [span], now: 10).isEmpty)
    }

    // MARK: Filling

    /// 10 points per second; the first note was at 20 s.
    private func filling(_ orientation: RollOrientation = .leftToRight, window: Double = 10, origin: Double? = 20) -> RollLayout {
        RollLayout(
            keyboard: KeyboardLayout(range: 60...71, keyWidth: 10, orientation: orientation),
            size: orientation == .rising ? CGSize(width: 70, height: 100) : CGSize(width: 100, height: 70), window: window, origin: origin
        )
    }

    @Test("left to right, the first note is at the keys and now moves away from them, until the window is full")
    func fillingOffsets() {
        let layout = filling()
        #expect(layout.start(now: 20) == 20 && layout.offset(of: 20, now: 20) == 0)
        #expect(layout.offset(of: 20, now: 25) == 0 && layout.offset(of: 25, now: 25) == 50 && layout.offset(of: 22, now: 25) == 20)
        #expect(layout.isFilling(now: 25) && layout.isFilling(now: 29.9) && !layout.isFilling(now: 30) && !layout.isFilling(now: 40))
        // Both formulas agree at the change.
        #expect(layout.offset(of: 30, now: 30) == 100 && layout.offset(of: 20, now: 30) == 0)
        #expect(layout.offset(of: 35, now: 35) == 100 && layout.offset(of: 30, now: 35) == 50 && layout.start(now: 35) == 25)
        // An origin that is not there yet.
        #expect(layout.start(now: 19) == 19 && layout.offset(of: 19, now: 19) == 0)
    }

    @Test("nothing jumps at the change from filling to scrolling")
    func noJump() {
        let layout = filling()
        for time in [20.0, 24, 29] {
            var before = layout.offset(of: time, now: 28)
            for frame in 1...240 {
                let offset = layout.offset(of: time, now: 28 + Double(frame) / 60)
                #expect(abs(offset - before) <= 10.0 / 60 + 1e-9)
                before = offset
            }
        }
    }

    @Test("trails lie from the first note on; a held one grows at now")
    func fillingTrails() {
        let spans = [
            NoteSpan(note: 60, channel: ch0, velocity: 1, start: 20, end: 22), NoteSpan(note: 64, channel: ch0, velocity: 1, start: 23, end: nil),
        ]
        let t = filling().trails(spans: spans, now: 25)
        #expect(t[0].rect.minX == 0 && t[0].rect.width == 20 && t[1].rect.minX == 30 && t[1].rect.maxX == 50)
        // Scrolling it is the same as without an origin.
        for now in [30.0, 30.5, 33, 100] {
            #expect(filling().trails(spans: spans, now: now) == filling(origin: nil).trails(spans: spans, now: now))
        }
        // A note that only just began does not lie under the keys.
        let first = filling().trails(spans: [NoteSpan(note: 60, channel: ch0, velocity: 1, start: 20, end: nil)], now: 20.01)[0].rect
        #expect(first.minX == 0 && first.width == 2)
    }

    @Test("another window keeps the rule")
    func fillingWindows() {
        #expect(filling(window: 4).offset(of: 25, now: 25) == 100 && filling(window: 4).start(now: 25) == 21)
        #expect(filling(window: 20).offset(of: 25, now: 25) == 25 && filling(window: 20).start(now: 25) == 20)
    }

    @Test("rising takes no notice of the first note")
    func risingOrigin() {
        let spans = [NoteSpan(note: 60, channel: ch0, velocity: 1, start: 20, end: 22)]
        for now in [20.0, 23, 29, 40] {
            #expect(filling(.rising).trails(spans: spans, now: now) == filling(.rising, origin: nil).trails(spans: spans, now: now))
            #expect(filling(.rising).start(now: now) == now - 10 && !filling(.rising).isFilling(now: now))
            #expect(filling(.rising).offset(of: now, now: now) == 100)
        }
    }
}
