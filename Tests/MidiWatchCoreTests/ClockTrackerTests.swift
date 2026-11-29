import Testing
@testable import MidiWatchCore

@Suite("ClockTracker")
struct ClockTrackerTests {

    /// Feeds `count` ticks at `bpm` starting at `from`; returns the time of the next tick.
    @discardableResult
    private func feed(_ c: inout ClockTracker, bpm: Double, ticks count: Int, from: Double) -> Double {
        let interval = 60.0 / (bpm * 24)
        var t = from
        for _ in 0..<count {
            c.tick(at: t)
            t += interval
        }
        return t
    }

    private struct SeededRandom {
        var state: UInt64
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
    }

    @Test("24 ticks per beat at 120 BPM read 120.0")
    func steadyTempo() throws {
        var c = ClockTracker()
        feed(&c, bpm: 120, ticks: 48, from: 10)
        let bpm = try #require(c.bpm(now: 10 + 47 * 60.0 / 2880))
        #expect(abs(bpm - 120.0) < 0.001)
    }

    @Test("BPM is nil before 25 ticks and appears with the 25th")
    func needsTwentyFiveTicks() {
        var c = ClockTracker()
        var t = 0.0
        t = feed(&c, bpm: 120, ticks: 24, from: t)
        #expect(c.bpm(now: 0.5) == nil)
        c.tick(at: 24 * 60.0 / 2880)
        #expect(c.bpm(now: 0.5) != nil)
    }

    @Test("jittered ticks of plus or minus 1 ms stay within 0.5 BPM")
    func jitter() throws {
        var rng = SeededRandom(state: 42)
        var c = ClockTracker()
        let interval = 60.0 / (128 * 24)
        var last = 0.0
        for i in 0..<200 {
            last = 5 + Double(i) * interval + (rng.next() * 2 - 1) * 0.001
            c.tick(at: last)
            if i >= 24 {
                let bpm = try #require(c.bpm(now: last))
                #expect(abs(bpm - 128) < 0.5)
            }
        }
    }

    @Test("a tempo change shows up once 25 ticks have arrived at the new tempo")
    func tempoChange() throws {
        var c = ClockTracker()
        let t = feed(&c, bpm: 120, ticks: 100, from: 0)
        let interval = 60.0 / (90 * 24)
        var time = t
        for _ in 0..<25 {
            c.tick(at: time)
            time += interval
        }
        let bpm = try #require(c.bpm(now: time))
        #expect(abs(bpm - 90) < 0.01)
    }

    @Test("running ends one second after the last tick")
    func runningTimeout() {
        var c = ClockTracker()
        var t = 0.0
        #expect(!c.isRunning(now: 0))
        t = feed(&c, bpm: 120, ticks: 30, from: t)
        let last = 29 * 60.0 / 2880
        #expect(c.isRunning(now: last))
        #expect(c.isRunning(now: last + 1.0))
        #expect(!c.isRunning(now: last + 1.001))
        #expect(c.bpm(now: last + 1.001) == nil)
    }

    @Test("a gap longer than a second starts a new BPM window")
    func gapDoesNotSkew() throws {
        var c = ClockTracker()
        feed(&c, bpm: 120, ticks: 50, from: 0)
        let resume = 20.0
        #expect(c.bpm(now: resume) == nil)
        feed(&c, bpm: 100, ticks: 10, from: resume)
        #expect(c.bpm(now: resume + 0.3) == nil)
        let t = feed(&c, bpm: 100, ticks: 20, from: resume + 10 * 60.0 / 2400)
        let bpm = try #require(c.bpm(now: t))
        #expect(abs(bpm - 100) < 0.01)
    }

    @Test("start gives bar 1 beat 1 and ticks count 4/4")
    func startCountsBars() {
        var c = ClockTracker()
        var t = 0.0
        #expect(c.transport == .none)
        #expect(c.position == nil)
        c.start(at: 0)
        #expect(c.transport == .playing)
        #expect(c.position?.bar == 1 && c.position?.beat == 1)
        t = feed(&c, bpm: 120, ticks: 1, from: t)
        #expect(c.position?.bar == 1 && c.position?.beat == 1)
        t = feed(&c, bpm: 120, ticks: 24, from: t)  // 25th tick begins beat 2
        #expect(c.position?.bar == 1 && c.position?.beat == 2)
        t = feed(&c, bpm: 120, ticks: 24 * 3, from: t)  // 97th tick begins bar 2
        #expect(c.position?.bar == 2 && c.position?.beat == 1)
    }

    @Test("a second start resets to bar 1 beat 1")
    func restart() {
        var c = ClockTracker()
        var t = 0.0
        c.start(at: 0)
        t = feed(&c, bpm: 120, ticks: 24 * 6 + 1, from: t)
        #expect(c.position?.bar == 2)
        c.start(at: t)
        #expect(c.position?.bar == 1 && c.position?.beat == 1)
    }

    @Test("continue keeps the position and records its time")
    func continueKeepsPosition() {
        var c = ClockTracker()
        var t = 0.0
        c.start(at: 0)
        t = feed(&c, bpm: 120, ticks: 24 * 5 + 1, from: t)
        #expect(c.position?.bar == 2 && c.position?.beat == 2)
        c.stop(at: t)
        #expect(c.transport == .stopped)
        #expect(c.lastContinue == nil)
        c.continuePlay(at: t)
        #expect(c.transport == .playing)
        #expect(c.lastContinue == t)
        #expect(c.position?.bar == 2 && c.position?.beat == 2)
    }

    @Test("the position does not advance while stopped")
    func frozenWhileStopped() {
        var c = ClockTracker()
        var t = 0.0
        c.start(at: 0)
        t = feed(&c, bpm: 120, ticks: 25, from: t)
        c.stop(at: 1)
        feed(&c, bpm: 120, ticks: 24 * 8, from: 1)
        #expect(c.position?.bar == 1 && c.position?.beat == 2)
    }

    @Test("song position 16 is bar 2 beat 1 and ticks go on from there")
    func songPosition() {
        var c = ClockTracker()
        var t = 0.0
        c.songPosition(16)
        #expect(c.position?.bar == 2 && c.position?.beat == 1)
        c.start(at: 0)
        c.songPosition(18)  // 4 beats and 2 sixteenths
        #expect(c.position?.bar == 2 && c.position?.beat == 1)
        c.songPosition(20)
        #expect(c.position?.bar == 2 && c.position?.beat == 2)
        // beat 2 of bar 2 begins with the next tick
        t = feed(&c, bpm: 120, ticks: 1, from: t)
        #expect(c.position?.beat == 2)
        t = feed(&c, bpm: 120, ticks: 24, from: t)
        #expect(c.position?.bar == 2 && c.position?.beat == 3)
    }

    @Test("song position in the middle of a beat finishes that beat with the remaining ticks")
    func songPositionMidBeat() {
        var c = ClockTracker()
        var t = 0.0
        c.start(at: 0)
        c.songPosition(2)  // 12 ticks into beat 1
        t = feed(&c, bpm: 120, ticks: 12, from: t)
        #expect(c.position?.bar == 1 && c.position?.beat == 1)
        t = feed(&c, bpm: 120, ticks: 1, from: t)
        #expect(c.position?.bar == 1 && c.position?.beat == 2)
    }

    @Test("stop keeps the clock running")
    func stopKeepsClock() {
        var c = ClockTracker()
        c.start(at: 0)
        let t = feed(&c, bpm: 120, ticks: 40, from: 0)
        c.stop(at: t)
        #expect(c.transport == .stopped)
        #expect(c.isRunning(now: t))
        #expect(c.bpm(now: t) != nil)
    }

    @Test("ticks without a start still give a beat grid with beat 1 on the first tick")
    func ticksOnly() {
        var c = ClockTracker()
        var t = 0.0
        t = feed(&c, bpm: 120, ticks: 24 * 5, from: t)
        #expect(c.position == nil)
        let beats = c.beats(in: 0...100)
        #expect(beats.count == 5)
        #expect(beats.map(\.isBar) == [true, false, false, false, true])
        #expect(abs(beats[0].time - 0) < 1e-9)
        #expect(abs(beats[1].time - 0.5) < 1e-9)
    }

    @Test("beats in a range come oldest first with bar flags")
    func beatsInRange() {
        var c = ClockTracker()
        var t = 0.0
        c.start(at: 0)
        t = feed(&c, bpm: 120, ticks: 24 * 8, from: t)
        let all = c.beats(in: 0...10)
        #expect(all.count == 8)
        #expect(all.map(\.isBar) == [true, false, false, false, true, false, false, false])
        let part = c.beats(in: 0.9...2.1)
        #expect(part.map(\.time).count == 3)
        #expect(abs(part[0].time - 1.0) < 1e-9)
        #expect(part.map(\.isBar) == [false, false, true])
        #expect(c.beats(in: 50...60).isEmpty)
    }

    @Test("the grid keeps counting bars while stopped")
    func gridWhileStopped() {
        var c = ClockTracker()
        var t = 0.0
        c.start(at: 0)
        t = feed(&c, bpm: 120, ticks: 24 * 2, from: t)
        c.stop(at: 1)
        feed(&c, bpm: 120, ticks: 24 * 6, from: 1)
        let bars = c.beats(in: 0...100).map(\.isBar)
        #expect(bars == [true, false, false, false, true, false, false, false])
    }

    @Test("the beat flash lasts 100 ms from the first tick of a beat")
    func beatFlash() {
        var c = ClockTracker()
        var t = 0.0
        #expect(!c.beatFlash(now: 0))
        t = feed(&c, bpm: 120, ticks: 24, from: t)  // only beat 1 began, at 0
        #expect(c.beatFlash(now: 0.05))
        #expect(!c.beatFlash(now: 0.1))
        #expect(!c.beatFlash(now: 0.3))
        c.tick(at: 0.5)  // beat 2
        #expect(c.beatFlash(now: 0.55))
        #expect(!c.beatFlash(now: 0.61))
    }

    @Test("the beat history is bounded to 36,000 beats and keeps the newest")
    func bounded() {
        var c = ClockTracker()
        let total = 40_000
        for i in 0..<(total * 24) { c.tick(at: Double(i) * 0.001) }
        let beats = c.beats(in: 0...1e9)
        #expect(beats.count == 36_000)
        #expect(abs(beats[0].time - Double(4_000 * 24) * 0.001) < 1e-6)
        #expect(abs(beats[beats.count - 1].time - Double((total - 1) * 24) * 0.001) < 1e-6)
    }

    @Test("a copy is independent of later ticks")
    func copyIsIndependent() {
        var c = ClockTracker()
        var t = 0.0
        t = feed(&c, bpm: 120, ticks: 24 * 10, from: t)
        let snapshot = c
        feed(&c, bpm: 120, ticks: 24 * 10, from: 5)
        #expect(snapshot.beats(in: 0...100).count == 10)
        #expect(c.beats(in: 0...100).count == 20)
    }

    @Test("ticks while stopped do not move the song phase, Continue resumes where Stop left it")
    func continueResumesPhase() {
        var c = ClockTracker()
        var t = 0.0
        c.start(at: t)
        t = feed(&c, bpm: 120, ticks: 8, from: t)
        c.stop(at: t)
        t = feed(&c, bpm: 120, ticks: 10, from: t)
        c.continuePlay(at: t)
        #expect(c.position?.bar == 1 && c.position?.beat == 1)
        t = feed(&c, bpm: 120, ticks: 16, from: t)
        #expect(c.position?.bar == 1 && c.position?.beat == 1)
        #expect(c.beats(in: 0...100).count == 1)
        t = feed(&c, bpm: 120, ticks: 1, from: t)  // the 17th tick after Continue
        #expect(c.position?.bar == 1 && c.position?.beat == 2)
        #expect(c.beats(in: 0...100).count == 2)
    }

    @Test("ticks after a Continue in the middle of a beat finish that beat")
    func continueMidBeat() {
        var c = ClockTracker()
        var t = 0.0
        c.start(at: t)
        t = feed(&c, bpm: 120, ticks: 30, from: t)  // 6 ticks into beat 2
        c.stop(at: t)
        t = feed(&c, bpm: 120, ticks: 5, from: t)
        c.continuePlay(at: t)
        t = feed(&c, bpm: 120, ticks: 18, from: t)
        #expect(c.position?.bar == 1 && c.position?.beat == 2)
        t = feed(&c, bpm: 120, ticks: 1, from: t)
        #expect(c.position?.bar == 1 && c.position?.beat == 3)
    }

    @Test("a Song Position set while stopped is kept through stopped ticks and used by Continue")
    func songPositionWhileStopped() {
        var c = ClockTracker()
        var t = 0.0
        c.start(at: t)
        t = feed(&c, bpm: 120, ticks: 3, from: t)
        c.stop(at: t)
        c.songPosition(18)  // bar 2 beat 1, 12 ticks in
        #expect(c.position?.bar == 2 && c.position?.beat == 1)
        t = feed(&c, bpm: 120, ticks: 7, from: t)
        #expect(c.position?.bar == 2 && c.position?.beat == 1)
        c.continuePlay(at: t)
        t = feed(&c, bpm: 120, ticks: 12, from: t)
        #expect(c.position?.bar == 2 && c.position?.beat == 1)
        t = feed(&c, bpm: 120, ticks: 1, from: t)
        #expect(c.position?.bar == 2 && c.position?.beat == 2)
    }

    @Test("clock ticking before Start, then Start in the middle of a beat: the next tick is beat 1")
    func startMidBeat() {
        var c = ClockTracker()
        var t = feed(&c, bpm: 120, ticks: 30, from: 0)
        #expect(c.beats(in: 0...100).count == 2)
        c.start(at: t)
        let first = t
        t = feed(&c, bpm: 120, ticks: 1, from: t)
        #expect(c.position?.bar == 1 && c.position?.beat == 1)
        #expect(c.beatFlash(now: first + 0.01))
        let beats = c.beats(in: first...first)
        #expect(beats.count == 1 && beats[0].isBar)
        t = feed(&c, bpm: 120, ticks: 23, from: t)
        #expect(c.position?.beat == 1)
        t = feed(&c, bpm: 120, ticks: 1, from: t)
        #expect(c.position?.bar == 1 && c.position?.beat == 2)
    }

    @Test("a dropout over a second while playing keeps the position; BPM returns after 25 ticks")
    func dropoutWhilePlaying() {
        var c = ClockTracker()
        var t = 0.0
        c.start(at: t)
        t = feed(&c, bpm: 120, ticks: 30, from: t)  // bar 1 beat 2
        t += 5
        t = feed(&c, bpm: 120, ticks: 10, from: t)
        #expect(c.position?.bar == 1 && c.position?.beat == 2)
        #expect(c.bpm(now: t) == nil)
        t = feed(&c, bpm: 120, ticks: 14, from: t)  // 54 ticks in all, beat 3 began at tick 49
        #expect(c.bpm(now: t) == nil)
        t = feed(&c, bpm: 120, ticks: 1, from: t)
        #expect(c.bpm(now: t) != nil)
        #expect(c.position?.bar == 1 && c.position?.beat == 3)
    }

    @Test("two ticks with the same timestamp are both counted and do not break the tempo")
    func sameTimestamp() throws {
        var c = ClockTracker()
        c.start(at: 0)
        c.tick(at: 0)
        c.tick(at: 0)
        var t = feed(&c, bpm: 120, ticks: 23, from: 1.0 / 48)
        t = feed(&c, bpm: 120, ticks: 1, from: t)  // the 26th tick begins beat 2
        #expect(c.position?.bar == 1 && c.position?.beat == 2)
        let bpm = try #require(c.bpm(now: t))
        #expect(bpm.isFinite && bpm > 0)
    }
}
