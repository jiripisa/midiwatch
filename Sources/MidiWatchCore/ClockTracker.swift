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
    /// That many ticks in a row off the line of those before them, by more than that part of its
    /// interval and to one side, have another tempo, or came after others failed to come.
    static let breakTicks = 6
    static let breakDistance = 0.25
    /// The line that a break is seen against needs so many.
    static let lineTicks = 12
    /// The shown tempo stays until the measured one is farther from it. More than half of the 0.1 it is
    /// rounded to, or it would flicker at a tempo halfway between two such values.
    static let shownTolerance = 0.08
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
            window.removeAll(keepingCapacity: true)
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
        if transport != .playing { window.removeAll(keepingCapacity: true) }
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

    private mutating func measureTempo(_ time: Double) {
        window.append(time)
        if window.count > Self.bpmWindowTicks { window.removeFirst() }
        let isOff = endsOffLine()
        if isOff.all { window.removeFirst(window.count - Self.breakTicks) }
        // The last tick alone must not bend the line.
        guard !isOff.last, window.count >= Self.bpmMinimumTicks else { return }
        let interval = Self.line(window[...]).slope
        guard interval > 0 else { return }
        let new = 60 / (Double(Self.ticksPerBeat) * interval)
        tempo = new
        if let shown = shownTempo, abs(new - shown) <= Self.shownTolerance { return }
        shownTempo = (new * 10).rounded() / 10
    }

    /// Whether the last tick, and all the last ones, are off the line of those before; see `breakTicks`.
    private func endsOffLine() -> (last: Bool, all: Bool) {
        let count = window.count - Self.breakTicks
        guard count >= Self.lineTicks, let first = window.first, let last = window.last else { return (false, false) }
        let line = Self.line(window[..<count])
        func offset(_ index: Int) -> Double { window[index] - first - line.start - line.slope * Double(index) }
        let distance = line.slope * Self.breakDistance
        let side = offset(window.count - 1)
        guard last > first, abs(side) > distance else { return (false, false) }
        return (true, (count..<window.count).allSatisfy { offset($0) * (side < 0 ? -1 : 1) > distance })
    }

    /// By least squares: the interval of the ticks, and the time of the first one on the line, counted
    /// from that of the first tick.
    private static func line(_ ticks: ArraySlice<Double>) -> (slope: Double, start: Double) {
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
