import Testing
import MidiWatchCore
@testable import MidiWatchLayout

@Suite("BeatGrid")
struct BeatGridTests {

    /// 120 BPM from t = 0: a beat every 0.5 s, a bar every 2 s, ticks up to `until`.
    private func runningClock(until: Double) -> ClockTracker {
        var c = ClockTracker()
        c.start(at: 0)
        var i = 0
        while Double(i) * (0.5 / 24) <= until {
            c.tick(at: Double(i) * (0.5 / 24))
            i += 1
        }
        return c
    }

    @Test("with a running clock the lines are its beats, strong on bar starts")
    func beats() {
        let clock = runningClock(until: 8)
        let now = 8.0
        let lines = BeatGrid.lines(clock: clock, window: 4, now: now)
        let expected = clock.beats(in: 4...8)
        #expect(!lines.isEmpty)
        #expect(lines.map(\.time) == expected.map(\.time))
        #expect(lines.map(\.strength) == expected.map { $0.isBar ? 1.0 : 0.4 })
        #expect(lines.contains { $0.strength == 1 })
        #expect(lines.contains { $0.strength == 0.4 })
    }

    @Test("a clock that stopped ticking falls back to the seconds grid")
    func stoppedClock() {
        let clock = runningClock(until: 2)
        let lines = BeatGrid.lines(clock: clock, window: 4, now: 10)
        #expect(lines.map(\.time) == [6, 7, 8, 9, 10])
    }

    @Test("without a clock the lines are whole seconds, strong every 4th")
    func seconds() {
        let lines = BeatGrid.lines(clock: nil, window: 4, now: 10.5)
        #expect(lines.map(\.time) == [7, 8, 9, 10])
        #expect(lines.map(\.strength) == [0.4, 1, 0.4, 0.4])
    }

    @Test("a window over 16 seconds steps by 2 seconds without a clock")
    func wideWindow() {
        let lines = BeatGrid.lines(clock: nil, window: 20, now: 30)
        #expect(lines.map(\.time) == [10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30])
        #expect(lines.first { $0.time == 12 }?.strength == 1)
        #expect(lines.first { $0.time == 14 }?.strength == 0.4)
        let sixteen = BeatGrid.lines(clock: nil, window: 16, now: 30)
        #expect(sixteen.count == 17)
    }

    @Test("the window is clamped to 2...32 seconds like the roll's")
    func clampedWindow() {
        #expect(BeatGrid.lines(clock: nil, window: 100, now: 100).count == 17)  // 32 s in 2 s steps
        #expect(BeatGrid.lines(clock: nil, window: 0.5, now: 100).map(\.time) == [98, 99, 100])
    }

    @Test("a roll that fills has lines from its first note on only, up to now")
    func origin() {
        #expect(BeatGrid.lines(clock: nil, window: 8, now: 25.5, origin: 22.5).map(\.time) == [23, 24, 25])
        #expect(BeatGrid.lines(clock: nil, window: 2, now: 25.5, origin: 22.5).map(\.time) == [24, 25])
        #expect(BeatGrid.lines(clock: nil, window: 8, now: 25.5, origin: 26).isEmpty)
        let clock = runningClock(until: 8)
        #expect(BeatGrid.lines(clock: clock, window: 4, now: 8, origin: 6.9).map(\.time) == clock.beats(in: 6.9...8).map(\.time))
        #expect(BeatGrid.lines(clock: clock, window: 4, now: 8, origin: 1) == BeatGrid.lines(clock: clock, window: 4, now: 8))
    }
}
