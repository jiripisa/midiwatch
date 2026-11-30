import Synchronization

/// A lock-free queue between one producer (CoreMIDI's receive thread) and one consumer (the
/// thread that processes the messages). All storage is allocated in `init`.
///
/// The ring never drops what it holds: when it is full, the new packet is rejected and counted. Each
/// item knows the count at its time (`RawPacket.totalLost`), which tells where the lost ones would be.
///
/// At most one thread at a time may push, and at most one may drain or discard.
public final class PacketRing: @unchecked Sendable {

    /// The end the receive callback writes to. It does not keep the ring alive.
    package let producer: PacketRingProducer

    /// `capacity` is the number of packets the ring can hold; it must be a power of two.
    public init(capacity: Int = 32_768) {
        precondition(capacity > 0 && capacity & (capacity - 1) == 0, "the capacity must be a power of two")
        let storage = UnsafeMutablePointer<RingStorage>.allocate(capacity: 1)
        storage.initialize(to: RingStorage(capacity: capacity))
        producer = PacketRingProducer(storage: storage)
    }

    deinit {
        producer.storage.deinitialize(count: 1)
        producer.storage.deallocate()
    }

    /// Adds a packet; false means the ring was full, and the packet was counted in `lost`.
    public func push(_ p: RawPacket) -> Bool {
        producer.push(p)
    }

    /// Adds a boundary (`RawPacket.boundary`). There is always room for it, also in a full ring,
    /// and nothing is lost by it. When no packet has come since the last boundary, that one stands
    /// for both. Pushing as far as threads are concerned.
    public func markBoundary(at timestamp: UInt64) {
        producer.markBoundary(at: timestamp)
    }

    /// Hands over, in order, the packets present when the call began, and returns their number.
    /// Boundaries are among them.
    /// Packets that arrive meanwhile wait for the next call, so a busy producer cannot hold the
    /// consumer here. `body` must not drain the ring itself.
    public func drain(_ body: (RawPacket) -> Void) -> Int {
        let storage = producer.storage
        // Relaxed: only this thread writes `head`.
        var head = storage.pointee.head.load(ordering: .relaxed)
        // Acquire, see `RingStorage`.
        let tail = storage.pointee.tail.load(ordering: .acquiring)
        let count = Int(tail &- head)
        while head != tail {
            let packet = storage.pointee.slots[storage.pointee.slot(head)]
            head &+= 1
            // Release after each packet, not at the end: a slow body must not keep slots that
            // are already copied out from the producer.
            storage.pointee.head.store(head, ordering: .releasing)
            body(packet)
        }
        return count
    }

    /// Drops everything present. A consumer operation, like `drain`; nothing counts as lost.
    public func discardAll() {
        let storage = producer.storage
        storage.pointee.head.store(storage.pointee.tail.load(ordering: .acquiring), ordering: .releasing)
    }

    /// Packets rejected because the ring was full, since the ring was created. Any thread may read it.
    public var lost: Int {
        // Relaxed: a counter on its own, no other memory depends on it.
        producer.storage.pointee.lost.load(ordering: .relaxed)
    }
}

/// The writing end of a `PacketRing` as a plain pointer, so that the realtime callback can use it
/// without touching any reference count. It is valid only as long as its ring lives.
package struct PacketRingProducer: @unchecked Sendable {

    fileprivate let storage: UnsafeMutablePointer<RingStorage>

    fileprivate init(storage: UnsafeMutablePointer<RingStorage>) {
        self.storage = storage
    }

    /// The producer as an opaque pointer, and back.
    package var address: UnsafeMutableRawPointer { UnsafeMutableRawPointer(storage) }

    package init(address: UnsafeMutableRawPointer) {
        storage = address.assumingMemoryBound(to: RingStorage.self)
    }

    /// Realtime safe: no locks, allocation or reference counting. False means full.
    package func push(_ p: RawPacket) -> Bool {
        // Relaxed: only this thread writes `tail`.
        let tail = storage.pointee.tail.load(ordering: .relaxed)
        // Acquire, see `RingStorage`.
        let head = storage.pointee.head.load(ordering: .acquiring)
        guard tail &- head < storage.pointee.capacity else {
            storage.pointee.lost.add(1, ordering: .relaxed)
            return false
        }
        storage.pointee.write(p, at: tail)
        return true
    }

    /// Never fails, see `RingStorage`.
    package func markBoundary(at timestamp: UInt64) {
        let tail = storage.pointee.tail.load(ordering: .relaxed)
        // The consumer never writes slots, so the last one can be read here, taken or not.
        if tail > 0, storage.pointee.slots[storage.pointee.slot(tail &- 1)].isBoundary { return }
        // The slot is free: the last item is a packet (or there is none), and its push has seen, with
        // acquire, a `head` that leaves at most `capacity` slots in use with it.
        storage.pointee.write(.boundary(at: timestamp), at: tail)
    }
}

/// `tail` counts the packets ever pushed and `head` those ever taken; the difference is the fill
/// level, and the slot of packet n is n modulo the number of slots. (The indices do not wrap around:
/// 2^64 packets never come.)
///
/// There is one slot more than `capacity`, for a boundary. One is enough: a packet is accepted only
/// below `capacity`, so the level is above it only after a boundary, which is then the last item,
/// and the next boundary merges with it.
///
/// Two release/acquire pairs are all the ordering the ring needs:
/// - `tail`: the producer writes the slot, then stores `tail` with release. A consumer that reads
///   this `tail` with acquire therefore sees the whole packet.
/// - `head`: the consumer copies the slot out, then stores `head` with release. A producer that
///   reads this `head` with acquire therefore overwrites the slot only after the copy is done.
///
/// Each side may see an old value of the other's index. That is safe: the consumer then finds
/// fewer packets and the producer less room than there is, never more. As each index has a single
/// writer and only grows, no total order between the two (sequential consistency) is needed.
private struct RingStorage: ~Copyable {

    let head = Atomic<UInt>(0)
    let tail = Atomic<UInt>(0)
    let lost = Atomic<Int>(0)
    let capacity: UInt
    let slots: UnsafeMutablePointer<RawPacket>

    init(capacity: Int) {
        self.capacity = UInt(capacity)
        slots = .allocate(capacity: capacity + 1)
        // Writing every slot also makes the memory resident, so the first pushes on the
        // realtime thread do not fault pages in.
        slots.initialize(repeating: RawPacket(timestamp: 0, wordCount: 0, words: (0, 0, 0, 0)), count: capacity + 1)
    }

    func slot(_ index: UInt) -> Int {
        Int(index % (capacity + 1))
    }

    /// For the producer, with its `tail`. The slot must be free.
    func write(_ p: RawPacket, at index: UInt) {
        slots[slot(index)] = p
        // Relaxed: only the producer writes `lost`.
        slots[slot(index)].totalLost = UInt32(truncatingIfNeeded: lost.load(ordering: .relaxed))
        tail.store(index &+ 1, ordering: .releasing)
    }

    deinit {
        slots.deallocate()
    }
}
