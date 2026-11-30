import CoreMIDI
import Dispatch
import MidiWatchCore
import Synchronization

/// Captures sources into rings, one ring per connected port.
///
/// There are two input ports, one per protocol, and each source is connected to the one that
/// speaks its own protocol, so CoreMIDI does not convert anything. When a source changes its
/// protocol, or goes away and comes back, it is connected anew with the same ring.
///
/// `connect` and the other calls may come from any thread. The receive callback shares nothing
/// with them but the `ReceiveGate`s.
public final class MIDICapture: CaptureSource {

    /// CoreMIDI's `MIDIPortConnectSource`, or what a test puts in its place.
    typealias ConnectSource = @Sendable (MIDIPortRef, MIDIEndpointRef, UnsafeMutableRawPointer) -> OSStatus

    private struct State {
        var client = MIDIClientRef()
        var port1 = MIDIPortRef()
        var port2 = MIDIPortRef()
        var connections: [PortID: Connection] = [:]
    }

    /// A port the user of this class wants captured. `link` is nil while its source is away, and
    /// when the source is there but the last attempt to link it failed.
    private struct Connection {
        let ring = PacketRing()
        var link: Link?
        var wasLinked = false
        var hasFailed = false
        /// Of an attempt to link that was refused, so never linked; the next attempt takes it.
        var unusedGate: ReceiveGate?

        var status: LinkStatus { link != nil ? .linked : hasFailed ? .failed : .waiting }
    }

    /// A connection of a source to an input port, as CoreMIDI knows it.
    private struct Link {
        let endpoint: MIDIEndpointRef
        let protocolID: MIDIProtocolID
        let inputPort: MIDIPortRef
        let gate: ReceiveGate
    }

    private let state = Mutex(State())
    private let onSetupChanged: @Sendable () -> Void
    private let connectSource: ConnectSource
    /// Notifications are handled here, not in CoreMIDI's callback, so that no CoreMIDI call is
    /// made, and no lock waited for, below one of CoreMIDI's own.
    private let notificationQueue = DispatchQueue(label: "MidiWatch.MIDICapture", qos: .userInitiated)
    private let isUpdatePending = Atomic<Bool>(false)

    /// `onSetupChanged` is called on a private queue after sources came, went or changed. One call
    /// can stand for several changes.
    public convenience init(onSetupChanged: @escaping @Sendable () -> Void) {
        self.init(onSetupChanged: onSetupChanged, connectSource: { MIDIPortConnectSource($0, $1, $2) })
    }

    init(onSetupChanged: @escaping @Sendable () -> Void, connectSource: @escaping ConnectSource) {
        self.onSetupChanged = onSetupChanged
        self.connectSource = connectSource
        MIDINotifications.startThread()
        // Without CoreMIDI the sources cannot be seen either; `connect` tries again and reports it.
        try? state.withLock { try openIfNeeded(&$0) }
    }

    deinit {
        disconnectAll()
        state.withLock {
            MIDIPortDispose($0.port1)
            MIDIPortDispose($0.port2)
        }
        // The client stays: CoreMIDI strongly discourages disposing of an application's last one.
        // It holds no reference to this object.
    }

    public func connect(_ port: PortID) throws -> PacketRing {
        try state.withLock { state in
            try openIfNeeded(&state)
            // Before the ring is allocated, as callers may ask for an absent source again and again.
            // One that is offline is not absent: it waits here, and is linked as soon as it is there.
            if state.connections[port] == nil, !MIDISources.exists(port) {
                throw CaptureError.sourceNotFound(port)
            }
            var connection = state.connections[port] ?? Connection()
            update(&connection, port, state)
            state.connections[port] = connection
            return connection.ring
        }
    }

    public func linkStatus(_ port: PortID) -> LinkStatus? {
        state.withLock { $0.connections[port]?.status }
    }

    public func disconnect(_ port: PortID) {
        state.withLock { state in
            if var connection = state.connections.removeValue(forKey: port) { unlink(&connection) }
        }
    }

    public func disconnectAll() {
        state.withLock { state in
            for var connection in state.connections.values { unlink(&connection) }
            state.connections.removeAll()
        }
    }

    /// The protocol a connected port is read in, nil while it is not connected to a source; for tests.
    func linkedProtocol(_ port: PortID) -> MIDIProtocolID? {
        state.withLock { $0.connections[port]?.link?.protocolID }
    }

    /// The gate of a connected port's current link, or of its last refused one; for tests.
    func gate(_ port: PortID) -> ReceiveGate? {
        state.withLock { $0.connections[port].flatMap { $0.link?.gate ?? $0.unusedGate } }
    }

    // MARK: Set-up and notifications

    private func openIfNeeded(_ state: inout State) throws {
        if state.client == 0 {
            try check(MIDIClientCreateWithBlock("MidiWatch" as CFString, &state.client) { [weak self] notification in
                switch notification.pointee.messageID {
                case .msgSetupChanged, .msgObjectAdded, .msgObjectRemoved, .msgPropertyChanged: self?.scheduleUpdate()
                default: break
                }
            })
        }
        if state.port1 == 0 { try openPort(&state.port1, "Input 1.0", ._1_0, state.client) }
        if state.port2 == 0 { try openPort(&state.port2, "Input 2.0", ._2_0, state.client) }
    }

    private func openPort(
        _ port: inout MIDIPortRef, _ name: String, _ protocolID: MIDIProtocolID, _ client: MIDIClientRef
    ) throws {
        // Realtime from here on: no locks, allocation, logging or reference counting. The block
        // captures nothing, and everything it reaches is plain memory behind pointers. (Swift's
        // block thunk still calls swift_retain and swift_release, on a null context, which do nothing.)
        try check(MIDIInputPortCreateWithProtocol(client, name as CFString, protocolID, &port) { list, refCon in
            guard let refCon else { return }
            let gate = ReceiveGate(refCon: refCon)
            guard let producer = gate.enter() else { return }
            receiveEvents(list, now: mach_absolute_time(), into: producer)
            gate.leave()
        })
    }

    private func check(_ status: OSStatus) throws {
        if status != noErr { throw CaptureError.unavailable(status) }
    }

    /// A change comes as several notifications; they share one update.
    private func scheduleUpdate() {
        guard !isUpdatePending.exchange(true, ordering: .acquiringAndReleasing) else { return }
        notificationQueue.async { [weak self] in
            guard let self else { return }
            // Cleared first, so that a notification during the update leads to another one.
            isUpdatePending.store(false, ordering: .releasing)
            state.withLock { state in
                for (port, var connection) in state.connections {
                    self.update(&connection, port, state)
                    state.connections[port] = connection
                }
            }
            onSetupChanged()
        }
    }

    // MARK: Links

    /// Makes the link match the source as it is now: its endpoint, which goes away or offline with its
    /// device and may be another one when that comes back, and its protocol. A connection that is left without a link gets another try with the
    /// next change, or when its port is connected again.
    private func update(_ connection: inout Connection, _ port: PortID, _ state: borrowing State) {
        connection.hasFailed = false
        guard let endpoint = MIDISources.endpoint(port) else { return unlink(&connection) }
        let protocolID = MIDISources.nativeProtocol(of: endpoint)
        if let link = connection.link, link.endpoint == endpoint, link.protocolID == protocolID { return }

        // The old link goes first: with both, messages would arrive twice and from two producers.
        unlink(&connection)
        // Now no gate to the ring is open, so this thread is its only producer.
        if connection.wasLinked { connection.ring.markBoundary(at: mach_absolute_time()) }
        let inputPort = protocolID == ._2_0 ? state.port2 : state.port1
        let gate = connection.unusedGate ?? ReceiveGate()
        gate.open(connection.ring)
        guard connectSource(inputPort, endpoint, gate.refCon) == noErr else {
            gate.close()
            connection.unusedGate = gate
            connection.hasFailed = true
            return
        }
        connection.unusedGate = nil
        connection.wasLinked = true
        connection.link = Link(endpoint: endpoint, protocolID: protocolID, inputPort: inputPort, gate: gate)
    }

    /// After this the callback no longer touches the connection's ring, see `ReceiveGate`.
    private func unlink(_ connection: inout Connection) {
        guard let link = connection.link else { return }
        connection.link = nil
        // Fails when the source is gone, which is just as well.
        MIDIPortDisconnectSource(link.inputPort, link.endpoint)
        link.gate.close()
    }
}

// MARK: - Between the receive callback and the life of a ring

/// What a connection's refCon points to: it lets the receive callback reach a ring, and lets
/// `close` make sure that the callback has finished with it.
///
/// A ring may be freed, or get another producer, only when no callback uses it any more.
/// CoreMIDI does not document that no callback runs when `MIDIPortDisconnectSource` returns. On
/// macOS 27.2 it was seen to wait for the running one, but a guarantee must not rest on that. So
/// the refCon is not the ring itself but this gate:
/// - The memory behind a gate is never freed, and a gate that was once linked is never opened
///   again, so a callback that comes late finds a closed gate, not a freed ring or one that has
///   another producer. It costs a few bytes per link made, which happens when monitoring starts and
///   when a source comes back or changes. A refused attempt, which may be repeated every second,
///   costs nothing: CoreMIDI did not take its gate, so the next attempt uses it.
/// - The callback announces itself in `active` before it looks for the ring. `close` takes the
///   ring away first and then waits until `active` is 0.
///
/// This needs sequential consistency: each side writes one variable and then reads the other one,
/// and acquire/release would let both read the old value (the callback the ring, `close` the 0).
/// In the single order of these four operations, either the callback's load of `ring` comes after
/// `close` stored nil, and it goes away empty-handed; or it comes before, then so does its
/// announcement, and `close` sees it and waits. `leave` is a release that `close`'s load
/// acquires, so all the callback wrote into the ring happens before `close` returns.
struct ReceiveGate: @unchecked Sendable {

    private struct Storage: ~Copyable {
        let active = Atomic<Int>(0)
        let ring = Atomic<UnsafeMutableRawPointer?>(nil)
    }

    private let storage: UnsafeMutablePointer<Storage>

    /// A new gate, closed.
    init() {
        storage = .allocate(capacity: 1)
        storage.initialize(to: Storage())
    }

    static func open(_ ring: PacketRing) -> ReceiveGate {
        let gate = ReceiveGate()
        gate.open(ring)
        return gate
    }

    /// `ring` must stay alive until `close` returns. What was pushed into it before, such as a
    /// boundary, happens before all the callback does, as `enter` reads what is stored here.
    func open(_ ring: PacketRing) {
        storage.pointee.ring.store(ring.producer.address, ordering: .sequentiallyConsistent)
    }

    var refCon: UnsafeMutableRawPointer { UnsafeMutableRawPointer(storage) }

    init(refCon: UnsafeMutableRawPointer) {
        storage = refCon.assumingMemoryBound(to: Storage.self)
    }

    /// Realtime. When it returns a producer, `leave` must follow; nil means the gate is closed.
    func enter() -> PacketRingProducer? {
        storage.pointee.active.add(1, ordering: .sequentiallyConsistent)
        guard let address = storage.pointee.ring.load(ordering: .sequentiallyConsistent) else {
            leave()
            return nil
        }
        return PacketRingProducer(address: address)
    }

    /// Realtime.
    func leave() {
        storage.pointee.active.subtract(1, ordering: .releasing)
    }

    /// Returns when no callback uses the ring and none will. The callback never waits for anything,
    /// so this is a matter of microseconds. Not for the realtime thread.
    func close() {
        storage.pointee.ring.store(nil, ordering: .sequentiallyConsistent)
        while storage.pointee.active.load(ordering: .sequentiallyConsistent) != 0 { usleep(50) }
    }
}

// MARK: - Realtime

/// Copies the messages of an event list into the ring. `now` is the time of the callback.
///
/// The list is read by offsets: its packets have variable length, so a whole `MIDIEventPacket`
/// must never be loaded.
func receiveEvents(_ list: UnsafePointer<MIDIEventList>, now: UInt64, into ring: PacketRingProducer) {
    let list = UnsafeRawPointer(list)
    var remaining = list.load(fromByteOffset: 4, as: UInt32.self)
    var packet = list + 8
    while remaining > 0 {
        let timestamp = packet.loadUnaligned(as: UInt64.self)
        let count = Int(packet.load(fromByteOffset: 8, as: UInt32.self))
        receiveWords(packet + 12, count: count, timestamp: clampTimestamp(timestamp, now: now), into: ring)
        packet += 12 + count * 4
        remaining -= 1
    }
}

/// Splits the words of one event packet into Universal MIDI Packets. A truncated tail becomes one
/// packet with the words that are there. A full ring counts what it rejects.
func receiveWords(_ words: UnsafeRawPointer, count: Int, timestamp: UInt64, into ring: PacketRingProducer) {
    var index = 0
    while index < count {
        let first = words.load(fromByteOffset: index * 4, as: UInt32.self)
        let size = min(umpWordCount(first), count - index)
        var packet = RawPacket(timestamp: timestamp, wordCount: UInt8(size), words: (first, 0, 0, 0))
        if size > 1 { packet.words.1 = words.load(fromByteOffset: (index + 1) * 4, as: UInt32.self) }
        if size > 2 { packet.words.2 = words.load(fromByteOffset: (index + 2) * 4, as: UInt32.self) }
        if size > 3 { packet.words.3 = words.load(fromByteOffset: (index + 3) * 4, as: UInt32.self) }
        _ = ring.push(packet)
        index += size
    }
}

/// The length of a Universal MIDI Packet by its message type, the top four bits of its first word.
private func umpWordCount(_ firstWord: UInt32) -> Int {
    switch firstWord >> 28 {
    case 0x0, 0x1, 0x2, 0x6, 0x7: 1
    case 0x3, 0x4, 0x8, 0x9, 0xA: 2
    case 0xB, 0xC: 3
    default: 4
    }
}
