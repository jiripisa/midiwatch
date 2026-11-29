// Virtual MIDI sources to try MidiWatch without any device.
//
//   swift scripts/virtual-sources.swift [scenario] [seconds]   four devices playing at 120 BPM, for 60 s
//                                                              or as long as given (up to an hour)
//   swift scripts/virtual-sources.swift dense [seconds]        many notes: 4 sources, 10 channels
//   swift scripts/virtual-sources.swift load [seconds]         16 sources, 1,000 messages/s each, and
//                                                              10,000 messages/s more for one second
//
// Ctrl-C ends it early. At the end all notes are released, the sources go away, and the numbers of
// the messages each source sent are printed; MidiWatch's log has all but the clock.
//
// It only creates virtual sources: it opens no port and no destination, so it sends nothing to any
// device. Other applications see the sources like those of a device. They have the same unique IDs
// every time, so MidiWatch keeps their selection and settings. Times are absolute: the next message
// is due when it is due, however long the last one took.

import CoreMIDI
import Foundation

// MARK: - Time

let timebase = { var info = mach_timebase_info_data_t(); mach_timebase_info(&info); return info }()

func hostTime(nanoseconds: Int) -> UInt64 {
    UInt64(nanoseconds) * UInt64(timebase.denom) / UInt64(timebase.numer)
}

/// An ordinary thread wakes up to several milliseconds late, as the system puts timers together; that
/// would be 1 BPM. This one is woken on time, like that of an audio application.
func makeThreadOnTime() {
    var policy = thread_time_constraint_policy_data_t(
        period: 0, computation: UInt32(hostTime(nanoseconds: 500_000)),
        constraint: UInt32(hostTime(nanoseconds: 1_000_000)), preemptible: 1
    )
    let size = MemoryLayout.size(ofValue: policy) / MemoryLayout<integer_t>.size
    let status = withUnsafeMutablePointer(to: &policy) {
        $0.withMemoryRebound(to: integer_t.self, capacity: size) {
            thread_policy_set(
                pthread_mach_thread_np(pthread_self()), thread_policy_flavor_t(THREAD_TIME_CONSTRAINT_POLICY), $0,
                mach_msg_type_number_t(size)
            )
        }
    }
    if status != KERN_SUCCESS { print("the thread is an ordinary one, so the times are less exact: \(status)") }
}

/// 120.0 BPM has 48 ticks in a second; the result has no rounding that could add up.
func tickTime(_ tick: Int) -> Int { tick * 1_000_000_000 / 48 }

// MARK: - Ending

/// Written by the signal handlers' queue, read by the senders.
final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

let ended = Flag()
let signals = [SIGINT, SIGTERM, SIGHUP].map { number in
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
    source.setEventHandler { ended.set() }
    source.resume()
    return source
}

// MARK: - Sources

enum MIDI {
    /// Made with the first source.
    static let client = {
        var client = MIDIClientRef()
        let status = MIDIClientCreateWithBlock("MidiWatch virtual sources" as CFString, &client, nil)
        guard status == noErr else { fatalError("no MIDI client: \(status)") }
        return client
    }()
}

/// Used by one thread at a time.
final class Source: @unchecked Sendable {

    let name: String
    private let isMIDI2: Bool
    private let endpoint: MIDIEndpointRef
    private(set) var sent = 0
    private(set) var clocks = 0
    /// Channel and note.
    private var sounding: Set<[UInt8]> = []

    init(_ name: String, number: Int, isMIDI2: Bool = false) {
        self.name = name
        self.isMIDI2 = isMIDI2
        var endpoint = MIDIEndpointRef()
        let status = MIDISourceCreateWithProtocol(MIDI.client, name as CFString, isMIDI2 ? ._2_0 : ._1_0, &endpoint)
        guard status == noErr else { fatalError("no virtual source: \(status)") }
        self.endpoint = endpoint
        if MIDIObjectSetIntegerProperty(endpoint, kMIDIPropertyUniqueID, Int32(716_000_000 + number)) != noErr {
            print("\(name): its usual ID is taken, so it has another one")
        }
    }

    /// Sends one message, in one or more packets, and returns when the system has it.
    func send(_ packets: [[UInt32]]) {
        var list = MIDIEventList()
        var packet = MIDIEventListInit(&list, isMIDI2 ? ._2_0 : ._1_0)
        let now = mach_absolute_time()
        for words in packets {
            packet = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, packet, now, words.count, words)
        }
        // "Received": as a driver that passes on what its device sent.
        let status = MIDIReceivedEventList(endpoint, &list)
        guard status == noErr else { fatalError("not sent: \(status)") }
        sent += 1
        guard let word = packets.first?.first else { return }
        if word == 0x10F8_0000 { clocks += 1 }
        if !isMIDI2, word >> 28 == 2 {
            let status = word >> 20 & 0xF, key = [UInt8(word >> 16 & 0xF), UInt8(word >> 8 & 0x7F)]
            if status == 9, word & 0x7F > 0 { sounding.insert(key) } else if status == 8 || status == 9 { sounding.remove(key) }
        }
    }

    func releaseNotes() {
        for key in sounding.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
            send([[0x2080_0040 | UInt32(key[0]) << 16 | UInt32(key[1]) << 8]])
        }
    }

    func dispose() { MIDIEndpointDispose(endpoint) }

    var report: String { "\(name): \(sent) messages, \(clocks) of them clock" }
}

// MARK: - Messages

typealias Message = [[UInt32]]

/// `channel` from 1, as devices show it.
func channelMessage(_ status: UInt32, _ channel: Int, _ data1: Int, _ data2: Int) -> Message {
    [[0x2000_0000 | (status | UInt32(channel - 1)) << 16 | UInt32(data1) << 8 | UInt32(data2)]]
}

func system(_ status: UInt32) -> Message { [[0x1000_0000 | status << 16]] }

/// Without F0 and F7, at most 6 bytes in a packet.
func sysEx(_ bytes: [UInt8]) -> Message {
    let parts = stride(from: 0, to: bytes.count, by: 6).map { Array(bytes[$0..<min($0 + 6, bytes.count)]) }
    return parts.enumerated().map { index, part in
        let isFirst = index == 0, isLast = index == parts.count - 1
        let status: UInt32 = isFirst && isLast ? 0 : isFirst ? 1 : isLast ? 3 : 2
        let padded = part.map(UInt32.init) + Array(repeating: 0, count: 6 - part.count)
        return [
            0x3000_0000 | status << 20 | UInt32(part.count) << 16 | padded[0] << 8 | padded[1],
            padded[2] << 24 | padded[3] << 16 | padded[4] << 8 | padded[5],
        ]
    }
}

struct Event {
    let time: Int
    let source: Int
    let message: Message
}

struct Score {
    var events: [Event] = []

    mutating func add(_ source: Int, _ time: Int, _ message: Message) {
        events.append(Event(time: time, source: source, message: message))
    }

    mutating func controller(_ source: Int, _ tick: Int, _ channel: Int, _ number: Int, _ value: Int) {
        add(source, tickTime(tick), channelMessage(0xB0, channel, number, value))
    }

    mutating func pitchBend(_ source: Int, _ tick: Int, _ channel: Int, _ value: Int) {
        add(source, tickTime(tick), channelMessage(0xE0, channel, value & 0x7F, value >> 7))
    }

    mutating func note(_ source: Int, _ time: Int, _ channel: Int, _ note: Int, _ velocity: Int, gate: Int) {
        add(source, time, channelMessage(0x90, channel, note, velocity))
        add(source, time + gate, channelMessage(0x80, channel, note, 64))
    }

    /// In the order of their times, those of the same time as they were added; what is not over at
    /// `end` is left to `releaseNotes`.
    func ordered(until end: Int) -> [Event] {
        events.enumerated().filter { $0.element.time < end }
            .sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }.map(\.element)
    }
}

func wave(_ tick: Int, period: Int, range: ClosedRange<Int>) -> Int {
    let phase = Double(tick % period) / Double(period)
    return range.lowerBound + Int((1 - cos(phase * 2 * .pi)) / 2 * Double(range.upperBound - range.lowerBound) + 0.5)
}

// MARK: - The scenario

/// A sequencer with clock and three tracks, an arpeggiator, a synthesizer whose filter is turned,
/// and a controller. All play in time.
func scenario(seconds: Int) -> Score {
    let (sequencer, arpeggiator, synthesizer, controller) = (0, 1, 2, 3)
    let ticks = seconds * 48 + 1, sixteenth = 6, bar = 96
    var score = Score()
    // Start comes before the tick it belongs to.
    score.add(sequencer, 0, system(0xFA))
    for tick in 0..<ticks {
        score.add(sequencer, tickTime(tick), system(0xF8))
    }
    let melody = [60, 67, 72, 70, 63, 67, 75, 74], chords = [[48, 51, 55], [46, 50, 53], [44, 48, 51], [43, 47, 50]]
    for step in 0..<ticks / sixteenth {
        let tick = step * sixteenth, time = tickTime(tick), inBar = step % 16
        // Melody on channel 1: each note has its gate, from a sixteenth of a step to two and a half.
        if step % 2 == 0 {
            let number = step / 2
            score.note(sequencer, time, 1, melody[number % 8], 40 + number * 29 % 88, gate: tickTime([1, 3, 6, 10, 15][number % 5]))
        }
        // Chords on channel 2, held for most of a bar.
        if inBar == 0 {
            for (index, note) in chords[step / 16 % 4].enumerated() {
                score.note(sequencer, time, 2, note, 70 + index * 20, gate: tickTime(bar - 9))
            }
        }
        // Drums on channel 10.
        if inBar % 4 == 0 { score.note(sequencer, time, 10, 36, 120, gate: tickTime(3)) }
        if inBar % 8 == 4 { score.note(sequencer, time, 10, 38, 100, gate: tickTime(3)) }
        if step % 2 == 0 { score.note(sequencer, time, 10, 42, [90, 45, 70, 45][step / 2 % 4], gate: tickTime(1)) }
        // The arpeggiator, on two channels with a program change every eight bars.
        score.note(arpeggiator, time, 1, 60 + [0, 3, 7, 10, 12, 15][step % 6] + step / 32 % 3 * 2, 50 + step * 13 % 70, gate: tickTime(4))
        if step % 3 == 0 { score.note(arpeggiator, time, 3, 36 + [0, 7, 3][step / 3 % 3], 100, gate: tickTime(12)) }
        if step % 128 == 0 { score.add(arpeggiator, time, channelMessage(0xC0, 1, step / 128 % 8, 0)) }
        // The synthesizer's filter as CC 74, then as NRPN 123, four bars each.
        if step / 64 % 2 == 0 {
            score.controller(synthesizer, tick, 1, 74, wave(step, period: 32, range: 0...127))
        } else {
            let value = wave(step, period: 32, range: 0...1023)
            score.controller(synthesizer, tick, 1, 99, 0)
            score.controller(synthesizer, tick, 1, 98, 123)
            score.controller(synthesizer, tick, 1, 6, value >> 7)
            score.controller(synthesizer, tick, 1, 38, value & 0x7F)
        }
        if inBar == 0 {
            let length = step / 16 % 2 == 0 ? 4 : 20
            // 7D is the manufacturer ID for tests.
            score.add(synthesizer, time, sysEx([0x7D] + (0..<UInt8(length)).map { $0 &* 5 & 0x7F }))
        }
        // The controller: a key with pitch bend and pressure, and its knobs in turn.
        if inBar == 0 { score.note(controller, time, 1, 55 + step / 16 % 5, 96, gate: tickTime(60)) }
        if inBar < 10 {
            score.pitchBend(controller, tick, 1, wave(step, period: 10, range: 8_192...14_000))
            score.add(controller, time, channelMessage(0xD0, 1, wave(step, period: 10, range: 0...110), 0))
        }
        score.controller(controller, tick, 1, 20 + step / 16 % 8, wave(step, period: 16, range: 10...120))
        score.controller(controller, tick + 3, 1, 1, wave(step, period: 48, range: 0...127))
    }
    return score
}

// MARK: - Many notes

/// On each channel 64 notes per second, of 50 ms to 1 s, and a clock.
func dense(seconds: Int, channels: [Int]) -> Score {
    var score = Score(), random = SplitMix(state: 1)
    score.add(0, 0, system(0xFA))
    for tick in 0...seconds * 48 { score.add(0, tickTime(tick), system(0xF8)) }
    for (source, count) in channels.enumerated() {
        for channel in 1...count {
            var busyUntil = Array(repeating: 0, count: 128)
            for number in 0..<seconds * 64 {
                let time = (number * 4 + channel) * 1_000_000_000 / 256
                let free = (36...96).filter { busyUntil[$0] < time }
                guard let note = free.randomElement(using: &random) else { continue }
                let gate = Int.random(in: 50_000_000...1_000_000_000, using: &random)
                busyUntil[note] = time + gate
                score.note(source, time, channel, note, Int.random(in: 20...127, using: &random), gate: gate)
            }
        }
    }
    return score
}

/// The same numbers every time.
struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

// MARK: - The load

/// One of `LoadRun`'s messages in MonitorEngineLoadTests.swift, which carries the number `n`. From
/// 262,144 on the MIDI 1.0 numbers begin again, as 14 bits and a channel hold no more.
func loadMessage(_ n: Int, isMIDI2: Bool) -> Message {
    let status: UInt32 = [0x90, 0x80, 0xB0, 0xE0][n % 4]
    if isMIDI2 {
        let data: UInt32 = n % 4 < 2 ? UInt32(n) << 16 : UInt32(n)
        return [[0x4000_0000 | status << 16 | (n % 4 == 3 ? 0 : 0x4A00), data]]
    }
    return [[0x2000_0000 | (status | UInt32(n >> 14 & 0xF)) << 16 | UInt32(n >> 7 & 0x7F) << 8 | UInt32(n & 0x7F)]]
}

func sendLoad(_ source: Source, isMIDI2: Bool, seconds: Int, hasBurst: Bool, from start: UInt64) {
    var n = 0
    for millisecond in 0..<seconds * 1_000 where !ended.isSet {
        let isBurst = hasBurst && millisecond / 1_000 == seconds / 2
        for part in 0..<(isBurst ? 11 : 1) {
            mach_wait_until(start + hostTime(nanoseconds: millisecond * 1_000_000 + part * 90_000))
            source.send(loadMessage(n, isMIDI2: isMIDI2))
            n += 1
        }
    }
    // Each note that begins ends in the same four messages.
    while n % 4 != 0 {
        source.send(loadMessage(n, isMIDI2: isMIDI2))
        n += 1
    }
    source.releaseNotes()
}

// MARK: - Running

/// Time for the applications to connect to what is new.
let leadSeconds = 3

func play(_ score: Score, seconds: Int, _ sources: [Source]) {
    let events = score.ordered(until: seconds * 1_000_000_000)
    print("playing for \(seconds) s, in \(leadSeconds) s (Ctrl-C ends it)")
    fflush(stdout)
    let start = mach_absolute_time() + hostTime(nanoseconds: leadSeconds * 1_000_000_000)
    for event in events {
        mach_wait_until(start + hostTime(nanoseconds: event.time))
        if ended.isSet { break }
        sources[event.source].send(event.message)
    }
    for source in sources { source.releaseNotes() }
    sources.first?.send(system(0xFC))
}

/// Runs it on a thread of its own.
func onTimeThread(_ body: @escaping @Sendable () -> Void) -> DispatchSemaphore {
    let done = DispatchSemaphore(value: 0)
    let thread = Thread { makeThreadOnTime(); body(); done.signal() }
    thread.qualityOfService = .userInteractive
    thread.start()
    return done
}

var arguments = Array(CommandLine.arguments.dropFirst())
// For a test: prints the first messages of `load` as words, MIDI 1.0 then 2.0, and makes no source.
if arguments.count == 2, arguments[0] == "load-words", let count = Int(arguments[1]), count > 0 {
    var lines = ""
    for n in 0..<count {
        let words = [false, true].flatMap { loadMessage(n, isMIDI2: $0).flatMap { $0 } }
        lines += words.map { String($0, radix: 16) }.joined(separator: " ") + "\n"
    }
    print(lines, terminator: "")
    exit(0)
}
let mode = ["scenario", "dense", "load"].contains(arguments.first) ? arguments.removeFirst() : "scenario"
let secondsText = arguments.isEmpty ? "60" : arguments.removeFirst()
guard let seconds = Int(secondsText), (1...3_600).contains(seconds), arguments.isEmpty else {
    print("usage: swift scripts/virtual-sources.swift [scenario | dense | load] [seconds]")
    exit(2)
}

let sources: [Source]
switch mode {
case "dense":
    let channels = [3, 3, 2, 2]
    let made = channels.indices.map { Source("Virtual Dense \($0 + 1)", number: 20 + $0) }
    sources = made
    onTimeThread { play(dense(seconds: seconds, channels: channels), seconds: seconds, made) }.wait()
case "load":
    let made = (0..<16).map { Source("Virtual Load \($0 + 1)", number: 100 + $0, isMIDI2: $0 % 2 == 1) }
    sources = made
    let start = mach_absolute_time() + hostTime(nanoseconds: leadSeconds * 1_000_000_000)
    print("sending for \(seconds) s, in \(leadSeconds) s (Ctrl-C ends it)")
    fflush(stdout)
    let threads = made.enumerated().map { index, source in
        onTimeThread { sendLoad(source, isMIDI2: index % 2 == 1, seconds: seconds, hasBurst: index == 0, from: start) }
    }
    for thread in threads { thread.wait() }
default:
    let names = ["Virtual Sequencer", "Virtual Arpeggiator", "Virtual Synthesizer", "Virtual Controller"]
    let made = names.enumerated().map { Source($1, number: 1 + $0) }
    sources = made
    onTimeThread { play(scenario(seconds: seconds), seconds: seconds, made) }.wait()
}
// Lets the receivers take the last ones before their sources go.
Thread.sleep(forTimeInterval: 0.5)
for source in sources {
    source.dispose()
    print(source.report)
}
