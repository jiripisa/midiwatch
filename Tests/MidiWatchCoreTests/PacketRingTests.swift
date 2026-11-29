import Foundation
import Testing
@testable import MidiWatchCore

@Suite("PacketRing")
struct PacketRingTests {

    /// Every field depends on `i`, so a torn or stale packet cannot pass for a good one.
    private func packet(_ i: UInt32) -> RawPacket {
        RawPacket(timestamp: UInt64(i) &* 3, wordCount: UInt8(1 + i % 4), words: (i, ~i, i &* 7, i ^ 0x5A5A_5A5A))
    }

    private func isPacket(_ p: RawPacket, _ i: UInt32) -> Bool {
        p.timestamp == UInt64(i) &* 3 && p.wordCount == UInt8(1 + i % 4)
            && p.words == (i, ~i, i &* 7, i ^ 0x5A5A_5A5A)
    }

    @Test("Order and content survive 100,000 items between two threads", arguments: [64, 32_768])
    func twoThreads(capacity: Int) {
        let total: UInt32 = 100_000
        let ring = PacketRing(capacity: capacity)
        let producer = Thread {
            for i in 0..<total {
                while !ring.push(self.packet(i)) { sched_yield() }
            }
        }
        producer.start()
        var next: UInt32 = 0
        var wrong = 0
        let deadline = ContinuousClock.now + .seconds(60)
        while next < total, ContinuousClock.now < deadline {
            let count = ring.drain { p in
                if !isPacket(p, next) { wrong += 1 }
                next += 1
            }
            if count == 0 { sched_yield() }
        }
        #expect(next == total)
        #expect(wrong == 0)
    }

    @Test("A full ring rejects the new packet, counts it and keeps what it holds")
    func full() {
        let ring = PacketRing(capacity: 4)
        for i in 0..<4 { #expect(ring.push(packet(UInt32(i)))) }
        #expect(ring.lost == 0)
        #expect(ring.push(packet(99)) == false)
        #expect(ring.lost == 1)
        var seen: [UInt32] = []
        #expect(ring.drain { seen.append($0.words.0) } == 4)
        #expect(seen == [0, 1, 2, 3])
        #expect(ring.push(packet(5)))
        #expect(ring.lost == 1)
    }

    @Test("The default capacity holds 2 s at 10,000 messages per second")
    func capacity() {
        let ring = PacketRing()
        for i in 0..<20_000 { _ = ring.push(packet(UInt32(i))) }
        #expect(ring.lost == 0)
        #expect(ring.drain { _ in } == 20_000)
    }

    @Test("The whole capacity is usable, also after wrapping")
    func wholeCapacity() {
        let ring = PacketRing(capacity: 8)
        for round in 0..<5 {
            for i in 0..<8 { #expect(ring.push(packet(UInt32(round * 8 + i)))) }
            #expect(ring.push(packet(0)) == false)
            var seen: [RawPacket] = []
            #expect(ring.drain { seen.append($0) } == 8)
            #expect(zip(seen, UInt32(round * 8)...).allSatisfy { isPacket($0, $1) })
        }
        #expect(ring.lost == 5)
    }

    @Test("discardAll empties the ring and is not a loss")
    func discardAll() {
        let ring = PacketRing(capacity: 8)
        for i in 0..<8 { _ = ring.push(packet(UInt32(i))) }
        ring.discardAll()
        #expect(ring.drain { _ in } == 0)
        #expect(ring.lost == 0)
        #expect(ring.push(packet(42)))
        var seen: [UInt32] = []
        #expect(ring.drain { seen.append($0.words.0) } == 1)
        #expect(seen == [42])
    }

    @Test("A packet is free for the producer as soon as the body has it")
    func drainFreesSlots() {
        let ring = PacketRing(capacity: 2)
        _ = ring.push(packet(0))
        _ = ring.push(packet(1))
        var accepted: [Bool] = []
        // The drain ends with what was there when it began, so a busy producer cannot hold it.
        #expect(ring.drain { _ in accepted.append(ring.push(packet(2))) } == 2)
        #expect(accepted == [true, true])
        #expect(ring.drain { _ in } == 2)
    }

    @Test("Timestamps 0 and in the future become now")
    func timestamps() {
        #expect(clampTimestamp(0, now: 5) == 5)
        #expect(clampTimestamp(9, now: 5) == 5)
        #expect(clampTimestamp(3, now: 5) == 3)
        #expect(clampTimestamp(5, now: 5) == 5)
    }
}
