import CoreMIDI
import Darwin
import Foundation
import Synchronization
import Testing
@testable import MidiWatchCore
@testable import MidiWatchCapture

/// The engine on real CoreMIDI, through private virtual sources that the tests create. Nothing
/// is sent to any destination.
@Suite("MonitorEngine with CoreMIDI", .serialized)
struct MonitorEngineLoadTests {

    @Test("A source that goes away and comes back goes on in the same history, after a gap")
    func sourceComesBack() async throws {
        let source = TestSource(._1_0)
        let engine = MonitorEngine(capture: MIDICapture {})
        engine.setSelection([source.id])
        engine.start()
        source.send([[0x2090_3C64]])
        #expect(await waitUntil { engine.count(source.id) == 1 })
        source.dispose()
        engine.portDisappeared(source.id)
        #expect(engine.summary(source.id)?.isOnline == false)
        #expect(engine.read(source.id) { $0.notes.sounding().isEmpty } == true)

        let again = TestSource(._1_0, id: source.id)
        defer { again.dispose() }
        engine.portReappeared(source.id)
        again.send([[0x20B0_4A05]])
        #expect(await waitUntil { engine.count(source.id) == 3 })
        #expect(engine.lines(source.id).map(\.isGap) == [false, true, false])
        #expect(engine.summary(source.id)?.isOnline == true)
    }

    @Test("Replugging within one notification, reported to nobody, ends held notes and marks the gap")
    func quickReplug() async throws {
        let source = TestSource(._1_0)
        let capture = MIDICapture {}
        let engine = MonitorEngine(capture: capture)
        engine.setSelection([source.id])
        engine.start()
        source.send([[0x2090_3C64]])
        #expect(await waitUntil { engine.count(source.id) == 1 })
        source.dispose()
        let again = TestSource(._1_0, id: source.id)
        defer { again.dispose() }
        #expect(await waitUntil { engine.count(source.id) == 2 })
        #expect(engine.read(source.id) { $0.notes.sounding().isEmpty } == true)
        again.send([[0x20B0_4A05]])
        #expect(await waitUntil { engine.count(source.id) == 3 })
        #expect(engine.lines(source.id).map(\.isGap) == [false, true, false])
        #expect(engine.summary(source.id)?.isOnline == true)
    }

    @Test("A link refused after a protocol change ends held notes, and goes on after one gap")
    func refusedRelink() async throws {
        let isRefused = Atomic<Bool>(false)
        let source = TestSource(._1_0)
        defer { source.dispose() }
        let capture = MIDICapture(onSetupChanged: {}, connectSource: { port, endpoint, refCon in
            isRefused.load(ordering: .acquiring)
                ? OSStatus(kMIDIServerStartErr) : MIDIPortConnectSource(port, endpoint, refCon)
        })
        let engine = MonitorEngine(capture: capture)
        engine.setSelection([source.id])
        engine.start()
        source.send([[0x2090_3C64]])
        #expect(await waitUntil { engine.count(source.id) == 1 })
        isRefused.store(true, ordering: .releasing)
        source.setProtocol(._2_0)
        #expect(await waitUntil { engine.read(source.id) { $0.notes.sounding().isEmpty } == true })
        #expect(await waitUntil { engine.summary(source.id)?.linkFailed == true })
        isRefused.store(false, ordering: .releasing)
        #expect(await waitUntil { engine.summary(source.id)?.linkFailed == false })
        source.send([[0x40B0_4A00, 0x1234_5678]], as: ._2_0)
        #expect(await waitUntil { engine.count(source.id) == 3 })
        #expect(engine.lines(source.id).map(\.isGap) == [false, true, false])
    }

    @Test("Several replugs give a gap each, in front of what came after them")
    func severalReplugs() async throws {
        var source = TestSource(._1_0)
        defer { source.dispose() }
        let id = source.id
        let engine = MonitorEngine(capture: MIDICapture {})
        engine.setSelection([id])
        engine.start()
        for round in 1...10 {
            source.send((0..<50).map { [$0 == 0 ? 0x2090_3C64 : 0x20B0_4A00 | UInt32($0)] })
            #expect(await waitUntil { engine.count(id) == round * 51 - 1 })
            source.dispose()
            source = TestSource(._1_0, id: id)
            engine.portReappeared(id)
        }
        #expect(await waitUntil { engine.count(id) == 510 })
        let lines = engine.lines(id)
        #expect(lines.map(\.isGap) == (0..<510).map { $0 % 51 == 50 })
        #expect(lines.map(\.time) == lines.map(\.time).sorted())
        #expect(engine.read(id) { $0.notes.sounding().isEmpty } == true)
        #expect(engine.summary(id)?.lost == 0)
    }

    @Test("A source absent at start is connected when it appears; stop ends the flow")
    func absentThenStop() async throws {
        let absent = TestSource(._2_0)
        absent.dispose()
        let engine = MonitorEngine(capture: MIDICapture {})
        engine.setSelection([absent.id])
        engine.start()
        #expect(engine.summary(absent.id)?.isOnline == false)

        let source = TestSource(._2_0, id: absent.id)
        defer { source.dispose() }
        engine.portReappeared(source.id)
        source.send([[0x40B0_4A00, 0x1234_5678]])
        #expect(await waitUntil { engine.count(source.id) == 1 })
        engine.stop()
        source.send([[0x40B0_4A00, 0x8765_4321]])
        try await Task.sleep(for: .milliseconds(100))
        engine.start()
        source.send([[0x40B0_4A00, 0x1111_1111]])
        #expect(await waitUntil { engine.count(source.id) == 3 })
        let lines = engine.lines(source.id)
        #expect(lines.map(\.isGap) == [false, true, false])
        #expect(lines.last.map(\.raw) == UMPDecoder.decode(FakeSource.packet([0x40B0_4A00, 0x1111_1111])))
    }

    @Test("16 sources at 1,000 messages/s, a burst of 10,000 messages/s and a blocked main thread lose nothing",
          .timeLimit(.minutes(2)))
    func load() async throws {
        let mainBlock = Mutex<Double>(0)
        let run = LoadRun(seconds: 10, burst: 5..<6)
        // The main thread is blocked from second 3 to second 8, so all through the burst.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            let start = uptime()
            precondition(Thread.isMainThread)
            Thread.sleep(forTimeInterval: 5)
            mainBlock.withLock { $0 = uptime() - start }
        }
        let result = try await run.perform()
        #expect(mainBlock.withLock { $0 } >= 5)
        #expect(result.sent.reduce(0, +) == 16 * 10_000 + 10_000)
        // The senders kept to the clock: neither all at once nor too slow.
        #expect(result.duration > 9.9 && result.duration < 12)
        result.check()
        print("LOAD TEST: \(result.description)")
    }

    @Test("A reader on the main thread at 60 Hz does not slow the engine down", .timeLimit(.minutes(2)))
    func reader() async throws {
        let quiet = try await LoadRun(seconds: 3, burst: nil).perform()
        quiet.check()
        let frames = Mutex<[Double]>([])
        let read = try await LoadRun(seconds: 3, burst: nil).perform { engine in
            // What a frame of the UI takes: all summaries, then each port's roll, log and knobs.
            let start = uptime()
            for summary in engine.summaries() {
                let now = engine.now
                let drawn = engine.read(summary.id) { state in
                    state.notes.spans(in: (now - 8)...now).count
                        + state.history.entries(matching: Set(MessageKind.allCases), limit: 50, before: nil).count
                        + state.channels.values.reduce(0) { $0 + $1.knobs.count }
                }
                precondition(Thread.isMainThread && drawn != nil)
            }
            frames.withLock { $0.append(uptime() - start) }
        }
        read.check()
        let times = frames.withLock { $0.sorted() }
        #expect(times.count > 60)
        print("60 HZ READER: without: \(quiet.description)")
        print("60 HZ READER: with:    \(read.description)")
        print("60 HZ READER: \(times.count) frames, median \(ms(times[times.count / 2])), worst \(ms(times.last ?? 0))")
        #expect(read.percentile(0.99) < quiet.percentile(0.99) + 0.020)
    }
}

private func uptime() -> Double {
    Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9
}

private func ms(_ seconds: Double) -> String { String(format: "%.2f ms", seconds * 1_000) }

/// 16 sources, half of each protocol, each with a thread that sends 1,000 numbered messages per
/// second; the first source sends 10,000 more per second during `burst`.
private struct LoadRun {
    let seconds: Int
    /// In seconds from the start.
    let burst: Range<Int>?

    struct Result {
        let engine: MonitorEngine
        let ports: [PortID]
        let sent: [Int]
        let duration: Double
        /// From a message's timestamp until it was in the state, sorted.
        let delays: [Double]

        func percentile(_ fraction: Double) -> Double {
            delays.isEmpty ? 0 : delays[min(delays.count - 1, Int(Double(delays.count) * fraction))]
        }

        /// Every number arrived, in order, on every port.
        func check() {
            for (port, expected) in zip(ports, sent) {
                #expect(expected < 100_000, "more would leave the history")
                let numbers = engine.read(port) { state in
                    (0..<state.history.count).map { state.history.entry(id: $0).flatMap { number($0.raw) } }
                }
                #expect(numbers?.count == expected)
                #expect(numbers == Array(0..<expected))
                #expect(engine.summary(port)?.lost == 0)
                #expect(engine.summary(port)?.linkFailed == false)
            }
            #expect(delays.count == sent.reduce(0, +))
        }

        var description: String {
            "\(delays.count) messages in \(String(format: "%.2f s", duration)), from message to state: "
                + "median \(ms(percentile(0.5))), p99 \(ms(percentile(0.99))), "
                + "p99.9 \(ms(percentile(0.999))), worst \(ms(delays.last ?? 0))"
        }
    }

    func perform(frame: (@Sendable @MainActor (MonitorEngine) -> Void)? = nil) async throws -> Result {
        let sources = (0..<16).map { TestSource($0.isMultiple(of: 2) ? ._1_0 : ._2_0) }
        defer { for source in sources { source.dispose() } }
        let collector = Delays()
        let engine = MonitorEngine(capture: MIDICapture {}, onApplied: { _, delay in collector.add(delay) })
        engine.setSelection(Set(sources.map(\.id)))
        engine.start()

        let start = uptime()
        let sent = sources.map { _ in SentCount() }
        let group = DispatchGroup()
        let (seconds, burst) = (seconds, burst)
        for (index, source) in sources.enumerated() {
            group.enter()
            let thread = Thread {
                sent[index].set(Self.send(source, seconds: seconds, burst: index == 0 ? burst : nil))
                group.leave()
            }
            thread.qualityOfService = .userInteractive
            thread.start()
        }
        let frames = Task { @MainActor in
            guard let frame else { return }
            while !Task.isCancelled {
                frame(engine)
                try? await Task.sleep(for: .microseconds(16_667))
            }
        }
        await withCheckedContinuation { continuation in
            group.notify(queue: .global()) { continuation.resume() }
        }
        let duration = uptime() - start
        let total = sent.reduce(0) { $0 + $1.value }
        _ = await waitUntil(timeout: .seconds(10)) { collector.count >= total }
        frames.cancel()
        await frames.value
        // Messages sent twice would come now.
        try await Task.sleep(for: .milliseconds(50))
        engine.stop()
        return Result(
            engine: engine, ports: sources.map(\.id), sent: sent.map(\.value),
            duration: duration, delays: collector.sorted
        )
    }

    /// Sends on real time: each message has its own due time, and a late one does not move the next.
    private static func send(_ source: TestSource, seconds: Int, burst: Range<Int>?) -> Int {
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        let start = mach_absolute_time()
        func wait(_ microseconds: Int) {
            mach_wait_until(start + UInt64(microseconds) * 1_000 * UInt64(base.denom) / UInt64(base.numer))
        }
        var n = 0
        for millisecond in 0..<seconds * 1_000 {
            let isBurst = burst?.contains(millisecond / 1_000) == true
            for part in 0..<(isBurst ? 11 : 1) {
                wait(millisecond * 1_000 + part * 90)
                source.send(message: message(n, source.isMIDI2), count: source.isMIDI2 ? 2 : 1)
                n += 1
            }
        }
        wait(seconds * 1_000_000)
        return n
    }

    /// A note on, note off, controller or pitch bend message that carries the number `n`.
    private static func message(_ n: Int, _ isMIDI2: Bool) -> (UInt32, UInt32) {
        let status: UInt32 = [0x90, 0x80, 0xB0, 0xE0][n % 4]
        if isMIDI2 {
            // The notes carry it in their 16-bit velocities, the others in their 32-bit values.
            let data: UInt32 = n % 4 < 2 ? UInt32(n) << 16 : UInt32(n)
            return (0x4000_0000 | status << 16 | (n % 4 == 3 ? 0 : 0x4A00), data)
        }
        // 14 bits in the data bytes, the rest in the channel. Some controllers are NRPN parts.
        return (0x2000_0000 | (status | UInt32(n >> 14)) << 16 | UInt32(n >> 7 & 0x7F) << 8 | UInt32(n & 0x7F), 0)
    }
}

/// The number that `LoadRun.message` put into a message.
private func number(_ message: MIDIMessage) -> Int? {
    func number(_ key: ChannelKey, _ high: UInt8, _ value: ControlValue) -> Int {
        value.bits == 7 ? Int(key.channel) << 14 | Int(high) << 7 | Int(value.raw) : Int(value.raw)
    }
    switch message {
    case .noteOn(let key, let note, let velocity), .noteOff(let key, let note, let velocity):
        return number(key, note, velocity)
    case .controller(let key, let controller, let value):
        return number(key, controller, value)
    case .pitchBend(let key, let value):
        // Data byte 1 is the low one here.
        return value.bits == 14
            ? Int(key.channel) << 14 | Int(value.raw & 0x7F) << 7 | Int(value.raw >> 7) : Int(value.raw)
    default:
        return nil
    }
}

private final class Delays: Sendable {
    private let values = Mutex<[Double]>([])
    func add(_ value: Double) { values.withLock { $0.append(value) } }
    var count: Int { values.withLock { $0.count } }
    var sorted: [Double] { values.withLock { $0.sorted() } }
}

private final class SentCount: Sendable {
    private let storage = Mutex(0)
    var value: Int { storage.withLock { $0 } }
    func set(_ value: Int) { storage.withLock { $0 = value } }
}
