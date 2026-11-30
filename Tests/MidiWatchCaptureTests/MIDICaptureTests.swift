import CoreMIDI
import Foundation
import Synchronization
import Testing
import MidiWatchCore
@testable import MidiWatchCapture

/// Loopback through virtual sources the tests create; no other MIDI device is touched or needed.
@Suite("MIDICapture", .serialized)
struct MIDICaptureTests {

    /// Drains until `count` packets arrived, then a little longer, so that extra ones show up too.
    private func collect(_ ring: PacketRing, _ count: Int, timeout: Duration = .seconds(10)) -> [RawPacket] {
        var result: [RawPacket] = []
        let deadline = ContinuousClock.now + timeout
        while result.count < count, ContinuousClock.now < deadline {
            if ring.drain({ result.append($0) }) == 0 { usleep(500) }
        }
        usleep(50_000)
        _ = ring.drain { result.append($0) }
        return result
    }

    private func words(_ p: RawPacket) -> [UInt32] {
        Array([p.words.0, p.words.1, p.words.2, p.words.3].prefix(Int(p.wordCount)))
    }

    /// A MIDI 1.0 note on or controller message with a 14-bit number in its data bytes.
    private func numbered(_ n: Int) -> UInt32 {
        let status: UInt32 = n.isMultiple(of: 2) ? 0x90 : 0xB0
        return 0x2000_0000 | (status | UInt32(n % 16)) << 16 | UInt32(n >> 7) << 8 | UInt32(n & 0x7F)
    }

    private func waitUntil(timeout: Duration = .seconds(5), _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    @Test("10,000 numbered messages arrive in order and unconverted")
    func loopback() throws {
        let source = TestSource(._1_0)
        defer { source.dispose() }
        let capture = MIDICapture {}
        let ring = try capture.connect(source.id)

        var n = 0
        while n < 4_000 { source.send([[numbered(n)]]); n += 1 }
        // One event list of ten events with one timestamp: CoreMIDI puts them into one packet.
        while n < 7_000 { source.send((n..<n + 10).map { [numbered($0)] }); n += 10 }
        // Events of three UMPs each, two to a list.
        while n < 10_000 {
            let batch = (n..<n + 6).map(numbered)
            source.send([Array(batch[0..<3]), Array(batch[3..<6])])
            n += 6
        }

        let received = collect(ring, 10_000)
        #expect(received.count == 10_000)
        #expect(received.map(words) == (0..<10_000).map { [numbered($0)] })
        #expect(ring.lost == 0)
    }

    @Test("A MIDI 2.0 source is read without conversion")
    func midi2() throws {
        let source = TestSource(._2_0)
        defer { source.dispose() }
        let capture = MIDICapture {}
        let ring = try capture.connect(source.id)
        source.send([[0x40B0_4A00, 0x1234_5678]])
        source.send([[0x4090_3C00, 0xABCD_0000, 0x40B0_4A00, 0xFFFF_FFFF]])
        #expect(collect(ring, 3).map(words)
            == [[0x40B0_4A00, 0x1234_5678], [0x4090_3C00, 0xABCD_0000], [0x40B0_4A00, 0xFFFF_FFFF]])
    }

    @Test("Sources of both protocols are captured side by side into their own rings")
    func bothProtocols() throws {
        let one = TestSource(._1_0), two = TestSource(._2_0)
        defer { one.dispose(); two.dispose() }
        let capture = MIDICapture {}
        let ringOne = try capture.connect(one.id), ringTwo = try capture.connect(two.id)
        one.send([[0x20B0_0102]])
        two.send([[0x40B0_0100, 0x8000_0001]])
        #expect(collect(ringOne, 1).map(words) == [[0x20B0_0102]])
        #expect(collect(ringTwo, 1).map(words) == [[0x40B0_0100, 0x8000_0001]])
    }

    @Test("Type 3 messages between one-word messages are kept whole")
    func mixedSizes() throws {
        let source = TestSource(._1_0)
        defer { source.dispose() }
        let capture = MIDICapture {}
        let ring = try capture.connect(source.id)
        source.send([[0x20B0_0101], [0x3016_0102, 0x0304_0506], [0x10F8_0000], [0x3002_0708, 0x0000_0000]])
        #expect(collect(ring, 4).map(words)
            == [[0x20B0_0101], [0x3016_0102, 0x0304_0506], [0x10F8_0000], [0x3002_0708, 0x0000_0000]])
    }

    @Test("A timestamp of 0 becomes now, a past one is kept")
    func timestamps() throws {
        let source = TestSource(._1_0)
        defer { source.dispose() }
        let capture = MIDICapture {}
        let ring = try capture.connect(source.id)
        let before = mach_absolute_time()
        source.send([[0x20B0_0101]], timestamp: 0)
        source.send([[0x20B0_0102]], timestamp: before - 1_000)
        let received = collect(ring, 2)
        try #require(received.count == 2)
        #expect(received[0].timestamp >= before && received[0].timestamp <= mach_absolute_time())
        #expect(received[1].timestamp == before - 1_000)
    }

    @Test("Connecting twice gives the same ring and one copy of each message")
    func connectTwice() throws {
        let source = TestSource(._1_0)
        defer { source.dispose() }
        let capture = MIDICapture {}
        let ring = try capture.connect(source.id)
        #expect(try capture.connect(source.id) === ring)
        source.send([[0x20B0_0101]])
        #expect(collect(ring, 1).map(words) == [[0x20B0_0101]])
    }

    @Test("Disconnecting stops the flow, can be repeated, and connecting again starts an empty ring")
    func disconnect() throws {
        let source = TestSource(._1_0)
        defer { source.dispose() }
        let capture = MIDICapture {}
        let first = try capture.connect(source.id)
        source.send([[0x20B0_0101]])
        #expect(collect(first, 1).count == 1)
        capture.disconnect(source.id)
        capture.disconnect(source.id)
        source.send([[0x20B0_0102]])
        #expect(collect(first, 1, timeout: .milliseconds(200)).isEmpty)

        let second = try capture.connect(source.id)
        #expect(second !== first)
        source.send([[0x20B0_0103]])
        #expect(collect(second, 1).map(words) == [[0x20B0_0103]])
        capture.disconnectAll()
        capture.disconnectAll()
        capture.disconnect(source.id)
        source.send([[0x20B0_0104]])
        #expect(collect(second, 1, timeout: .milliseconds(200)).isEmpty)
    }

    @Test("A source that is not there is an error")
    func unknownSource() {
        let gone = TestSource(._1_0)
        gone.dispose()
        let capture = MIDICapture {}
        #expect(throws: CaptureError.sourceNotFound(gone.id)) { try capture.connect(gone.id) }
        #expect(capture.linkStatus(gone.id) == nil)
        capture.disconnect(gone.id)
    }

    @Test("A source that goes away and comes back is captured into the same ring")
    func sourceComesBack() async throws {
        let changes = Counter()
        let source = TestSource(._1_0)
        let capture = MIDICapture { changes.increment() }
        let ring = try capture.connect(source.id)
        source.dispose()
        #expect(await waitUntil { capture.linkedProtocol(source.id) == nil })
        #expect(await waitUntil { changes.value > 0 })

        let again = TestSource(._1_0, id: source.id)
        defer { again.dispose() }
        #expect(await waitUntil { capture.linkedProtocol(source.id) != nil })
        again.send([[0x20B0_0101]])
        #expect(collect(ring, 2).map(words) == [[], [0x20B0_0101]])
        #expect(try capture.connect(source.id) === ring)
    }

    @Test("Connecting a port whose source is away returns its ring, which the source comes back to")
    func connectWhileAway() async throws {
        let source = TestSource(._1_0)
        let capture = MIDICapture {}
        let ring = try capture.connect(source.id)
        #expect(capture.linkStatus(source.id) == .linked)
        source.dispose()
        #expect(try capture.connect(source.id) === ring)
        #expect(capture.linkStatus(source.id) == .waiting)
        #expect(try capture.connect(source.id) === ring)

        let again = TestSource(._1_0, id: source.id)
        defer { again.dispose() }
        #expect(await waitUntil { capture.linkStatus(source.id) == .linked })
        again.send([[0x20B0_0101]])
        #expect(collect(ring, 2).map(words) == [[], [0x20B0_0101]])
        capture.disconnect(source.id)
        #expect(capture.linkStatus(source.id) == nil)
    }

    @Test("A source that cannot be linked again is reported, and connecting the port tries again")
    func failedRelink() async throws {
        let isRefused = Counter()
        let source = TestSource(._1_0)
        defer { source.dispose() }
        let capture = MIDICapture(onSetupChanged: {}, connectSource: { port, endpoint, refCon in
            isRefused.value.isMultiple(of: 2) ? MIDIPortConnectSource(port, endpoint, refCon) : OSStatus(kMIDIServerStartErr)
        })
        let ring = try capture.connect(source.id)
        isRefused.increment()
        source.setProtocol(._2_0)
        #expect(await waitUntil { capture.linkStatus(source.id) == .failed })
        #expect(try capture.connect(source.id) === ring)
        #expect(capture.linkStatus(source.id) == .failed)

        isRefused.increment()
        #expect(try capture.connect(source.id) === ring)
        #expect(capture.linkStatus(source.id) == .linked)
        source.send([[0x40B0_4A00, 0x8765_4321]], as: ._2_0)
        #expect(collect(ring, 2).map(words) == [[], [0x40B0_4A00, 0x8765_4321]])
    }

    @Test("A failed link whose source goes away waits for it")
    func failedThenAway() async throws {
        let isRefused = Counter()
        let source = TestSource(._1_0)
        defer { source.dispose() }
        let capture = MIDICapture(onSetupChanged: {}, connectSource: { port, endpoint, refCon in
            isRefused.value == 0 ? MIDIPortConnectSource(port, endpoint, refCon) : OSStatus(kMIDIServerStartErr)
        })
        _ = try capture.connect(source.id)
        isRefused.increment()
        source.setProtocol(._2_0)
        #expect(await waitUntil { capture.linkStatus(source.id) == .failed })
        source.dispose()
        #expect(await waitUntil { capture.linkStatus(source.id) == .waiting })
    }

    @Test("A new port that cannot be linked is connected all the same, and tried again without new memory")
    func failedFirstLink() throws {
        let isRefused = Counter()
        let source = TestSource(._1_0)
        defer { source.dispose() }
        let capture = MIDICapture(onSetupChanged: {}, connectSource: { port, endpoint, refCon in
            isRefused.value == 0 ? OSStatus(kMIDIServerStartErr) : MIDIPortConnectSource(port, endpoint, refCon)
        })
        let ring = try capture.connect(source.id)
        #expect(capture.linkStatus(source.id) == .failed)
        let gate = try #require(capture.gate(source.id))
        #expect(gate.enter() == nil)
        for _ in 0..<5 {
            #expect(try capture.connect(source.id) === ring)
            #expect(capture.gate(source.id)?.refCon == gate.refCon)
        }
        isRefused.increment()
        #expect(try capture.connect(source.id) === ring)
        #expect(capture.linkStatus(source.id) == .linked)
        #expect(capture.gate(source.id)?.refCon == gate.refCon)
        source.send([[0x20B0_0101]])
        // No boundary: this is the first link.
        #expect(collect(ring, 1).map(words) == [[0x20B0_0101]])
        capture.disconnect(source.id)
        #expect(capture.linkStatus(source.id) == nil)
    }

    @Test("A gate that has been linked is never used again; a refused one is, until it is linked")
    func gateReuse() throws {
        let refusals = Counter()
        let source = TestSource(._1_0)
        defer { source.dispose() }
        let capture = MIDICapture(onSetupChanged: {}, connectSource: { port, endpoint, refCon in
            refusals.value % 2 == 1 ? OSStatus(kMIDIServerStartErr) : MIDIPortConnectSource(port, endpoint, refCon)
        })
        let ring = try capture.connect(source.id)
        let first = try #require(capture.gate(source.id))
        refusals.increment()
        source.setProtocol(._2_0)
        _ = try capture.connect(source.id)
        #expect(first.enter() == nil)
        let refused = try #require(capture.gate(source.id))
        #expect(refused.refCon != first.refCon)
        for _ in 0..<3 { _ = try capture.connect(source.id) }
        #expect(capture.gate(source.id)?.refCon == refused.refCon)
        refusals.increment()
        #expect(try capture.connect(source.id) === ring)
        #expect(capture.gate(source.id)?.refCon == refused.refCon)
        #expect(first.enter() == nil)
        // One boundary for all the attempts.
        source.send([[0x40B0_4A00, 0x8765_4321]], as: ._2_0)
        #expect(collect(ring, 2).map(words) == [[], [0x40B0_4A00, 0x8765_4321]])
        // It has been linked now, so the next link gets another one.
        source.setProtocol(._1_0)
        _ = try capture.connect(source.id)
        #expect(capture.linkStatus(source.id) == .linked)
        #expect(capture.gate(source.id)?.refCon != refused.refCon && refused.enter() == nil)
    }

    @Test("A ring that is full when its source comes back gets the boundary after what it holds")
    func boundaryInFullRing() throws {
        let source = TestSource(._1_0)
        let capture = MIDICapture {}
        let ring = try capture.connect(source.id)
        for n in 0..<3_300 { source.send((0..<10).map { [numbered((n * 10 + $0) % 16_384)] }) }
        for _ in 0..<2_000 where ring.lost < 33_000 - 32_768 { usleep(1_000) }
        #expect(ring.lost == 33_000 - 32_768)
        source.dispose()
        let again = TestSource(._1_0, id: source.id)
        defer { again.dispose() }
        let before = mach_absolute_time()
        #expect(try capture.connect(source.id) === ring)
        var last: RawPacket?, boundaries = 0
        #expect(ring.drain { last = $0; boundaries += $0.isBoundary ? 1 : 0 } == 32_769)
        #expect(boundaries == 1 && last?.isBoundary == true)
        #expect(try #require(last).timestamp >= before && ring.lost == 33_000 - 32_768)
        again.send([[0x20B0_0101]])
        #expect(collect(ring, 1).map(words) == [[0x20B0_0101]])
    }

    @Test("Connecting at once after a source came back does not wait for the notification")
    func connectAfterComeback() throws {
        let source = TestSource(._1_0)
        let capture = MIDICapture {}
        let ring = try capture.connect(source.id)
        source.dispose()
        let again = TestSource(._1_0, id: source.id)
        defer { again.dispose() }
        #expect(try capture.connect(source.id) === ring)
        again.send([[0x20B0_0101]])
        #expect(collect(ring, 2).map(words) == [[], [0x20B0_0101]])
    }

    @Test("A protocol change on a connected source moves it to the other port")
    func protocolChange() async throws {
        let source = TestSource(._1_0)
        defer { source.dispose() }
        let capture = MIDICapture {}
        let ring = try capture.connect(source.id)
        source.send([[0x20B0_0101]])
        #expect(collect(ring, 1).map(words) == [[0x20B0_0101]])

        source.setProtocol(._2_0)
        #expect(await waitUntil { capture.linkedProtocol(source.id) == ._2_0 })
        source.send([[0x40B0_4A00, 0x8765_4321]], as: ._2_0)
        #expect(collect(ring, 2).map(words) == [[], [0x40B0_4A00, 0x8765_4321]])
    }

    @Test("A source that goes offline and keeps its endpoint is linked anew when it is back, with a boundary")
    func offlineAndBack() async throws {
        let source = TestSource(._1_0)
        defer { source.dispose() }
        let changes = Counter()
        let capture = MIDICapture { changes.increment() }
        let ring = try capture.connect(source.id)
        source.send([[0x2090_3C64]])
        #expect(collect(ring, 1).map(words) == [[0x2090_3C64]])
        let gate = try #require(capture.gate(source.id))

        source.setOffline(true)
        try #require(await waitUntil { capture.linkStatus(source.id) == .waiting })
        #expect(gate.enter() == nil)
        #expect(MIDISources.all().first { $0.id == source.id }?.isOnline != true)
        // Asking again does not link it.
        #expect(try capture.connect(source.id) === ring)
        #expect(capture.linkStatus(source.id) == .waiting)

        source.setOffline(false)
        #expect(await waitUntil { capture.linkStatus(source.id) == .linked })
        source.send([[0x20B0_4A05]])
        #expect(collect(ring, 2).map(words) == [[], [0x20B0_4A05]])
        #expect(changes.value > 0)
    }

    @Test("A source that is offline when it is connected waits, and is linked by itself when it is there")
    func connectWhileOffline() async throws {
        let source = TestSource(._1_0)
        defer { source.dispose() }
        source.setOffline(true)
        let capture = MIDICapture {}
        let ring = try capture.connect(source.id)
        #expect(capture.linkStatus(source.id) == .waiting)
        source.setOffline(false)
        #expect(await waitUntil { capture.linkStatus(source.id) == .linked })
        source.send([[0x20B0_0101]])
        // No boundary: this is the first link.
        #expect(collect(ring, 1).map(words) == [[0x20B0_0101]])
    }

    @Test("Unplugging a device that keeps its endpoint leaves an interruption in the log and ends its notes")
    func offlineInTheLog() async throws {
        let source = TestSource(._1_0)
        defer { source.dispose() }
        // As the app has it: the engine hears of sources that come and go from the list of sources.
        let capture = MIDICapture {}
        let engine = MonitorEngine(capture: capture)
        engine.setSelection([source.id])
        engine.start()
        #expect(engine.summary(source.id)?.isOnline == true)
        source.send([[0x2090_3C64]])
        #expect(await waitUntil { engine.count(source.id) == 1 })

        source.setOffline(true)
        #expect(await waitUntil { capture.linkStatus(source.id) == .waiting })
        engine.portDisappeared(source.id)
        #expect(engine.summary(source.id)?.isOnline == false)
        #expect(engine.read(source.id) { $0.notes.sounding().isEmpty } == true)

        source.setOffline(false)
        #expect(await waitUntil { capture.linkStatus(source.id) == .linked })
        engine.portReappeared(source.id)
        #expect(engine.summary(source.id)?.isOnline == true)
        source.send([[0x20B0_4A05]])
        #expect(await waitUntil { engine.count(source.id) == 3 })
        let lines = engine.lines(source.id).map { $0.isGap ? "GAP" : Formatting.log($0).message }
        #expect(lines == ["Note on 60 (C4)", "GAP", "CC 74"])
    }

    @Test("A SysEx that a status byte aborts is in the log before that message; real-time bytes do not end it")
    func abortedSysEx() async throws {
        let source = TestSource(._1_0)
        defer { source.dispose() }
        let engine = MonitorEngine(capture: MIDICapture {})
        engine.setSelection([source.id])
        engine.start()
        source.send(bytes: [0xF0, 0x7E, 0x01, 0x02])
        source.send(bytes: [0xF8])
        source.send(bytes: [0x90, 0x3C, 0x64])
        source.send(bytes: [0xF0, 0x7E, 0x03])
        source.send(bytes: [0xFE])
        source.send(bytes: [0x04, 0xF7])
        #expect(await waitUntil { engine.count(source.id) == 3 })
        #expect(engine.lines(source.id).map { Formatting.log($0).message + " " + Formatting.log($0).value }
            == ["SysEx, unfinished 4 bytes", "Note on 60 (C4) 100", "SysEx 5 bytes"])
    }

    @Test("The engine shows a port offline that was selected while it was, until it is there")
    func selectedWhileOffline() async throws {
        let source = TestSource(._1_0)
        defer { source.dispose() }
        source.setOffline(true)
        let capture = MIDICapture {}
        let engine = MonitorEngine(capture: capture)
        engine.setSelection([source.id])
        engine.start()
        let summary = try #require(engine.summary(source.id))
        #expect(!summary.isOnline && !summary.linkFailed)
        source.setOffline(false)
        // Without anyone telling the engine.
        #expect(await waitUntil { engine.summary(source.id)?.isOnline == true })
        source.send([[0x20B0_4A05]])
        #expect(await waitUntil { engine.count(source.id) == 1 })
    }

    @Test("Connecting and disconnecting under a flood of messages is safe")
    func connectUnderLoad() throws {
        let source = TestSource(._1_0)
        defer { source.dispose() }
        let capture = MIDICapture {}
        let stop = Counter()
        let done = DispatchSemaphore(value: 0)
        let batch = (0..<20).map { [numbered($0)] }
        Thread {
            while stop.value == 0 { source.send(batch) }
            done.signal()
        }.start()
        var received = 0
        for _ in 0..<200 {
            let ring = try capture.connect(source.id)
            usleep(500)
            capture.disconnect(source.id)
            received += ring.drain { _ in }
        }
        stop.increment()
        done.wait()
        #expect(received > 0)
    }

    /// Closed gates are what makes a ring safe to free. The loopback tests alone would not notice a
    /// missing one, as CoreMIDI itself waits for the running callback on macOS 27.2.
    @Test("Every end of a connection closes its gate")
    func gatesAreClosed() throws {
        let source = TestSource(._1_0)
        defer { source.dispose() }
        let capture = MIDICapture {}
        func openGate() throws -> ReceiveGate {
            _ = try capture.connect(source.id)
            let gate = try #require(capture.gate(source.id))
            #expect(gate.enter() != nil)
            gate.leave()
            return gate
        }
        let disconnected = try openGate()
        capture.disconnect(source.id)
        #expect(disconnected.enter() == nil)

        let allDisconnected = try openGate()
        capture.disconnectAll()
        #expect(allDisconnected.enter() == nil)

        let replaced = try openGate()
        source.setProtocol(._2_0)
        _ = try capture.connect(source.id)
        #expect(replaced.enter() == nil)

        let vanished = try openGate()
        source.dispose()
        _ = try capture.connect(source.id)
        #expect(vanished.enter() == nil)
    }

    @Test("A capture that goes away leaves no connection behind")
    func captureGoesAway() async throws {
        let source = TestSource(._1_0)
        defer { source.dispose() }
        var capture: MIDICapture? = MIDICapture {}
        let ring = try #require(capture).connect(source.id)
        weak let gone = capture
        capture = nil
        // A notification, as of the source that was just made, may be handled on its queue.
        #expect(await waitUntil { gone == nil })
        source.send([[0x20B0_0101]])
        #expect(collect(ring, 1, timeout: .milliseconds(200)).isEmpty)
    }
}

@Suite("ReceiveGate")
struct ReceiveGateTests {

    private let packet = RawPacket(timestamp: 1, wordCount: 1, words: (0, 0, 0, 0))

    @Test("Closing waits for a callback that is still running")
    func closeWaits() {
        let ring = PacketRing(capacity: 8)
        let gate = ReceiveGate.open(ring)
        #expect(gate.enter() != nil)
        let closed = Counter()
        let done = DispatchSemaphore(value: 0)
        Thread { gate.close(); closed.increment(); done.signal() }.start()
        usleep(50_000)
        #expect(closed.value == 0)
        gate.leave()
        #expect(done.wait(timeout: .now() + 5) == .success)
        #expect(gate.enter() == nil)
    }

    @Test("A callback that comes after closing reaches no ring, even when the ring is gone")
    func lateCallback() {
        var ring: PacketRing? = PacketRing(capacity: 8)
        weak let gone = ring
        let gate = ReceiveGate.open(ring!)
        gate.close()
        ring = nil
        #expect(gone == nil)
        #expect(gate.enter() == nil)
        gate.close()
    }

    @Test("A boundary between two links has one producer before it and another one after it")
    func boundaryBetweenProducers() {
        let ring = PacketRing(capacity: 64)
        let rounds = 300
        var boundaries = 0, packets = 0
        for _ in 0..<rounds {
            // Room for the round's first packet: without one, its boundary would merge with the last.
            _ = ring.drain { if $0.isBoundary { boundaries += 1 } }
            let gate = ReceiveGate.open(ring)
            let packet = packet
            let pushed = Counter()
            let done = DispatchSemaphore(value: 0)
            DispatchQueue.global(qos: .userInteractive).async {
                while let producer = gate.enter() {
                    _ = producer.push(packet)
                    gate.leave()
                    pushed.increment()
                }
                done.signal()
            }
            while pushed.value == 0 {}
            packets += ring.drain { if $0.isBoundary { boundaries += 1 } }
            gate.close()
            ring.markBoundary(at: 1)
            done.wait()
        }
        _ = ring.drain { if $0.isBoundary { boundaries += 1 } }
        #expect(boundaries == rounds)
        #expect(packets > 0)
    }

    @Test("The ring is never used after close returned, whatever the timing")
    func closeRace() {
        let packet = packet
        var violations = 0
        for _ in 0..<2_000 {
            let ring = PacketRing(capacity: 8)
            let gate = ReceiveGate.open(ring)
            let closed = Counter(), misuse = Counter(), started = Counter()
            let done = DispatchSemaphore(value: 0)
            DispatchQueue.global(qos: .userInteractive).async {
                started.increment()
                while let producer = gate.enter() {
                    _ = producer.push(packet)
                    if closed.value > 0 { misuse.increment() }
                    gate.leave()
                }
                done.signal()
            }
            while started.value == 0 {}
            gate.close()
            closed.increment()
            done.wait()
            violations += misuse.value
        }
        #expect(violations == 0)
    }
}

@Suite("UMP splitting")
struct UMPSplittingTests {

    private func split(_ words: [UInt32]) -> [RawPacket] {
        let ring = PacketRing(capacity: 64)
        // One spare word, so that an empty list has an address too.
        (words + [0]).withUnsafeBytes {
            receiveWords($0.baseAddress!, count: words.count, timestamp: 7, into: ring.producer)
        }
        var result: [RawPacket] = []
        _ = ring.drain { result.append($0) }
        return result
    }

    @Test("Every message type has its word count", arguments: zip(
        UInt32(0)...15, [1, 1, 1, 2, 2, 4, 1, 1, 2, 2, 2, 3, 3, 4, 4, 4]))
    func sizes(type: UInt32, size: Int) throws {
        let first: [UInt32] = [type << 28 | 1, 2, 3, 4]
        let packets = split(Array(first.prefix(size)) + [0x20B0_0101])
        #expect(packets.map { Int($0.wordCount) } == [size, 1])
        let packet = try #require(packets.first)
        #expect(packet.words == (first[0], size > 1 ? 2 : 0, size > 2 ? 3 : 0, size > 3 ? 4 : 0))
        #expect(packets.allSatisfy { $0.timestamp == 7 })
    }

    @Test("A truncated tail becomes one packet with the remaining words")
    func truncatedTail() throws {
        let packets = split([0x20B0_0101, 0x5000_0000, 0x1111_1111, 0x2222_2222])
        try #require(packets.map { Int($0.wordCount) } == [1, 3])
        #expect(packets[1].words == (0x5000_0000, 0x1111_1111, 0x2222_2222, 0))
        #expect(split([0x40B0_0000]).map { Int($0.wordCount) } == [1])
        #expect(split([]).isEmpty)
    }

    @Test("All packets of an event list are read, with their own timestamps clamped")
    func eventList() {
        let size = 256
        let memory = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { memory.deallocate() }
        let list = memory.assumingMemoryBound(to: MIDIEventList.self)
        var current = MIDIEventListInit(list, ._2_0)
        current = MIDIEventListAdd(list, size, current, 5, 2, [0x40B0_0100, 0x1234_5678])
        current = MIDIEventListAdd(list, size, current, 9, 3, [0x10F8_0000, 0x40B0_0200, 0xFFFF_FFFF])
        let ring = PacketRing(capacity: 8)
        receiveEvents(list, now: 8, into: ring.producer)
        var packets: [RawPacket] = []
        _ = ring.drain { packets.append($0) }
        #expect(packets.map(\.timestamp) == [5, 8, 8])
        #expect(packets.map(\.wordCount) == [2, 1, 2])
        #expect(packets.map(\.words.0) == [0x40B0_0100, 0x10F8_0000, 0x40B0_0200])
        #expect(packets.map(\.words.1) == [0x1234_5678, 0, 0xFFFF_FFFF])
    }

    @Test("The layout the receive path assumes matches CoreMIDI's structures")
    func layout() {
        #expect(MemoryLayout<MIDIEventList>.offset(of: \.numPackets) == 4)
        #expect(MemoryLayout<MIDIEventList>.offset(of: \.packet) == 8)
        #expect(MemoryLayout<MIDIEventPacket>.offset(of: \.timeStamp) == 0)
        #expect(MemoryLayout<MIDIEventPacket>.offset(of: \.wordCount) == 8)
        #expect(MemoryLayout<MIDIEventPacket>.offset(of: \.words) == 12)
    }
}

@Suite("MIDISources", .serialized)
struct MIDISourcesTests {

    @Test("A virtual source is listed with its unique ID and its own name")
    func lists() throws {
        // Visible to other applications, as a listed source must be, so it never sends.
        let source = TestSource(._1_0, isPrivate: false)
        defer { source.dispose() }
        let info = try #require(MIDISources.all().first { $0.id == source.id })
        #expect(info.portName == source.name)
        #expect(info.deviceName == source.name)
        #expect(info.isOnline)
        source.dispose()
        #expect(MIDISources.all().contains { $0.id == source.id } == false)
    }
}

/// A count shared between a test and the threads or callbacks it starts.
private final class Counter: Sendable {
    private let count = Atomic<Int>(0)
    var value: Int { count.load(ordering: .acquiring) }
    func increment() { count.add(1, ordering: .acquiringAndReleasing) }
}
