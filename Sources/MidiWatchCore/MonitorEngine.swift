import Darwin
import Dispatch
import Foundation
import Synchronization

/// What the UI asks for every frame, to see which ports need a redraw.
public struct PortSummary: Sendable {
    public let id: PortID
    /// Different after every change the UI must redraw the port for; never reused, also not by
    /// another port or by the same port after it was removed and added again.
    public let version: Int
    /// The time of the newest message since the last reset, 0 when there is none. Between resets
    /// it never goes back.
    public let lastActivity: Double
    /// The time of the message the port's panel appears with.
    public let firstSeen: Double?
    public let isOnline: Bool
    /// Messages that were lost since the last reset because a ring was full.
    public let lost: Int
    /// The source is there but could not be connected, so its messages do not arrive.
    public let linkFailed: Bool
}

/// Monitors the selected ports: takes the packets out of their rings and builds their states.
///
/// One thread of its own does all of it. It is the only consumer of the rings and the only writer
/// of the states, and it looks every 2 ms. The calls that change something are handed to it, and
/// return when it is done with them; calls may come from any thread but that one (so not from
/// within `CaptureSource`).
///
/// All times are seconds of CoreMIDI's host time.
///
/// A reader, such as the UI, can never make the thread lose messages. The thread takes the packets
/// out of the rings without any lock. If a reader holds a port's state just then, they wait in the
/// thread's own memory for the next look, and the other ports are not delayed.
///
/// The calls that change something do wait for readers, and the thread with them: a `read` whose
/// body stays for long then also keeps every ring from being drained. A ring of 32,768 packets
/// holds about 3 s at 10,000 messages/s; what comes after that is lost (and counted).
public final class MonitorEngine: Sendable {

    private let shared: Shared

    public convenience init(capture: any CaptureSource) {
        self.init(capture: capture, onApplied: nil)
    }

    /// `onApplied` is called on the engine's thread, outside its locks, for each packet that has
    /// reached the state, with the time since the packet's timestamp in seconds; for tests.
    init(capture: any CaptureSource, onApplied: (@Sendable (PortID, Double) -> Void)?) {
        let shared = Shared(now: hostSeconds(mach_absolute_time()))
        self.shared = shared
        let thread = Thread { EngineThread(shared, capture, onApplied).run() }
        thread.name = "MidiWatch engine"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    deinit {
        shared.perform(.shutDown)
    }

    // MARK: Commands

    /// While running, ports that are new are connected, and ports that are no longer selected are
    /// disconnected and lose their state. While stopped, the selection is only remembered.
    public func setSelection(_ ports: Set<PortID>) {
        shared.perform(.setSelection(ports))
    }

    /// Connects the selected ports. The states of ports that were selected before go on, with a
    /// gap in the history of those that have any, unless it ends with a gap already.
    public func start() {
        shared.perform(.start)
    }

    /// Takes in what has arrived, ends the sounding notes and disconnects. The states stay.
    public func stop() {
        shared.perform(.stop)
    }

    /// Empties all states and drops what waits to be taken in. Monitoring goes on if it was on.
    public func reset() {
        shared.perform(.reset)
    }

    /// The source of a port is no longer there, or no longer online. Its notes end.
    public func portDisappeared(_ p: PortID) {
        shared.perform(.portDisappeared(p))
    }

    /// The source of a port is there again. The gap is marked by the boundary that the capture
    /// source puts between two links, not here.
    public func portReappeared(_ p: PortID) {
        shared.perform(.portReappeared(p))
    }

    // MARK: Queries

    public var isRunning: Bool {
        shared.published.withLock { $0.stoppedAt == nil }
    }

    /// The current time, or while not running the time of the last stop (or of `init`).
    public var now: Double {
        // Host time is read inside the lock: a stop in between would otherwise make `now` go back.
        shared.published.withLock { $0.stoppedAt ?? hostSeconds(mach_absolute_time()) }
    }

    /// The ports that have a state, ordered by ID. Cheap enough for every frame.
    public func summaries() -> [PortSummary] {
        let boxes = shared.published.withLock { $0.boxes }
        return boxes.values.map { box in box.contents.withLock { $0.summary(box.id) } }
            .sorted { $0.id.rawValue < $1.id.rawValue }
    }

    /// Reads the state of a port; nil when it has none. The port's state is locked meanwhile, so
    /// `body` must be short, and must not call the engine.
    ///
    /// Neither the state nor its history may leave `body`, as the next message would then have to
    /// copy the whole history. `NoteTracker` and `ClockTracker` are made to be taken out.
    public func read<T>(_ p: PortID, _ body: (PortState) -> T) -> T? {
        guard let box = shared.published.withLock({ $0.boxes[p] }) else { return nil }
        var result: T?
        box.contents.withLock { result = body($0.state) }
        return result
    }
}

// MARK: - Between the engine's thread and the others

private enum Command: Sendable {
    case setSelection(Set<PortID>)
    case start, stop, reset
    case portDisappeared(PortID), portReappeared(PortID)
    case shutDown
}

/// What the thread and the users of the engine share. The thread must not hold the engine itself,
/// or the engine would never go away.
private final class Shared: Sendable {

    struct Published: Sendable {
        /// The time of the last stop, nil while running.
        var stoppedAt: Double?
        var boxes: [PortID: PortBox] = [:]
    }

    struct Request: Sendable {
        let command: Command
        let done: DispatchSemaphore
    }

    /// Written by the thread only.
    let published: Mutex<Published>
    let requests = Mutex<[Request]>([])
    /// Woken with each request.
    let alarm = Alarm()

    init(now: Double) {
        published = Mutex(Published(stoppedAt: now))
    }

    /// Returns when the thread has carried out `command`.
    func perform(_ command: Command) {
        let done = DispatchSemaphore(value: 0)
        requests.withLock { $0.append(Request(command: command, done: done)) }
        alarm.wake()
        done.wait()
    }
}

/// Lets the engine's thread sleep until a time has passed or another thread wakes it.
///
/// A critical timer, because the system may put off the others to save power: a semaphore's, a
/// condition's or `mach_wait_until`'s 2 ms were 3 ms (measured on macOS 27.2).
private final class Alarm: Sendable {

    private let queue: Int32

    init() {
        queue = kqueue()
        precondition(queue >= 0, "no kernel event queue: \(errno)")
        change(kevent64_s(
            ident: 0, filter: Int16(EVFILT_USER), flags: UInt16(EV_ADD | EV_CLEAR),
            fflags: 0, data: 0, udata: 0, ext: (0, 0)
        ))
    }

    deinit {
        close(queue)
    }

    /// Ends the wait, or the next one if the thread does not wait.
    func wake() {
        change(kevent64_s(
            ident: 0, filter: Int16(EVFILT_USER), flags: 0,
            fflags: UInt32(NOTE_TRIGGER), data: 0, udata: 0, ext: (0, 0)
        ))
    }

    /// Without a time, waits until woken. It may also end for no reason.
    func wait(microseconds: Int? = nil) {
        var timer = kevent64_s(
            ident: 1, filter: Int16(EVFILT_TIMER), flags: UInt16(EV_ADD | EV_ONESHOT),
            fflags: UInt32(NOTE_USECONDS | NOTE_CRITICAL), data: Int64(microseconds ?? 0), udata: 0, ext: (0, 0)
        )
        var event = kevent64_s()
        kevent64(queue, &timer, microseconds == nil ? 0 : 1, &event, 1, 0, nil)
    }

    private func change(_ change: kevent64_s) {
        var change = change
        kevent64(queue, &change, 1, nil, 0, 0, nil)
    }
}

/// The state of one port as the readers see it. Nothing but reading and changing it happens under
/// its lock. Only the engine's thread changes it.
private final class PortBox: Sendable {

    struct Contents: Sendable {
        var state = PortState()
        var version: Int
        var lastActivity = 0.0
        var firstSeen: Double?
        var isOnline = false
        var linkFailed = false

        func summary(_ id: PortID) -> PortSummary {
            PortSummary(
                id: id, version: version, lastActivity: lastActivity, firstSeen: firstSeen,
                isOnline: isOnline, lost: state.lost, linkFailed: linkFailed
            )
        }
    }

    let id: PortID
    let contents: Mutex<Contents>

    init(id: PortID, version: Int) {
        self.id = id
        contents = Mutex(Contents(version: version))
    }
}

// MARK: - The engine's thread

/// Everything here belongs to the engine's thread; the thread creates it and nobody else sees it.
private final class EngineThread {

    private struct Status: Equatable {
        var isOnline = false
        var linkFailed = false
        var lost = 0
    }

    /// What the thread knows about a port that has a state.
    private final class Port {
        let box: PortBox
        /// Kept after a disconnect, until the next connect: what is left in it must not come back.
        var ring: PacketRing?
        var isConnected = false
        /// Nil while disconnected.
        var link: LinkStatus?
        /// Taken out of the ring but not yet in the state, from index `next`, with losses in their places.
        var pending: [RawPacket] = []
        var next = 0
        /// Losses in earlier rings, less what a reset has cleared. With the ring's own they make `lost`.
        var lostOffset = 0
        /// Of what this ring has lost, how much is told by the marks in `pending` and in the state.
        var lostTold = 0
        /// What the readers should see, and what they see. They differ only until the next `apply`.
        var status = Status()
        var shownStatus = Status()

        var id: PortID { box.id }

        init(_ box: PortBox) {
            self.box = box
        }
    }

    /// In microseconds.
    private static let pollInterval = 2_000
    /// When a reader held a state. Shorter, as readers are.
    private static let retryInterval = 200
    private static let linkCheckInterval = 1.0
    /// Packets applied under one lock, so that readers do not wait long either.
    private static let batchSize = 64

    private let shared: Shared
    private let capture: any CaptureSource
    private let onApplied: (@Sendable (PortID, Double) -> Void)?

    private var isRunning = false
    private var selection: Set<PortID> = []
    /// The ports reported as disappeared, also those without a state.
    private var gone: Set<PortID> = []
    private var ports: [PortID: Port] = [:]
    private var version = 0
    private var nextLinkCheck = 0.0

    init(_ shared: Shared, _ capture: any CaptureSource, _ onApplied: (@Sendable (PortID, Double) -> Void)?) {
        self.shared = shared
        self.capture = capture
        self.onApplied = onApplied
    }

    func run() {
        while true {
            let isShutDown = autoreleasepool { performRequests() }
            if isShutDown { return }
            guard isRunning else {
                shared.alarm.wait()
                continue
            }
            let isDone = autoreleasepool { poll() }
            shared.alarm.wait(microseconds: isDone ? Self.pollInterval : Self.retryInterval)
        }
    }

    // MARK: Commands

    /// True when the thread must end.
    private func performRequests() -> Bool {
        let requests = shared.requests.withLock { requests in
            let taken = requests
            requests.removeAll()
            return taken
        }
        for request in requests {
            switch request.command {
            case .setSelection(let ports): setSelection(ports)
            case .start: start()
            case .stop: stop()
            case .reset: reset()
            case .portDisappeared(let port): disappeared(port)
            case .portReappeared(let port): reappeared(port)
            case .shutDown:
                // The engine is going away, so nobody can have sent a request after this one.
                for port in ports.values where port.isConnected { disconnect(port) }
                request.done.signal()
                return true
            }
            request.done.signal()
        }
        return false
    }

    private func setSelection(_ new: Set<PortID>) {
        selection = new
        if isRunning { applySelection() }
    }

    /// Gives every selected port a state and a connection, and takes the others' away.
    private func applySelection() {
        for port in ports.values where !selection.contains(port.id) {
            pull(port)
            apply(port, waiting: true)
            if port.isConnected { disconnect(port) }
            ports[port.id] = nil
            shared.published.withLock { _ = $0.boxes.removeValue(forKey: port.id) }
        }
        for id in selection where ports[id]?.isConnected != true {
            let port = ports[id] ?? Port(PortBox(id: id, version: nextVersion()))
            ports[id] = port
            connect(port)
            port.status.isOnline = port.link != .waiting && !gone.contains(id)
            apply(port, waiting: true)
            shared.published.withLock { $0.boxes[id] = port.box }
        }
    }

    private func start() {
        guard !isRunning else { return }
        isRunning = true
        shared.published.withLock { $0.stoppedAt = nil }
        // Before the connections, and so before any message.
        let time = now()
        for port in ports.values where selection.contains(port.id) {
            change(port) { $0.state.markGap(at: time) }
        }
        applySelection()
        nextLinkCheck = now() + Self.linkCheckInterval
    }

    private func stop() {
        guard isRunning else { return }
        isRunning = false
        for port in ports.values { pull(port) }
        // After the last packet was taken out, so that none is newer than this time.
        let time = shared.published.withLock { published in
            let time = now()
            published.stoppedAt = time
            return time
        }
        for port in ports.values {
            port.status.linkFailed = false
            apply(port, waiting: true)
            change(port) { $0.state.breakContinuity(at: time) }
        }
        for port in ports.values {
            if port.isConnected { disconnect(port) }
            port.link = nil
        }
    }

    private func reset() {
        for port in ports.values {
            port.ring?.discardAll()
            port.pending.removeAll()
            port.next = 0
            port.lostTold = port.ring?.lost ?? 0
            port.lostOffset = -port.lostTold
            port.status.lost = 0
            port.shownStatus.lost = 0
            // The old state is freed after the lock, it may be large.
            var state = PortState()
            change(port) { contents in
                swap(&contents.state, &state)
                contents.lastActivity = 0
                contents.firstSeen = nil
            }
        }
    }

    private func disappeared(_ id: PortID) {
        guard gone.insert(id).inserted, let port = ports[id] else { return }
        pull(port)
        port.status.isOnline = false
        apply(port, waiting: true)
        // Stop has already ended everything.
        if isRunning {
            let time = now()
            change(port) { $0.state.breakContinuity(at: time) }
        }
    }

    private func reappeared(_ id: PortID) {
        gone.remove(id)
        guard let port = ports[id] else { return }
        port.status.isOnline = true
        // Also when the port is linked: that may be the old link, if the capture source has not yet
        // noticed the change. If the link is good, this does nothing.
        if isRunning { connect(port) }
        apply(port, waiting: true)
    }

    // MARK: Connections

    private func connect(_ port: Port) {
        // What was left in the ring at stop, or came later, if this ring is handed out again.
        if !port.isConnected { port.ring?.discardAll() }
        do {
            let ring = try capture.connect(port.id)
            if let old = port.ring, old !== ring {
                port.lostOffset += old.lost
                port.lostTold = 0
            }
            port.ring = ring
            port.isConnected = true
            setLink(port, capture.linkStatus(port.id) ?? .waiting)
        } catch CaptureError.sourceNotFound {
            setLink(port, .waiting)
        } catch {
            setLink(port, .failed)
        }
    }

    private func disconnect(_ port: Port) {
        capture.disconnect(port.id)
        port.isConnected = false
    }

    private func setLink(_ port: Port, _ link: LinkStatus) {
        port.link = link
        port.status.linkFailed = link == .failed
    }

    /// Tries again what is not linked, also what only waits, in case a notification was missed. Links
    /// fail and come back inside the capture source, without anyone telling the engine.
    private func checkLinks() {
        for port in ports.values {
            let before = port.link
            if port.isConnected, capture.linkStatus(port.id) == .linked {
                setLink(port, .linked)
            } else {
                connect(port)
                // So its source is there, whatever was reported.
                if port.link == .linked {
                    gone.remove(port.id)
                    port.status.isOnline = true
                }
            }
            // It came back before anyone saw that it had been away.
            if before == .waiting, port.link != .waiting, !gone.contains(port.id) { port.status.isOnline = true }
        }
    }

    // MARK: Packets

    /// False when a reader kept some packets from being applied.
    private func poll() -> Bool {
        for port in ports.values { pull(port) }
        let time = now()
        if time >= nextLinkCheck {
            nextLinkCheck = time + Self.linkCheckInterval
            checkLinks()
        }
        var isDone = true
        for port in ports.values where !apply(port, waiting: false) { isDone = false }
        return isDone
    }

    private func pull(_ port: Port) {
        guard port.isConnected, let ring = port.ring else { return }
        // Read before the packets: of what was lost until now, those that come after it know.
        let lost = ring.lost
        _ = ring.drain { packet in
            tellLoss(port, upTo: Int(packet.totalLost), at: packet.timestamp)
            port.pending.append(packet)
        }
        // What none of them knows was lost after them.
        tellLoss(port, upTo: lost, at: mach_absolute_time())
    }

    /// The ring was full, so the loss began right after the packet before it, if that one is known.
    private func tellLoss(_ port: Port, upTo total: Int, at timestamp: UInt64) {
        guard total > port.lostTold else { return }
        port.pending.append(.loss(UInt32(total - port.lostTold), at: port.pending.last?.timestamp ?? timestamp))
        port.lostTold = total
    }

    /// Moves the pulled packets and the status into the state. Unless it may wait for a reader, it
    /// returns false when one holds the state; the rest then stays for the next time.
    @discardableResult
    private func apply(_ port: Port, waiting: Bool) -> Bool {
        if port.isConnected { port.status.lost = port.lostOffset + (port.ring?.lost ?? 0) }
        while port.next < port.pending.count || port.status != port.shownStatus {
            let batch = port.next..<min(port.next + Self.batchSize, port.pending.count)
            let status = port.status
            let version = nextVersion()
            let isFree = withContents(port, waiting: waiting) { contents in
                var isChanged = status != port.shownStatus
                contents.isOnline = status.isOnline
                contents.linkFailed = status.linkFailed
                contents.state.lost = status.lost
                for index in batch {
                    let packet = port.pending[index]
                    let time = hostSeconds(packet.timestamp)
                    if packet.isMark {
                        contents.state.breakContinuity(at: time)
                        if packet.isBoundary {
                            contents.state.markGap(at: time)
                        } else {
                            contents.state.history.appendLoss(packet.lossCount, at: time)
                        }
                        isChanged = true
                        continue
                    }
                    guard contents.state.apply(packet, seconds: time) else { continue }
                    isChanged = true
                    contents.lastActivity = max(contents.lastActivity, time)
                    if contents.firstSeen == nil { contents.firstSeen = time }
                }
                if isChanged { contents.version = version }
            }
            guard isFree else { return false }
            port.shownStatus = status
            port.next = batch.upperBound
            if let onApplied {
                let time = now()
                for index in batch where !port.pending[index].isMark {
                    onApplied(port.id, time - hostSeconds(port.pending[index].timestamp))
                }
            }
        }
        port.pending.removeAll(keepingCapacity: true)
        port.next = 0
        return true
    }

    // MARK: Helpers

    /// Changes a state and its version, waiting for a reader.
    private func change(_ port: Port, _ body: (inout PortBox.Contents) -> Void) {
        let version = nextVersion()
        _ = withContents(port, waiting: true) { contents in
            body(&contents)
            contents.version = version
        }
    }

    /// False when a reader holds the state and `waiting` is not set.
    private func withContents(_ port: Port, waiting: Bool, _ body: (inout PortBox.Contents) -> Void) -> Bool {
        if waiting {
            port.box.contents.withLock { body(&$0) }
            return true
        }
        return port.box.contents.withLockIfAvailable { body(&$0) } != nil
    }

    private func nextVersion() -> Int {
        version += 1
        return version
    }

    private func now() -> Double {
        hostSeconds(mach_absolute_time())
    }
}

private extension PortState {
    /// A state without history gets no gap, as there is nothing it would separate.
    mutating func markGap(at time: Double) {
        if history.count > 0 { history.appendGap(at: time) }
    }
}

/// Seconds per unit of host time.
private let hostUnit: Double = {
    var base = mach_timebase_info_data_t()
    mach_timebase_info(&base)
    return Double(base.numer) / Double(base.denom) / 1e9
}()

private func hostSeconds(_ hostTime: UInt64) -> Double {
    Double(hostTime) * hostUnit
}
