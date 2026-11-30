import Testing
@testable import MidiWatchCore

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

@Suite("ClockTracker")
struct ClockTrackerTests {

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

    @Test("a clear tempo change shows up once 25 ticks have arrived at the new tempo")
    func tempoChange() throws {
        var c = ClockTracker()
        let t = feed(&c, bpm: 120, ticks: 100, from: 0)
        let interval = 60.0 / (90 * 24)
        var time = t
        // The first one still belongs to the old tempo as well.
        for _ in 0..<26 {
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
        // The first tick after a Start begins a beat, so there need not be 24 of them.
        for i in 0..<total {
            c.start(at: Double(i) * 0.024)
            c.tick(at: Double(i) * 0.024)
        }
        let beats = c.beats(in: 0...1e9)
        #expect(beats.count == 36_000)
        #expect(abs(beats[0].time - Double(total - 36_000) * 0.024) < 1e-6)
        #expect(abs(beats[beats.count - 1].time - Double(total - 1) * 0.024) < 1e-6)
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

/// Simulated clocks. One after the other, as they take much time, which the other tests need too.
@Suite("ClockTracker's tempo", .serialized)
struct ClockTempoTests {

    struct Hardware: Sendable, CustomTestStringConvertible {
        let bpm: Double, grid: Double, jitter: Double
        var testDescription: String { "\(bpm) BPM, \(grid * 1000) ms grid, \(jitter * 1000) ms jitter" }
    }

    /// Whole tempos, and some halfway between two tenths.
    nonisolated static let hardware = [(0.001, 0.0003), (0.000125, 0.0005)].flatMap { grid, jitter in
        [120, 128, 140, 174, 120.05, 127.95].map { Hardware(bpm: $0, grid: grid, jitter: jitter) }
    }

    /// The tempo at each tick of a device that keeps time on a grid, `tempo` giving its BPM by time.
    private func shown(
        grid: Double, jitter: Double, seconds: Double, into c: inout ClockTracker, from: Double = 100,
        seed: UInt64 = 7, tempo: (Double) -> Double
    ) -> [(time: Double, bpm: Double?)] {
        var rng = SeededRandom(state: seed)
        var ideal = 0.0
        var result: [(Double, Double?)] = []
        while ideal < seconds {
            let time = from + (grid > 0 ? (ideal / grid).rounded(.down) * grid : ideal) + (rng.next() * 2 - 1) * jitter
            c.tick(at: time)
            result.append((ideal, c.shownBPM(now: time)))
            ideal += 60 / (tempo(ideal) * 24)
        }
        return result
    }

    @Test("a clock with the jitter of hardware shows its tempo, and keeps to it", arguments: hardware)
    func steadyWithJitter(_ device: Hardware) {
        var c = ClockTracker()
        let shown = shown(grid: device.grid, jitter: device.jitter, seconds: 60, into: &c) { _ in device.bpm }
        // While the first four beats fill the window, a beat's worth of ticks is less exact.
        let filled = shown.dropFirst(97)
        #expect(shown.prefix(24).allSatisfy { $0.bpm == nil })
        #expect(shown.dropFirst(24).allSatisfy { $0.bpm.map { abs($0 - device.bpm) < 0.3 } ?? false })
        #expect(filled.allSatisfy { abs(($0.bpm ?? 0) - device.bpm) < 0.1001 })
        let changes = zip(filled, filled.dropFirst()).filter { $0.bpm != $1.bpm }.map(\.1.time)
        let most = changes.map { start in changes.count { $0 >= start && $0 < start + 1 } }.max() ?? 0
        #expect(most <= 1, "\(changes.count) changes in all")
        let exact = filled.count { abs(($0.bpm ?? 0) - device.bpm) < 0.051 }
        #expect(Double(exact) > 0.95 * Double(filled.count), "the true value for \(exact) of \(filled.count) ticks")
    }

    /// Over a network, and from audio software, whose ticks come with its buffers. The last ones have a
    /// pattern that repeats so slowly that the buffers look like jumps of the clock.
    nonisolated static let noisy = [120, 128, 140].map { Hardware(bpm: $0, grid: 0, jitter: 0.003) }
        + [(256, 44_100.0), (256, 48_000), (512, 44_100), (512, 48_000)].flatMap { size, rate in
            [120, 128, 140, 174].map { Hardware(bpm: $0, grid: size / rate, jitter: 0.0001) }
        }

    @Test("a steady clock with a few ms of jitter, or of audio buffers, shows its tempo, and keeps to it", arguments: noisy)
    func steadyWithNoise(_ device: Hardware) {
        var c = ClockTracker()
        let shown = shown(grid: device.grid, jitter: device.jitter, seconds: 30, into: &c) { _ in device.bpm }
        // Buffers that look like jumps are known by the second one, and then need four beats: until then
        // there may be a beat's worth, and then nothing.
        let isBuffered = device.grid > 0
        let filled = shown.dropFirst(isBuffered ? 3 * 97 : 97)
        #expect(filled.allSatisfy { abs(($0.bpm ?? 0) - device.bpm) < (isBuffered ? 0.2001 : 0.1001) })
        let exact = filled.count { abs(($0.bpm ?? 0) - device.bpm) < 0.1001 }
        #expect(Double(exact) > 0.97 * Double(filled.count), "\(exact) of \(filled.count) ticks")
        let changes = zip(filled, filled.dropFirst()).filter { $0.bpm != $1.bpm }.map(\.1.time)
        let most = changes.map { start in changes.count { $0 >= start && $0 < start + 1 } }.max() ?? 0
        #expect(most <= 1, "\(changes.count) changes in all")
    }

    @Test("a jump of the tempo is shown within two beats, without values in between", arguments: [(120.0, 140.0), (140, 120), (90, 174), (174, 90)])
    func tempoJump(_ before: Double, _ after: Double) {
        var c = ClockTracker()
        let shown = shown(grid: 0.001, jitter: 0.0003, seconds: 20, into: &c) { $0 < 10 ? before : after }
        for (time, bpm) in shown where time > 3 {
            let bpm = bpm ?? 0
            let isOld = abs(bpm - before) < 0.3, isNew = abs(bpm - after) < 0.3
            // From ten ticks at first, so less exact.
            let isNearly = isOld || abs(bpm - after) < 2
            #expect(time < 10 ? isOld : time > 10 + 2 * 60 / after ? isNew : isNearly, "\(bpm) at \(time) s")
        }
        #expect(abs((shown.last?.bpm ?? 0) - after) < 0.1001)
    }

    struct Ramp: Sendable, CustomTestStringConvertible {
        let from: Double, to: Double, rate: Double, grid: Double, jitter: Double
        var testDescription: String { "\(from) to \(to) at \(rate) BPM/s, \(grid * 1000) ms grid, \(jitter * 1000) ms jitter" }
    }

    nonisolated static let ramps = [(120.0, 140.0, 0.5), (140, 120, 0.5), (120, 160, 2), (160, 120, 2), (120, 180, 6), (180, 90, 6),
                                    (60, 180, 15), (180, 60, 15), (120, 180, 3), (120, 60, 7.5)].flatMap { from, to, rate in
        [(0.001, 0.0003), (0.000125, 0.0005), (0.001, 0), (0.000125, 0)].map {
            Ramp(from: from, to: to, rate: rate, grid: $0, jitter: $1)
        }
    }

    @Test("a ramp is followed: at most 1.2 beats behind, never at a standstill, and right soon after it", arguments: ramps)
    func tempoRamp(_ ramp: Ramp) {
        var c = ClockTracker()
        let length = abs(ramp.to - ramp.from) / ramp.rate, sign = ramp.to > ramp.from ? 1.0 : -1
        let tempo: (Double) -> Double = { ramp.from + sign * ramp.rate * min(max($0 - 4, 0), length) }
        let shown = shown(grid: ramp.grid, jitter: ramp.jitter, seconds: 10 + length, into: &c, tempo: tempo)
        // What a shown value differs by anyway: 0.05 by rounding, 0.08 to stay steady, and the measured noise.
        let tolerance = ramp.rate < 15 ? 0.35 : 0.6
        var worst = 0.0, value: Double?, since = 0.0, standstill = 0.0
        for (time, bpm) in shown {
            if bpm != value { (value, since) = (bpm, time) }
            if time > 4, time <= 4 + length {
                worst = max(worst, abs((bpm ?? 0) - tempo(time)) - 1.2 * 60 / tempo(time) * ramp.rate)
            }
            if time > 5, time <= 4 + length { standstill = max(standstill, time - since) }
            if time > 4 + length + 4 * 60 / ramp.to { #expect(abs((bpm ?? 0) - ramp.to) < 0.1001, "\(bpm ?? 0) at \(time) s") }
        }
        #expect(worst < tolerance && standstill < 1, "\(worst) BPM beyond, unchanged for \(standstill) s")
    }

    @Test("ticks that fail to come for less than a second, or a late one, do not skew the tempo")
    func shortDropout() {
        var c = ClockTracker()
        let t = feed(&c, bpm: 120, ticks: 200, from: 0)
        // Half a second and a bit is missing.
        var time = t + 0.507
        for _ in 0..<200 {
            c.tick(at: time)
            #expect(abs((c.shownBPM(now: time) ?? 0) - 120) < 0.1001, "\(time - t) s")
            time += 60.0 / 2880
        }
        c.tick(at: time + 0.004)
        for tick in 1..<200 {
            c.tick(at: time + Double(tick) * 60.0 / 2880)
            #expect(abs((c.shownBPM(now: time) ?? 0) - 120) < 0.1001)
        }
    }

    @Test("dropped ticks do not skew the tempo", arguments: [1, 2, 5, 12, 23])
    func droppedTicks(count: Int) {
        var c = ClockTracker()
        var time = feed(&c, bpm: 128, ticks: 200, from: 0)
        for _ in 0..<3 {
            time = feed(&c, bpm: 128, ticks: 120, from: time + Double(count) * 60 / (128 * 24))
            #expect(c.shownBPM(now: time) == 128)
        }
        var rng = SeededRandom(state: 5)
        var last = time
        for tick in 0..<400 where tick % 100 >= count {
            last = time + Double(tick) * 60 / (128 * 24) + (rng.next() * 2 - 1) * 0.0005
            c.tick(at: last)
            #expect(abs((c.shownBPM(now: last) ?? 0) - 128) < 1)
        }
        #expect(abs((c.shownBPM(now: last) ?? 0) - 128) < 0.3)
    }

    @Test("ticks held up and then sent at once do not skew the tempo for long")
    func heldUpTicks() {
        var c = ClockTracker()
        var t = feed(&c, bpm: 120, ticks: 200, from: 0)
        let interval = 60.0 / 2880
        for _ in 0..<5 {
            for tick in 0..<96 {
                // The last four come with the fifth.
                let time = t + Double(max(tick, 4)) * interval
                c.tick(at: time)
                #expect(abs((c.shownBPM(now: time) ?? 0) - 120) < 0.1001, "\(tick)")
            }
            t += 96 * interval
        }
        t = feed(&c, bpm: 120, ticks: 97, from: t)
        #expect(c.shownBPM(now: t) == 120)
    }

    @Test("Start after a stop measures the tempo anew, and shows the old one until it has")
    func startMeasuresAnew() throws {
        var c = ClockTracker()
        c.start(at: 0)
        var t = feed(&c, bpm: 120, ticks: 200, from: 0)
        c.stop(at: t)
        c.start(at: t)
        // Too small a change to be seen at once.
        t = feed(&c, bpm: 120.5, ticks: 24, from: t)
        #expect(c.shownBPM(now: t) == 120)
        t = feed(&c, bpm: 120.5, ticks: 1, from: t)
        #expect(c.shownBPM(now: t) == 120.5)
    }

    @Test("the tempo does not move the beats")
    func beatsUseTicks() {
        var c = ClockTracker()
        c.start(at: 0)
        var t = feed(&c, bpm: 120, ticks: 24 * 4, from: 0)
        t = feed(&c, bpm: 140, ticks: 24 * 4, from: t)
        let beats = c.beats(in: 0...t)
        #expect(beats.count == 8)
        for (n, beat) in beats.enumerated() {
            let expected = n <= 4 ? Double(n) * 0.5 : 2 + Double(n - 4) * 60 / 140
            #expect(abs(beat.time - expected) < 1e-9)
        }
    }
}
