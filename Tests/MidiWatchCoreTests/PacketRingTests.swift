import Foundation
import Synchronization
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

    @Test("Each packet and boundary knows what was lost before it; it takes no room")
    func totalLost() {
        let ring = PacketRing(capacity: 4)
        func totals() -> [UInt32] {
            var totals: [UInt32] = []
            _ = ring.drain { totals.append($0.totalLost) }
            return totals
        }
        for i in UInt32(1)...6 { _ = ring.push(packet(i)) }
        #expect(totals() == [0, 0, 0, 0])
        for i in UInt32(1)...5 { _ = ring.push(packet(i)) }
        ring.markBoundary(at: 9)
        #expect(totals() == [2, 2, 2, 2, 3])
        _ = ring.push(packet(6))
        #expect(totals() == [3])
        #expect(MemoryLayout<RawPacket>.stride == 32)
    }

    @Test("Between two threads the losses are told where they were")
    func lossesUnderLoad() {
        let ring = PacketRing(capacity: 8)
        let total: UInt32 = 200_000
        let done = Atomic<Bool>(false)
        let producer = Thread {
            for i in 0..<total { _ = ring.push(self.packet(i)) }
            done.store(true, ordering: .releasing)
        }
        producer.start()
        var next: UInt32 = 0, told: UInt32 = 0, wrong = 0
        func take() -> Int {
            ring.drain { p in
                next += p.totalLost - told
                told = p.totalLost
                if !isPacket(p, next) { wrong += 1 }
                next += 1
            }
        }
        while !done.load(ordering: .acquiring) { if take() == 0 { sched_yield() } }
        _ = take()
        #expect(wrong == 0)
        #expect(Int(total) == Int(next) + ring.lost - Int(told))
        #expect(ring.lost > 0)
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

    /// Nil for a boundary.
    private func drained(_ ring: PacketRing) -> [UInt32?] {
        var seen: [UInt32?] = []
        _ = ring.drain { seen.append($0.isBoundary ? nil : $0.words.0) }
        return seen
    }

    @Test("A boundary comes in its place, with its time")
    func boundary() {
        let ring = PacketRing(capacity: 4)
        _ = ring.push(packet(1))
        ring.markBoundary(at: 77)
        _ = ring.push(packet(2))
        var seen: [RawPacket] = []
        #expect(ring.drain { seen.append($0) } == 3)
        #expect(seen.map(\.isBoundary) == [false, true, false])
        #expect(seen.map(\.timestamp) == [3, 77, 6])
    }

    @Test("A full ring takes a boundary after what it holds, and counts nothing as lost by it")
    func boundaryWhenFull() {
        let ring = PacketRing(capacity: 4)
        for round in UInt32(0)..<5 {
            let numbers = (0..<4).map { round * 4 + UInt32($0) }
            for i in numbers { #expect(ring.push(packet(i))) }
            ring.markBoundary(at: 1)
            #expect(ring.lost == Int(round))
            #expect(ring.push(packet(99)) == false)
            ring.markBoundary(at: 2)
            let expected: [UInt32?] = numbers + [nil]
            #expect(drained(ring) == expected)
            #expect(ring.lost == Int(round) + 1)
        }
    }

    @Test("Boundaries without a message between them are one, which keeps the first time")
    func boundariesMerge() {
        let ring = PacketRing(capacity: 4)
        _ = ring.push(packet(1))
        for time in UInt64(5)..<15 { ring.markBoundary(at: time) }
        var times: [UInt64] = []
        _ = ring.drain { if $0.isBoundary { times.append($0.timestamp) } }
        #expect(times == [5])
        // Also when the first one has been taken already.
        ring.markBoundary(at: 20)
        #expect(drained(ring) == [])
        _ = ring.push(packet(2))
        ring.markBoundary(at: 21)
        #expect(drained(ring) == [2, nil])
    }

    @Test("No boundary is forgotten in a ring that fills up again and again while it is drained")
    func boundariesUnderLoad() {
        let ring = PacketRing(capacity: 4)
        let blocks: UInt32 = 5_000
        let producer = Thread {
            for block in 0..<blocks {
                for i in 0..<6 { while !ring.push(self.packet(block * 6 + UInt32(i))) { sched_yield() } }
                ring.markBoundary(at: 1)
            }
        }
        producer.start()
        var seen: [UInt32?] = []
        let deadline = ContinuousClock.now + .seconds(60)
        while seen.count < Int(blocks) * 7, ContinuousClock.now < deadline {
            let new = drained(ring)
            seen += new
            if new.isEmpty { sched_yield() }
        }
        var expected: [UInt32?] = []
        for block in 0..<blocks {
            for i in UInt32(0)..<6 { expected.append(block * 6 + i) }
            expected.append(nil)
        }
        #expect(seen == expected)
    }

    @Test("Timestamps 0 and in the future become now")
    func timestamps() {
        #expect(clampTimestamp(0, now: 5) == 5)
        #expect(clampTimestamp(9, now: 5) == 5)
        #expect(clampTimestamp(3, now: 5) == 3)
        #expect(clampTimestamp(5, now: 5) == 5)
    }
}
