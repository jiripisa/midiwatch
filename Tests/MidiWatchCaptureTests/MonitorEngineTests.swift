import Darwin
import Foundation
import Synchronization
import Testing
@testable import MidiWatchCore
@testable import MidiWatchCapture

let portA = PortID(rawValue: 1), portB = PortID(rawValue: 2)

func waitUntil(timeout: Duration = .seconds(5), _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        if ContinuousClock.now >= deadline { return false }
        try? await Task.sleep(for: .milliseconds(2))
    }
    return true
}

extension MonitorEngine {
    func summary(_ port: PortID) -> PortSummary? { summaries().first { $0.id == port } }

    func count(_ port: PortID) -> Int { read(port) { $0.history.count } ?? 0 }

    /// The whole history in order, as (is it a gap, what arrived).
    func lines(_ port: PortID) -> [LogEntry] {
        read(port) { state in (0..<state.history.count).compactMap { state.history.entry(id: $0) } } ?? []
    }
}

private let noteOn: UInt32 = 0x2090_3C64, noteOff: UInt32 = 0x2080_3C40
private func cc(_ value: Int) -> UInt32 { 0x20B0_4A00 | UInt32(value) }

private func seconds(_ hostTime: UInt64) -> Double {
    var base = mach_timebase_info_data_t()
    mach_timebase_info(&base)
    return Double(hostTime) * Double(base.numer) / Double(base.denom) / 1e9
}

@Suite("MonitorEngine")
struct MonitorEngineTests {

    private func running(_ source: FakeSource, _ ports: Set<PortID> = [portA]) -> MonitorEngine {
        let engine = MonitorEngine(capture: source)
        engine.setSelection(ports)
        engine.start()
        return engine
    }

    @Test("Messages reach the state with their times in host seconds")
    func messagesReachState() async throws {
        let source = FakeSource()
        let engine = running(source)
        let before = try #require(engine.summary(portA))
        #expect(before.firstSeen == nil && before.lastActivity == 0 && before.isOnline && !before.linkFailed)
        let first = mach_absolute_time() - 1_000, second = mach_absolute_time()
        source.push(portA, noteOn, at: first)
        source.push(portA, cc(5), at: second)
        #expect(await waitUntil { engine.count(portA) == 2 })
        let after = try #require(engine.summary(portA))
        #expect(after.version != before.version)
        // The order of the operations in a conversion makes the last bits.
        #expect(abs(try #require(after.firstSeen) - seconds(first)) < 1e-8)
        #expect(abs(after.lastActivity - seconds(second)) < 1e-8)
        #expect(engine.read(portA) { $0.notes.sounding().count } == 1)
        #expect(engine.lines(portA).map(\.time) == [after.firstSeen, after.lastActivity])
        #expect(after.lastActivity <= engine.now)
    }

    @Test("Active Sensing and NOOP are no activity; a message changes the version each time")
    func activeSensing() async throws {
        let source = FakeSource()
        let engine = running(source)
        let before = try #require(engine.summary(portA)).version
        source.push(portA, 0x10FE_0000)
        source.push(portA, 0)
        try await Task.sleep(for: .milliseconds(20))
        #expect(engine.summary(portA)?.version == before)
        #expect(engine.summary(portA)?.firstSeen == nil)
        source.push(portA, 0x10F8_0000)
        #expect(await waitUntil { engine.summary(portA)?.firstSeen != nil })
        #expect(engine.summary(portA)?.version != before)
    }

    @Test("Nothing is monitored before start; a selection made while stopped is only remembered")
    func beforeStart() {
        let source = FakeSource()
        let engine = MonitorEngine(capture: source)
        engine.setSelection([portA, portB])
        #expect(!engine.isRunning && engine.summaries().isEmpty && source.connects.isEmpty)
        #expect(engine.read(portA) { _ in 1 } == nil)
        engine.start()
        #expect(engine.isRunning)
        #expect(source.connected == [portA, portB])
        #expect(engine.summaries().map(\.id) == [portA, portB])
        engine.start()
        #expect(source.connects.count == 2)
    }

    @Test("now is the host time while running, and frozen while stopped")
    func now() async throws {
        let engine = MonitorEngine(capture: FakeSource())
        let initial = engine.now
        try await Task.sleep(for: .milliseconds(5))
        #expect(engine.now == initial)
        engine.start()
        let low = seconds(mach_absolute_time()), now = engine.now, high = seconds(mach_absolute_time())
        // 10 ns, as this conversion and the engine's round differently and can read the same tick.
        #expect(low - 1e-8 <= now && now <= high + 1e-8)
        engine.stop()
        let stopped = engine.now
        #expect(stopped >= now && stopped <= seconds(mach_absolute_time()) + 1e-8)
        try await Task.sleep(for: .milliseconds(5))
        engine.reset()
        engine.stop()
        #expect(engine.now == stopped)
        engine.start()
        #expect(engine.now > stopped)
    }

    @Test("Stop takes in what had arrived, ends held notes at now and disconnects")
    func stop() {
        let source = FakeSource()
        let engine = running(source)
        source.push(portA, noteOn)
        source.push(portA, 0x20A0_3C22)
        for n in 0..<100 { source.push(portA, cc(n)) }
        engine.stop()
        #expect(!engine.isRunning)
        #expect(engine.count(portA) == 102)
        #expect(source.connected.isEmpty && source.disconnects == [portA])
        #expect(engine.read(portA) { $0.notes.sounding().isEmpty } == true)
        #expect(engine.read(portA) { $0.notes.spans(in: 0...engine.now).first?.end } == engine.now)
        #expect(engine.read(portA) { $0.channels.values.allSatisfy(\.polyPressure.isEmpty) } == true)
    }

    @Test("What comes after stop, or is left in the ring, never appears", arguments: [false, true])
    func leftovers(reusesRings: Bool) async throws {
        let source = FakeSource(reusesRings: reusesRings)
        let engine = running(source)
        source.push(portA, cc(1))
        engine.stop()
        #expect(engine.count(portA) == 1)
        for n in 2..<50 { source.push(portA, cc(n)) }
        try await Task.sleep(for: .milliseconds(20))
        #expect(engine.count(portA) == 1)
        engine.start()
        source.push(portA, cc(100))
        #expect(await waitUntil { engine.count(portA) == 3 })
        try await Task.sleep(for: .milliseconds(20))
        let lines = engine.lines(portA)
        #expect(lines.map(\.isGap) == [false, true, false])
        #expect(lines.map(\.raw).last == UMPDecoder.decode(FakeSource.packet([cc(100)])))
    }

    @Test("What a reset leaves in a reused ring of a stopped port never appears either")
    func leftoversAfterReset() async throws {
        let source = FakeSource(reusesRings: true)
        let engine = running(source)
        engine.stop()
        source.push(portA, cc(1))
        engine.reset()
        source.push(portA, cc(2))
        engine.start()
        source.push(portA, cc(3))
        #expect(await waitUntil { engine.count(portA) > 0 })
        try await Task.sleep(for: .milliseconds(20))
        #expect(engine.lines(portA).map(\.raw) == [UMPDecoder.decode(FakeSource.packet([cc(3)]))])
    }

    @Test("A SysEx interrupted by stop is not continued after start")
    func interruptedSysEx() async {
        let source = FakeSource()
        let engine = running(source)
        source.push(portA, 0x3016_0102, 0x0304_0506)
        engine.stop()
        engine.start()
        source.push(portA, 0x3032_0708, 0)
        source.push(portA, cc(1))
        #expect(await waitUntil { engine.count(portA) == 4 })
        #expect(engine.lines(portA).map { $0.isGap ? "GAP" : "\(Formatting.log($0).message) \(Formatting.log($0).value)" }
            == ["SysEx, unfinished 7 bytes", "GAP", "SysEx fragment 3 bytes, without its start", "CC 74 1"])
    }

    @Test("A SysEx interrupted by unplugging or by a new link leaves a line before the interruption")
    func interruptedSysExLines() async {
        let source = FakeSource()
        let engine = running(source)
        source.push(portA, 0x3016_0102, 0x0304_0506)
        #expect(await waitUntil { engine.summary(portA)?.firstSeen != nil })
        engine.portDisappeared(portA)
        #expect(engine.lines(portA).map { Formatting.log($0).message } == ["SysEx, unfinished"])
        source.setPresent(portA, false)
        source.setPresent(portA, true)
        engine.portReappeared(portA)
        source.push(portA, 0x3016_0102, 0x0304_0506)
        source.ring(portA)?.markBoundary(at: mach_absolute_time())
        #expect(await waitUntil { engine.count(portA) == 4 })
        #expect(engine.lines(portA).map { $0.isGap ? "GAP" : Formatting.log($0).message }
            == ["SysEx, unfinished", "GAP", "SysEx, unfinished", "GAP"])
    }

    @Test("Reset empties every state and goes on running")
    func resetRunning() async throws {
        let source = FakeSource()
        let engine = running(source, [portA, portB])
        for port in [portA, portB] { source.push(port, noteOn); source.push(port, cc(1)) }
        #expect(await waitUntil { engine.count(portA) == 2 && engine.count(portB) == 2 })
        let before = try #require(engine.summary(portA))
        engine.reset()
        #expect(engine.isRunning && source.disconnects.isEmpty)
        let after = try #require(engine.summary(portA))
        #expect(after.version != before.version && after.firstSeen == nil && after.lastActivity == 0)
        #expect(after.isOnline)
        for port in [portA, portB] {
            #expect(engine.count(port) == 0)
            #expect(engine.read(port) { $0.channels.isEmpty && $0.seenKinds.isEmpty && $0.notes.sounding().isEmpty } == true)
        }
        source.push(portA, cc(2))
        #expect(await waitUntil { engine.count(portA) == 1 })
    }

    @Test("Reset discards packets that wait for a reader to finish")
    func resetDiscardsPending() async throws {
        let source = FakeSource()
        let engine = running(source)
        let reader = Reader(engine, portA)
        for n in 0..<50 { source.push(portA, cc(n)) }
        try await Task.sleep(for: .milliseconds(30))
        let reset = Task.detached { engine.reset() }
        try await Task.sleep(for: .milliseconds(30))
        reader.finish()
        await reset.value
        try await Task.sleep(for: .milliseconds(30))
        #expect(engine.count(portA) == 0)
    }

    @Test("Reset while stopped stays stopped, and start after it adds no gap")
    func resetStopped() async {
        let source = FakeSource()
        let engine = running(source)
        source.push(portA, cc(1))
        engine.stop()
        engine.reset()
        #expect(!engine.isRunning && engine.count(portA) == 0)
        engine.start()
        #expect(engine.count(portA) == 0)
        source.push(portA, cc(2))
        #expect(await waitUntil { engine.count(portA) == 1 })
        #expect(engine.lines(portA).map(\.isGap) == [false])
    }

    @Test("Start after stop marks the gap in each port that has history, and only there")
    func gap() throws {
        let source = FakeSource()
        let engine = running(source, [portA, portB])
        source.push(portA, cc(1))
        engine.stop()
        let stopped = engine.now
        engine.start()
        try #require(engine.lines(portA).map(\.isGap) == [false, true])
        #expect(engine.lines(portA)[1].time >= stopped && engine.lines(portA)[1].time <= engine.now)
        #expect(engine.count(portB) == 0)
        engine.start()
        #expect(engine.count(portA) == 2)
    }

    @Test("A port that disappears is offline with its notes ended; reappearing marks the gap")
    func disappear() async throws {
        let source = FakeSource()
        let engine = running(source)
        source.push(portA, noteOn)
        source.setPresent(portA, false)
        engine.portDisappeared(portA)
        let gone = try #require(engine.summary(portA))
        #expect(!gone.isOnline && !gone.linkFailed)
        // The note on had arrived before the disappearance.
        #expect(engine.count(portA) == 1)
        #expect(engine.read(portA) { $0.notes.sounding().isEmpty } == true)
        #expect(source.connected == [portA])
        engine.portDisappeared(portA)

        let ring = source.ring(portA)
        source.setPresent(portA, true)
        engine.portReappeared(portA)
        let back = try #require(engine.summary(portA))
        #expect(back.isOnline && back.version != gone.version)
        #expect(source.ring(portA) === ring && source.disconnects.isEmpty, "the source had linked the ring by itself")
        source.push(portA, cc(1))
        #expect(await waitUntil { engine.count(portA) == 3 })
        #expect(engine.lines(portA).map(\.isGap) == [false, true, false])
        engine.portReappeared(portA)
        #expect(engine.count(portA) == 3)
    }

    @Test("A port that reappears without being linked is connected")
    func reappearReconnects() async {
        let source = FakeSource()
        let engine = running(source)
        source.setPresent(portA, false)
        engine.portDisappeared(portA)
        source.setRefusing(portA, true)
        source.setPresent(portA, true)
        source.setRefusing(portA, false)
        #expect(source.linkStatus(portA) == .failed)
        engine.portReappeared(portA)
        #expect(source.linkStatus(portA) == .linked)
        #expect(engine.summary(portA)?.isOnline == true)
        #expect(engine.summary(portA)?.linkFailed == false)
    }

    @Test("A port that is absent at start is offline and connected when it reappears")
    func absentAtStart() async {
        let source = FakeSource()
        source.setPresent(portA, false)
        let engine = running(source, [portA, portB])
        #expect(engine.summary(portA)?.isOnline == false)
        #expect(engine.summary(portA)?.linkFailed == false)
        #expect(engine.summary(portB)?.isOnline == true)
        source.setPresent(portA, true)
        engine.portReappeared(portA)
        #expect(engine.summary(portA)?.isOnline == true)
        source.push(portA, cc(1))
        #expect(await waitUntil { engine.count(portA) == 1 })
        #expect(engine.lines(portA).map(\.isGap) == [false])
    }

    @Test("A port absent at start is also found without being told")
    func absentFoundByItself() async {
        let source = FakeSource()
        source.setPresent(portA, false)
        let engine = running(source)
        source.setPresent(portA, true)
        #expect(await waitUntil { engine.summary(portA)?.isOnline == true })
        source.push(portA, cc(1))
        #expect(await waitUntil { engine.count(portA) == 1 })
    }

    @Test("Coming and going while stopped changes only what is shown as online")
    func disappearWhileStopped() {
        let source = FakeSource()
        let engine = running(source)
        source.push(portA, cc(1))
        engine.stop()
        engine.portDisappeared(portA)
        #expect(engine.summary(portA)?.isOnline == false)
        engine.portReappeared(portA)
        #expect(engine.summary(portA)?.isOnline == true)
        #expect(source.connected.isEmpty && engine.count(portA) == 1)
        engine.portDisappeared(portA)
        engine.start()
        #expect(engine.summary(portA)?.isOnline == false)
    }

    @Test("Deselecting a port disconnects and removes it, selecting adds it")
    func selection() async {
        let source = FakeSource()
        let engine = running(source, [portA, portB])
        source.push(portA, cc(1))
        source.push(portB, cc(1))
        #expect(await waitUntil { engine.count(portB) == 1 })
        let version = engine.summary(portB)?.version
        engine.setSelection([portB])
        #expect(source.connected == [portB] && source.disconnects == [portA])
        #expect(engine.summaries().map(\.id) == [portB])
        #expect(engine.read(portA) { _ in 1 } == nil)
        #expect(engine.summary(portB)?.version == version && engine.count(portB) == 1)
        engine.setSelection([portA, portB])
        #expect(source.connected == [portA, portB] && engine.count(portA) == 0)
        source.push(portA, cc(2))
        #expect(await waitUntil { engine.count(portA) == 1 })
    }

    @Test("A port deselected while stopped keeps its state until start")
    func deselectStopped() {
        let source = FakeSource()
        let engine = running(source, [portA, portB])
        source.push(portA, cc(1))
        engine.stop()
        engine.setSelection([portB])
        #expect(engine.count(portA) == 1)
        engine.start()
        #expect(engine.summaries().map(\.id) == [portB] && source.connected == [portB])
    }

    @Test("Overflow appears as lost, adds up across reconnects and is cleared by reset")
    func lost() async throws {
        // Ten packets into a ring of four, on the engine's own thread, so before it can drain.
        let source = FakeSource(capacity: 4, onConnect: { _, ring in
            for n in 0..<10 { _ = ring.push(FakeSource.packet([cc(n)])) }
        })
        let engine = running(source)
        #expect(await waitUntil { engine.summary(portA)?.lost == 6 && engine.count(portA) == 5 })
        #expect(engine.lines(portA).last?.lost == 6)
        #expect(engine.read(portA) { $0.lost } == 6)
        let version = engine.summary(portA)?.version
        engine.stop()
        #expect(engine.summary(portA)?.lost == 6)
        engine.start()
        #expect(await waitUntil { engine.summary(portA)?.lost == 12 })
        #expect(engine.summary(portA)?.version != version)
        engine.reset()
        #expect(engine.summary(portA)?.lost == 0)
        try await Task.sleep(for: .milliseconds(20))
        #expect(engine.summary(portA)?.lost == 0)
    }

    @Test("A link that fails is reported, retried and reported again when it works")
    func failedLink() async {
        let source = FakeSource()
        let engine = running(source)
        let version = engine.summary(portA)?.version
        source.setRefusing(portA, true)
        #expect(await waitUntil { engine.summary(portA)?.linkFailed == true })
        #expect(engine.summary(portA)?.isOnline == true && engine.summary(portA)?.version != version)
        let connects = source.connects.count
        #expect(await waitUntil { source.connects.count >= connects + 2 })
        source.setRefusing(portA, false)
        #expect(await waitUntil { engine.summary(portA)?.linkFailed == false })
        source.push(portA, cc(1))
        #expect(await waitUntil { engine.count(portA) == 1 })
        engine.stop()
        #expect(engine.summary(portA)?.linkFailed == false)
    }

    @Test("A link that fails at start is reported and retried; stop ends the retries")
    func failedAtStart() async throws {
        let source = FakeSource()
        source.setRefusing(portA, true)
        let engine = running(source)
        #expect(engine.summary(portA)?.linkFailed == true && engine.summary(portA)?.isOnline == true)
        engine.stop()
        #expect(engine.summary(portA)?.linkFailed == false)
        let connects = source.connects.count
        try await Task.sleep(for: .milliseconds(1_200))
        #expect(source.connects.count == connects)
        engine.start()
        source.setRefusing(portA, false)
        #expect(await waitUntil { engine.summary(portA)?.linkFailed == false })
        source.push(portA, cc(1))
        #expect(await waitUntil { engine.count(portA) == 1 })
    }

    /// The notes that still sound, and for each line of the log whether it is a gap.
    private func seen(_ engine: MonitorEngine) -> (sounding: Int?, gaps: [Bool]) {
        (engine.read(portA) { $0.notes.sounding().count }, engine.lines(portA).map(\.isGap))
    }

    private func expectOrderedTimes(_ engine: MonitorEngine) {
        let times = engine.lines(portA).map(\.time)
        #expect(times == times.sorted())
    }

    @Test("The gap stands before what a source sends between its return and the report of it")
    func gapBeforeNewMessages() async throws {
        let source = FakeSource()
        let engine = running(source)
        source.push(portA, cc(1))
        source.setPresent(portA, false)
        engine.portDisappeared(portA)
        source.setPresent(portA, true)
        source.push(portA, cc(2))
        try await Task.sleep(for: .milliseconds(20))
        engine.portReappeared(portA)
        source.push(portA, cc(3))
        #expect(await waitUntil { engine.count(portA) == 4 })
        #expect(seen(engine).gaps == [false, true, false, false])
        expectOrderedTimes(engine)
    }

    @Test("The gap is not later than messages that are still in the ring at the report")
    func gapTime() async throws {
        let source = FakeSource()
        let engine = running(source)
        source.push(portA, cc(1))
        source.setPresent(portA, false)
        engine.portDisappeared(portA)
        source.setPresent(portA, true)
        for n in 0..<20 { source.push(portA, cc(n)) }
        engine.portReappeared(portA)
        #expect(await waitUntil { engine.count(portA) == 22 })
        #expect(seen(engine).gaps == [false, true] + Array(repeating: false, count: 20))
        expectOrderedTimes(engine)
    }

    @Test("A quick replug that nobody reports ends held notes and marks the gap")
    func unreportedReplug() async throws {
        let source = FakeSource()
        let engine = running(source)
        source.push(portA, noteOn)
        source.setPresent(portA, false)
        source.setPresent(portA, true)
        #expect(await waitUntil { seen(engine) == (0, [false, true]) })
        source.push(portA, cc(1))
        #expect(await waitUntil { engine.count(portA) == 3 })
        #expect(seen(engine).gaps == [false, true, false])
        #expect(engine.summary(portA)?.isOnline == true)
        expectOrderedTimes(engine)
    }

    @Test("A refused link ends held notes and marks one gap, however often it is retried")
    func refusedLink() async {
        let source = FakeSource()
        let engine = running(source)
        source.push(portA, noteOn)
        source.setRefusing(portA, true)
        #expect(await waitUntil { seen(engine) == (0, [false, true]) })
        let connects = source.connects.count
        #expect(await waitUntil { source.connects.count >= connects + 2 })
        source.setRefusing(portA, false)
        engine.portReappeared(portA)
        source.push(portA, cc(1))
        #expect(await waitUntil { engine.count(portA) == 3 })
        #expect(seen(engine).gaps == [false, true, false])
        expectOrderedTimes(engine)
    }

    @Test("A boundary in a full ring is not forgotten and nothing is lost by it")
    func boundaryInFullRing() async {
        let source = FakeSource(capacity: 4, onConnect: { _, ring in
            for n in 0..<5 { _ = ring.push(FakeSource.packet([n == 0 ? noteOn : cc(n)])) }
            ring.markBoundary(at: mach_absolute_time())
        })
        let engine = running(source)
        #expect(await waitUntil { engine.count(portA) == 6 })
        #expect(seen(engine) == (0, [false, false, false, false, true, true]))
        #expect(engine.lines(portA).map(\.lost) == [0, 0, 0, 0, 1, 0])
        #expect(engine.summary(portA)?.lost == 1)
    }

    @Test("Several relinks give a gap each, unless nothing came between them")
    func severalRelinks() async {
        let source = FakeSource()
        let engine = running(source)
        for round in 0..<10 {
            source.push(portA, noteOn)
            for _ in 0...(round % 3) {
                source.setPresent(portA, false)
                source.setPresent(portA, true)
            }
        }
        #expect(await waitUntil { engine.count(portA) == 20 })
        #expect(seen(engine) == (0, (0..<20).map { !$0.isMultiple(of: 2) }))
        expectOrderedTimes(engine)
    }

    @Test("A first connection, at start or later, marks no gap; neither does a boundary without history")
    func firstConnection() async throws {
        let source = FakeSource()
        source.setPresent(portA, false)
        let engine = running(source)
        source.setPresent(portA, true)
        engine.portReappeared(portA)
        source.setPresent(portA, false)
        source.setPresent(portA, true)
        try await Task.sleep(for: .milliseconds(20))
        #expect(engine.count(portA) == 0)
        source.push(portA, cc(1))
        #expect(await waitUntil { engine.count(portA) == 1 })
        #expect(seen(engine).gaps == [false])
    }

    @Test("Stop, unplug, start, replug and more of it leave one gap")
    func oneGap() async {
        let source = FakeSource()
        let engine = running(source)
        source.push(portA, cc(1))
        engine.stop()
        source.setPresent(portA, false)
        engine.portDisappeared(portA)
        engine.start()
        source.setPresent(portA, true)
        engine.portReappeared(portA)
        for _ in 0..<3 {
            engine.stop()
            engine.start()
            source.setPresent(portA, false)
            engine.portDisappeared(portA)
            source.setPresent(portA, true)
            engine.portReappeared(portA)
        }
        source.push(portA, cc(2))
        #expect(await waitUntil { engine.count(portA) >= 3 })
        #expect(seen(engine).gaps == [false, true, false])
        expectOrderedTimes(engine)
    }

    @Test("Reset discards what is still in a ring and was not even taken out of it")
    func resetDiscardsRing() async throws {
        let source = FakeSource()
        let isHeld = DispatchSemaphore(value: 0), mayGoOn = DispatchSemaphore(value: 0)
        let hasHeld = Atomic<Bool>(false)
        // Keeps the engine's thread busy with port B.
        let engine = MonitorEngine(capture: source, onApplied: { port, _ in
            guard port == portB, !hasHeld.exchange(true, ordering: .acquiringAndReleasing) else { return }
            isHeld.signal()
            mayGoOn.wait()
        })
        engine.setSelection([portA, portB])
        engine.start()
        source.push(portB, cc(1))
        await Task.detached { isHeld.waitForTest() }.value
        for n in 0..<50 { source.push(portA, cc(n)) }
        let reset = Task.detached { engine.reset() }
        // Long enough for the request to be there when the thread goes on.
        try await Task.sleep(for: .milliseconds(100))
        mayGoOn.signal()
        await reset.value
        try await Task.sleep(for: .milliseconds(50))
        #expect(engine.count(portA) == 0)
        source.push(portA, cc(9))
        #expect(await waitUntil { engine.count(portA) == 1 })
    }

    /// What the log says, in short.
    private func told(_ engine: MonitorEngine, _ port: PortID = portA) -> [String] {
        engine.lines(port).map {
            $0.lost > 0 ? Formatting.lost($0.lost) : $0.isGap ? "GAP" : Formatting.log($0).message + " " + Formatting.log($0).value
        }
    }

    /// Runs `body` while the engine's thread cannot take anything out of the rings.
    private func whileBusy(_ engine: MonitorEngine, _ body: () async throws -> Void) async throws {
        let reader = Reader(engine, portB)
        // It has to wait for the reader.
        let command = Task.detached { engine.portDisappeared(portB) }
        try await Task.sleep(for: .milliseconds(100))
        try await body()
        reader.finish()
        await command.value
        engine.portReappeared(portB)
    }

    @Test("What an overflow has lost is in the log in its place; notes end there and what is unfinished is not continued")
    func lossInTheLog() async throws {
        let source = FakeSource(capacity: 8)
        let engine = running(source, [portA, portB])
        try await whileBusy(engine) {
            source.push(portA, noteOn)
            source.push(portA, 0x20B0_6301)   // CC 99, 98: the selection of an NRPN
            source.push(portA, 0x20B0_6202)
            for n in 0..<4 { source.push(portA, cc(n)) }
            source.push(portA, 0x3016_0102, 0x0304_0506)
            for n in 4..<7 { source.push(portA, cc(n)) }
        }
        #expect(await waitUntil { engine.summary(portA)?.lost == 3 })
        source.push(portA, 0x20B0_0603)
        source.push(portA, 0x3032_0708, 0)
        #expect(await waitUntil { engine.count(portA) == 11 })
        #expect(told(engine) == [
            "Note on 60 (C4) 100", "CC 99 1", "CC 98 2", "CC 74 0", "CC 74 1", "CC 74 2", "CC 74 3",
            "SysEx, unfinished 7 bytes", "3 messages lost", "CC 6 3", "SysEx fragment 3 bytes, without its start",
        ])
        #expect(engine.read(portA) { $0.notes.sounding().isEmpty } == true)
        #expect(engine.read(portA) { $0.notes.spans(in: 0...1e12).contains { $0.end == nil } } == false)
        expectOrderedTimes(engine)
        // Nothing more is said of the same loss.
        try await Task.sleep(for: .milliseconds(30))
        #expect(engine.count(portA) == 11 && engine.summary(portA)?.lost == 3)
    }

    @Test("A loss between messages that are still in the ring is told between them, and the next one anew")
    func lossBetweenMessages() async throws {
        let source = FakeSource(capacity: 4)
        let engine = running(source, [portA, portB])
        try await whileBusy(engine) {
            for n in 0..<6 { source.push(portA, cc(n)) }
            // Room for more, as if the engine had been at it for a moment.
            source.ring(portA)?.discardAll()
            for n in 6..<8 { source.push(portA, cc(n)) }
        }
        #expect(await waitUntil { engine.count(portA) == 3 })
        #expect(told(engine) == ["2 messages lost", "CC 74 6", "CC 74 7"])
        try await whileBusy(engine) { for n in 0..<5 { source.push(portA, cc(n)) } }
        #expect(await waitUntil { engine.count(portA) == 8 })
        #expect(told(engine).suffix(2) == ["CC 74 3", "1 message lost"])
        #expect(engine.summary(portA)?.lost == 3)
    }

    @Test("A reset forgets losses; the next one is told with its own count")
    func lossAfterReset() async throws {
        let source = FakeSource(capacity: 4)
        let engine = running(source, [portA, portB])
        try await whileBusy(engine) { for n in 0..<6 { source.push(portA, cc(n)) } }
        #expect(await waitUntil { engine.summary(portA)?.lost == 2 })
        engine.reset()
        #expect(engine.count(portA) == 0)
        source.push(portA, cc(9))
        #expect(await waitUntil { engine.count(portA) == 1 })
        #expect(told(engine) == ["CC 74 9"])
        try await whileBusy(engine) { for n in 0..<5 { source.push(portA, cc(n)) } }
        #expect(await waitUntil { engine.count(portA) == 6 })
        #expect(told(engine).last == "1 message lost" && engine.summary(portA)?.lost == 1)
    }

    @Test("A source that is back without a word is linked by itself, with one gap; while it is away nothing is said")
    func unnoticedComeback() async throws {
        let source = FakeSource()
        let engine = running(source)
        source.push(portA, noteOn)
        #expect(await waitUntil { engine.count(portA) == 1 })
        source.setPresent(portA, false)
        let version = engine.summary(portA)?.version
        try await Task.sleep(for: .milliseconds(2200))
        #expect(engine.count(portA) == 1 && engine.summary(portA)?.version == version)
        source.comeBackUnnoticed(portA)
        #expect(await waitUntil { source.linkStatus(portA) == .linked })
        source.push(portA, cc(1))
        #expect(await waitUntil { engine.count(portA) == 3 })
        #expect(engine.lines(portA).map(\.isGap) == [false, true, false])
        #expect(engine.summary(portA)?.isOnline == true)
        // A good link is left alone.
        let connects = source.connects.count
        try await Task.sleep(for: .milliseconds(1200))
        #expect(source.connects.count == connects && engine.count(portA) == 3)
    }

    @Test("A port that was reported away, and whose source is back without a word, is online again")
    func unnoticedComebackIsOnline() async throws {
        let source = FakeSource()
        let engine = running(source)
        source.push(portA, noteOn)
        #expect(await waitUntil { engine.count(portA) == 1 })
        source.setPresent(portA, false)
        engine.portDisappeared(portA)
        #expect(engine.summary(portA)?.isOnline == false)
        // While it is away it stays so, however often it is looked for.
        try await Task.sleep(for: .milliseconds(1200))
        #expect(engine.summary(portA)?.isOnline == false)
        source.comeBackUnnoticed(portA)
        #expect(await waitUntil { engine.summary(portA)?.isOnline == true })
        source.push(portA, cc(1))
        #expect(await waitUntil { engine.count(portA) == 3 })
        // The report that comes later changes nothing, and it can go away again.
        engine.portReappeared(portA)
        #expect(engine.lines(portA).map(\.isGap) == [false, true, false] && engine.summary(portA)?.isOnline == true)
        engine.portDisappeared(portA)
        #expect(engine.summary(portA)?.isOnline == false)
        // Its link is the old one, so it is not back.
        try await Task.sleep(for: .milliseconds(1200))
        #expect(engine.summary(portA)?.isOnline == false)
    }

    @Test("A reader that stays too long delays only its own port, and nothing is lost")
    func slowReader() async throws {
        let source = FakeSource(capacity: 64)
        let engine = running(source, [portA, portB])
        let reader = Reader(engine, portA)
        for n in 0..<1_000 {
            source.push(portA, cc(n % 128))
            source.push(portB, cc(n % 128))
            if n % 8 == 7 { try await Task.sleep(for: .milliseconds(3)) }
        }
        #expect(await waitUntil { engine.count(portB) == 1_000 })
        #expect(source.ring(portA)!.lost == 0)
        reader.finish()
        #expect(await waitUntil { engine.count(portA) == 1_000 })
        #expect(engine.summary(portA)?.lost == 0)
        #expect(engine.lines(portA).map(\.raw) == (0..<1_000).map { UMPDecoder.decode(FakeSource.packet([cc($0 % 128)])) })
    }

    @Test("An engine that goes away disconnects, and its thread ends")
    func goesAway() async {
        var source: FakeSource? = FakeSource()
        weak let gone = source
        var engine: MonitorEngine? = running(source!)
        #expect(source!.connected == [portA] && engine?.isRunning == true)
        engine = nil
        #expect(source!.connected.isEmpty)
        source = nil
        #expect(await waitUntil { gone == nil })
    }

    @Test("Commands, readers and messages from many threads at once")
    func concurrency() async {
        let source = FakeSource()
        let engine = running(source, [portA, portB])
        await withTaskGroup(of: Void.self) { group in
            for task in 0..<4 {
                group.addTask {
                    for n in 0..<150 {
                        switch (n + task * 3) % 8 {
                        case 0: engine.stop()
                        case 1, 5: engine.start()
                        case 2: engine.reset()
                        case 3: engine.setSelection(n.isMultiple(of: 2) ? [portA] : [portA, portB])
                        case 4: engine.portDisappeared(portB)
                        default: engine.portReappeared(portB)
                        }
                    }
                }
            }
            group.addTask {
                for n in 0..<20_000 { source.push(portA, n.isMultiple(of: 2) ? noteOn : noteOff) }
            }
            group.addTask {
                for _ in 0..<2_000 {
                    for summary in engine.summaries() {
                        _ = engine.read(summary.id) { $0.notes.spans(in: 0...engineFarFuture).count }
                    }
                }
            }
        }
        engine.setSelection([portA])
        engine.reset()
        engine.start()
        engine.reset()
        source.push(portA, cc(1))
        #expect(await waitUntil { engine.count(portA) >= 1 })
        #expect(source.connected == [portA])
    }
}

private let engineFarFuture = 1e12

private extension DispatchSemaphore {
    /// `wait`, from asynchronous code; what it waits for comes from a thread of its own.
    func waitForTest() { wait() }
}

/// Holds a port's state, as a UI that takes far too long to read it would, until `finish`.
private final class Reader: Sendable {
    private let isReading = DispatchSemaphore(value: 0), mayFinish = DispatchSemaphore(value: 0)
    private let isDone = DispatchSemaphore(value: 0)

    init(_ engine: MonitorEngine, _ port: PortID) {
        let (isReading, mayFinish, isDone) = (isReading, mayFinish, isDone)
        Thread {
            _ = engine.read(port) { _ in
                isReading.signal()
                mayFinish.wait()
            }
            isDone.signal()
        }.start()
        isReading.wait()
    }

    func finish() {
        mayFinish.signal()
        isDone.wait()
    }
}
