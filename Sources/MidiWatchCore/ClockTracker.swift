/// The transport state a device reports with Start, Continue and Stop.
public enum Transport: Equatable, Sendable {
    case none, playing, stopped
}

/// Turns MIDI clock ticks and transport messages into a tempo, a song position and a beat grid.
///
/// A value type that the UI copies while new ticks arrive. The beat history lives in chunks of 512
/// held in an array, so a copy is O(1) and a tick after a copy duplicates at most the chunk array
/// and the last chunk, never the whole history. Times are seconds and normally non-decreasing.
/// Four beats make a bar (4/4 is assumed).
public struct ClockTracker: Sendable {
    static let ticksPerBeat = 24
    static let beatsPerBar = 4
    /// The tempo is that of the line through the ticks of the last four beats. It needs one beat.
    static let bpmWindowTicks = 4 * ticksPerBeat + 1
    static let bpmMinimumTicks = ticksPerBeat + 1
    /// A tick farther off the line than that part of its interval is held back. That many in a row have
    /// another tempo, or came after others failed to come: they begin a new window. Fewer were held up on
    /// their way, and the next one is on the line again; four at once still leave room.
    static let maximumHeld = 6
    static let heldDistance = 0.25
    /// What a window that began so needs for a tempo.
    static let resumedTicks = 10
    /// The same in multiples of the jitter, for a clock with more of it.
    static let heldNoise = 3.0
    /// In seconds: a line whose middle is farther than that off its ends is the bend of a changing tempo. A
    /// steady clock's jitter of 1 ms, averaged over a third of the window, makes less; of one with more,
    /// `bendNoise` times what it makes is no bend.
    static let maximumBend = 0.001
    static let bendNoise = 3.5
    /// Held ticks as far off the line as each other, to that part of the interval, and by less than
    /// `stepDistance` of it, have the same tempo as before. Two such steps within a window are those of a
    /// clock that is sent with the buffers of audio software.
    static let stepTolerance = 0.1
    static let stepDistance = 0.75
    /// A shorter interval is no tempo but ticks that came at once.
    static let minimumInterval = 0.0025
    /// The shown tempo stays until the measured one is farther from it. More than half of the 0.1 it is
    /// rounded to, or it would flicker at a tempo halfway between two such values.
    static let shownTolerance = 0.08
    /// In multiples of the uncertainty that jitter makes, and at most.
    static let shownNoise = 4.0
    static let maximumShownTolerance = 0.18
    static let runningTimeout = 1.0
    static let flashDuration = 0.1
    /// Two hours at 300 BPM.
    static let maxBeats = 36_000
    static let chunkSize = 512

    /// One beat of the grid: the time of its first tick and its number in the bar, from 1.
    struct GridBeat: Sendable {
        let time: Double
        let number: Int
        var isBar: Bool { number == 1 }
    }

    struct Chunk: Sendable {
        var beats: [GridBeat] = []
        init() { beats.reserveCapacity(ClockTracker.chunkSize) }
        var isFull: Bool { beats.count >= ClockTracker.chunkSize }
    }

    public private(set) var transport: Transport = .none
    /// The time of the last Continue message, for the UI.
    public private(set) var lastContinue: Double?

    /// Bar and beat, both from 1; nil until a Start or a Song Position Pointer arrives.
    public var position: (bar: Int, beat: Int)? {
        positionKnown ? (bar: positionBar + 1, beat: positionBeat + 1) : nil
    }

    // Tempo. While a new window fills, `tempo` is the one before.
    private var window: [Double] = []
    /// Ticks off the line, until more of them show what they are.
    private var held: [Double] = []
    private var neededTicks = ClockTracker.bpmMinimumTicks
    /// It comes with audio buffers: only four beats are exact enough, so there is no tempo of fewer.
    private var isBuffered = false
    private var ticksSinceStep = ClockTracker.bpmWindowTicks
    private var lastTick: Double?
    private var tempo: Double?
    private var shownTempo: Double?

    /// Where the ticks are within a beat: `phase` is the index of the next tick, `started` says
    /// whether the current beat has had its first tick.
    struct BeatPhase: Sendable {
        var phase = 0
        var started = false

        /// Counts one tick; says whether it begins a beat and whether that beat follows another.
        mutating func step() -> (begins: Bool, follows: Bool) {
            var result = (begins: false, follows: false)
            if phase == 0 {
                result = (begins: true, follows: started)
                started = true
            }
            phase = (phase + 1) % ClockTracker.ticksPerBeat
            return result
        }
    }

    // The song phase belongs to the position: it moves only while playing, so Continue resumes
    // where Stop left it. The free phase runs on ticks while not playing so that the grid and the
    // lamp keep beating; while playing the grid follows the song phase.
    private var song = BeatPhase()
    private var free = BeatPhase()
    private var positionKnown = false
    private var positionBar = 0
    private var positionBeat = 0
    private var gridBeat = 0
    private var lastBeatTime: Double?

    private var chunks: [Chunk] = []
    private var headSkip = 0
    private var beatCount = 0

    public init() { window.reserveCapacity(Self.bpmWindowTicks + 1) }

    // MARK: Messages

    public mutating func tick(at time: Double) {
        if let last = lastTick, time - last > Self.runningTimeout {
            restartWindow()
            tempo = nil
            shownTempo = nil
        }
        lastTick = time
        measureTempo(time)

        let playing = transport == .playing
        let step = playing ? song.step() : free.step()
        guard step.begins else { return }
        if step.follows {
            gridBeat = (gridBeat + 1) % Self.beatsPerBar
            if playing && positionKnown { advancePosition() }
        }
        lastBeatTime = time
        record(GridBeat(time: time, number: gridBeat + 1))
    }

    public mutating func start(at time: Double) {
        if transport != .playing { restartWindow() }
        transport = .playing
        positionKnown = true
        positionBar = 0
        positionBeat = 0
        gridBeat = 0
        song = BeatPhase()
    }

    public mutating func continuePlay(at time: Double) {
        transport = .playing
        lastContinue = time
        if positionKnown { gridBeat = positionBeat }
    }

    public mutating func stop(at time: Double) {
        if transport == .playing { free = song }
        transport = .stopped
    }

    /// Song Position Pointer in sixteenths; each is 6 ticks.
    public mutating func songPosition(_ p: UInt16) {
        let sixteenths = Int(p)
        let beats = sixteenths / 4
        positionKnown = true
        positionBar = beats / Self.beatsPerBar
        positionBeat = beats % Self.beatsPerBar
        let phase = (sixteenths % 4) * 6
        song = BeatPhase(phase: phase, started: phase != 0)
        if transport == .playing { gridBeat = positionBeat }
    }

    // MARK: Queries

    /// As measured; nil with fewer than 25 ticks or when the clock is not running.
    public func bpm(now: Double) -> Double? { isRunning(now: now) ? tempo : nil }

    /// With one decimal, and steady: a difference smaller than that does not make it flicker.
    public func shownBPM(now: Double) -> Double? { isRunning(now: now) ? shownTempo : nil }

    /// True while the last tick is at most one second old, whatever the transport says.
    public func isRunning(now: Double) -> Bool {
        guard let lastTick else { return false }
        return now - lastTick <= Self.runningTimeout
    }

    /// True for the first 100 ms after the tick that begins a beat.
    public func beatFlash(now: Double) -> Bool {
        guard let lastBeatTime else { return false }
        let age = now - lastBeatTime
        return age >= 0 && age < Self.flashDuration
    }

    /// Recorded beats with a time inside the closed range, oldest first. `index` counts all beats; that
    /// of a beat stays the same, but for a multiple of the chunk size when old chunks go.
    public func beats(in r: ClosedRange<Double>) -> [(time: Double, isBar: Bool, number: Int, index: Int)] {
        var result: [(time: Double, isBar: Bool, number: Int, index: Int)] = []
        for (index, chunk) in chunks.enumerated() {
            let skip = index == 0 ? headSkip : 0
            guard let first = chunk.beats.last, first.time >= r.lowerBound,
                  let oldest = chunk.beats.dropFirst(skip).first, oldest.time <= r.upperBound else { continue }
            for (place, beat) in zip(skip..., chunk.beats[skip...]) where beat.time >= r.lowerBound && beat.time <= r.upperBound {
                result.append((time: beat.time, isBar: beat.isBar, number: beat.number, index: index * Self.chunkSize + place))
            }
        }
        return result
    }

    // MARK: Internals

    private mutating func restartWindow() {
        window.removeAll(keepingCapacity: true)
        held.removeAll(keepingCapacity: true)
        neededTicks = Self.bpmMinimumTicks
        isBuffered = false
        ticksSinceStep = Self.bpmWindowTicks
    }

    /// Four beats are for a steady clock. While its line does not fit, the window gets shorter, down to one
    /// beat, and then longer again.
    private mutating func measureTempo(_ time: Double) {
        ticksSinceStep = min(ticksSinceStep + 1, Self.bpmWindowTicks + 1)
        guard takeIn(time) else { return }
        if window.count > Self.bpmWindowTicks { window.removeFirst(window.count - Self.bpmWindowTicks) }
        while !isBuffered, window.count > Self.bpmMinimumTicks, bend() > Self.maximumBend { window.removeFirst() }
        guard window.count >= neededTicks else { return }
        let line = Self.line(window)
        guard line.slope > Self.minimumInterval else { return }
        if isBuffered, isEven(line) {
            isBuffered = false
            neededTicks = Self.bpmMinimumTicks
        }
        let new = 60 / (Double(Self.ticksPerBeat) * line.slope)
        tempo = new
        show(new, interval: line.slope)
    }

    private mutating func show(_ new: Double, interval: Double) {
        guard let shown = shownTempo else {
            shownTempo = (new * 10).rounded() / 10
            return
        }
        let count = Double(window.count)
        let uncertainty = new * jitter() / interval / (count * count * count / 12).squareRoot()
        let tolerance = max(Self.shownTolerance, min(Self.shownNoise * uncertainty, Self.maximumShownTolerance))
        guard abs(new - shown) > tolerance else { return }
        // Where there is more jitter, not all the way.
        let rest = tolerance - Self.shownTolerance
        shownTempo = ((new + (new > shown ? -rest : rest)) * 10).rounded() / 10
    }

    /// All ticks are near the line, so they do not come with buffers.
    private func isEven(_ line: (slope: Double, start: Double)) -> Bool {
        guard let first = window.first else { return false }
        return window.enumerated().allSatisfy {
            abs($0.element - first - line.start - line.slope * Double($0.offset)) < line.slope / 8
        }
    }

    /// Puts a tick into the window; false while it is held back.
    private mutating func takeIn(_ time: Double) -> Bool {
        guard window.count >= Self.maximumHeld, let first = window.first else {
            window.append(time)
            return true
        }
        let line = Self.line(window)
        func expected(_ index: Int) -> Double { first + line.start + line.slope * Double(index) }
        let distance = line.slope * (isBuffered ? Self.stepDistance : Self.heldDistance)
        if abs(time - expected(window.count + held.count)) <= max(distance, Self.heldNoise * jitter()) {
            // The held ones were late: they count where they belong.
            for _ in held { window.append(expected(window.count)) }
            held.removeAll(keepingCapacity: true)
            window.append(time)
            return true
        }
        held.append(time)
        guard held.count >= Self.maximumHeld else { return false }
        let offsets = held.enumerated().map { $0.element - expected(window.count + $0.offset) }
        if let least = offsets.min(), let most = offsets.max(), most - least < line.slope * Self.stepTolerance,
           max(abs(least), abs(most)) < line.slope * Self.stepDistance {
            if ticksSinceStep <= Self.bpmWindowTicks {
                isBuffered = true
                neededTicks = Self.bpmWindowTicks
                tempo = nil
                shownTempo = nil
            }
            ticksSinceStep = 0
        } else {
            isBuffered = false
        }
        guard !isBuffered else {
            window.append(contentsOf: held)
            held.removeAll(keepingCapacity: true)
            return true
        }
        swap(&window, &held)
        held.removeAll(keepingCapacity: true)
        neededTicks = Self.resumedTicks
        return true
    }

    /// How far the middle of the window is off the middle between its ends, each a third.
    private func bend() -> Double {
        let count = window.count, part = count / 3 - (count - count / 3) % 2, middle = (count - part) / 2
        guard part > 0, let first = window.first else { return 0 }
        func mean(from start: Int) -> Double {
            window[start..<start + part].reduce(0) { $0 + ($1 - first) } / Double(part)
        }
        let bend = abs(mean(from: 0) - 2 * mean(from: middle) + mean(from: count - part))
        let noise = Self.bendNoise * jitter() * (6 / Double(part)).squareRoot()
        return max(bend - max(noise - Self.maximumBend, 0), 0)
    }

    /// Of the ticks, as a standard deviation. By their second differences, so a changing tempo hardly matters.
    private func jitter() -> Double {
        guard window.count > 2 else { return 0 }
        var sum = 0.0
        for index in 2..<window.count {
            let difference = window[index - 2] - 2 * window[index - 1] + window[index]
            sum += difference * difference
        }
        return (sum / Double(window.count - 2) / 6).squareRoot()
    }

    /// By least squares: the interval of the ticks, and the time of the first one on the line, counted
    /// from that of the first tick.
    private static func line(_ ticks: [Double]) -> (slope: Double, start: Double) {
        guard let first = ticks.first, ticks.count > 1 else { return (0, 0) }
        let count = Double(ticks.count), middle = (count - 1) / 2
        var sum = 0.0, product = 0.0, index = 0.0
        for time in ticks {
            sum += time - first
            product += (index - middle) * (time - first)
            index += 1
        }
        let slope = product / (count * (count * count - 1) / 12)
        return (slope, sum / count - slope * middle)
    }

    private mutating func advancePosition() {
        positionBeat += 1
        if positionBeat == Self.beatsPerBar {
            positionBeat = 0
            positionBar += 1
        }
    }

    private mutating func record(_ beat: GridBeat) {
        if chunks.isEmpty || chunks[chunks.count - 1].isFull {
            chunks.append(Chunk())
        }
        chunks[chunks.count - 1].beats.append(beat)
        beatCount += 1
        if beatCount > Self.maxBeats {
            headSkip += 1
            beatCount -= 1
            if headSkip == chunks[0].beats.count {
                chunks.removeFirst()
                headSkip = 0
            }
        }
    }
}
