import Darwin
import MidiWatchCore
import Synchronization

/// A capture source whose sources come, go, fail and send when a test says so.
final class FakeSource: CaptureSource {

    fileprivate struct State {
        var rings: [PortID: PacketRing] = [:]
        var links: [PortID: LinkStatus] = [:]
        var absent: Set<PortID> = []
        var refusing: Set<PortID> = []
        /// The ports whose ring has had a link.
        var wasLinked: Set<PortID> = []
        var connects: [PortID] = []
        var disconnects: [PortID] = []
    }

    private let state = Mutex(State())
    private let capacity: Int
    private let reusesRings: Bool
    private let onConnect: @Sendable (PortID, PacketRing) -> Void

    /// `reusesRings` hands out the old ring after a disconnect, which a source need not avoid.
    /// `onConnect` runs when a ring is handed out for a port that was not connected.
    init(
        capacity: Int = 1 << 12, reusesRings: Bool = false,
        onConnect: @escaping @Sendable (PortID, PacketRing) -> Void = { _, _ in }
    ) {
        self.capacity = capacity
        self.reusesRings = reusesRings
        self.onConnect = onConnect
    }

    func connect(_ port: PortID) throws -> PacketRing {
        let (ring, isNew) = try state.withLock { state throws -> (PacketRing, Bool) in
            state.connects.append(port)
            let isNew = state.links[port] == nil
            if isNew {
                if state.absent.contains(port) { throw CaptureError.sourceNotFound(port) }
                if !reusesRings || state.rings[port] == nil { state.rings[port] = PacketRing(capacity: capacity) }
            }
            if isNew { state.wasLinked.remove(port) }
            state.relink(port)
            return (state.rings[port]!, isNew)
        }
        if isNew { onConnect(port, ring) }
        return ring
    }

    func linkStatus(_ port: PortID) -> LinkStatus? { state.withLock { $0.links[port] } }

    func disconnect(_ port: PortID) {
        state.withLock {
            if $0.links.removeValue(forKey: port) != nil { $0.disconnects.append(port) }
        }
    }

    func disconnectAll() {
        for port in connected { disconnect(port) }
    }

    // MARK: For the tests

    var connected: Set<PortID> { state.withLock { Set($0.links.keys) } }
    var connects: [PortID] { state.withLock { $0.connects } }
    var disconnects: [PortID] { state.withLock { $0.disconnects } }

    /// The ring handed out last, also after a disconnect.
    func ring(_ port: PortID) -> PacketRing? { state.withLock { $0.rings[port] } }

    /// Takes the source away, or brings it back; a connected port is then linked by itself, as
    /// `MIDICapture` does it, unless the source refuses.
    func setPresent(_ port: PortID, _ isPresent: Bool) {
        state.withLock { state in
            if isPresent { state.absent.remove(port) } else { state.absent.insert(port) }
            if state.links[port] != nil { state.relink(port) }
        }
    }

    /// The source is there, and nobody is told; the next `connect` sees it.
    func comeBackUnnoticed(_ port: PortID) {
        state.withLock { _ = $0.absent.remove(port) }
    }

    /// A refusing source loses its link. One that no longer refuses is linked by the next `connect`.
    func setRefusing(_ port: PortID, _ refuses: Bool) {
        state.withLock { state in
            if refuses { state.refusing.insert(port) } else { state.refusing.remove(port) }
            if refuses, state.links[port] != nil { state.relink(port) }
        }
    }

    /// Pushes one message with the given words, stamped `at` (now when nil).
    @discardableResult
    func push(_ port: PortID, _ words: UInt32..., at timestamp: UInt64? = nil) -> Bool {
        guard let ring = ring(port) else { return false }
        return ring.push(Self.packet(words, at: timestamp))
    }

    static func packet(_ words: [UInt32], at timestamp: UInt64? = nil) -> RawPacket {
        let w = words + [0, 0, 0, 0]
        return RawPacket(
            timestamp: timestamp ?? mach_absolute_time(), wordCount: UInt8(words.count),
            words: (w[0], w[1], w[2], w[3])
        )
    }
}

private extension FakeSource.State {
    /// Links the port to its source as it is now, as `MIDICapture` does it.
    mutating func relink(_ port: PortID) {
        guard !absent.contains(port) else { return links[port] = .waiting }
        if links[port] == .linked, !refusing.contains(port) { return }
        if wasLinked.contains(port) { rings[port]?.markBoundary(at: mach_absolute_time()) }
        links[port] = refusing.contains(port) ? .failed : .linked
        if links[port] == .linked { wasLinked.insert(port) }
    }
}
