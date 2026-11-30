import Darwin
import Foundation
@testable import MidiWatchCore
import Synchronization
@testable import MidiWatch

let portA = PortID(rawValue: 1), portB = PortID(rawValue: 2)

/// A capture source whose ports are always there.
final class FakeCapture: CaptureSource {

    private let state = Mutex((rings: [PortID: PacketRing](), connects: [PortID]()))
    private let failing = Mutex(Set<PortID>())
    /// The ports whose sources refuse.
    var fails: Set<PortID> {
        get { failing.withLock { $0 } }
        set { failing.withLock { $0 = newValue } }
    }

    func connect(_ port: PortID) throws -> PacketRing {
        state.withLock { state in
            state.connects.append(port)
            let ring = state.rings[port] ?? PacketRing(capacity: 1 << 12)
            state.rings[port] = ring
            return ring
        }
    }

    func linkStatus(_ port: PortID) -> LinkStatus? {
        let status: LinkStatus = fails.contains(port) ? .failed : .linked
        return state.withLock { $0.rings[port] == nil ? nil : status }
    }
    func disconnect(_ port: PortID) { state.withLock { $0.rings[port] = nil } }
    func disconnectAll() { state.withLock { $0.rings.removeAll() } }

    var connected: Set<PortID> { state.withLock { Set($0.rings.keys) } }
    var connects: [PortID] { state.withLock { $0.connects } }
    func ring(_ port: PortID) -> PacketRing? { state.withLock { $0.rings[port] } }
}

/// A model on a fake capture source, in a temporary directory, without CoreMIDI.
@MainActor
final class Rig {

    let capture = FakeCapture()
    let engine: MonitorEngine
    let store: SettingsStore
    private(set) var model: MonitorModel!
    /// What the system has; the model sees it with `sourcesChanged`.
    var sources: [MIDISourceInfo]
    private(set) var holdsBegun: [ProcessInfo.ActivityOptions] = []
    private(set) var holdsEnded = 0
    /// How many packets of each port are in its state.
    private let applied: AppliedPackets

    /// `select` is the selection that was saved by an earlier run. `settingsFile` is what the settings file
    /// has instead.
    init(
        sources: [MIDISourceInfo] = [source(portA, "A"), source(portB, "B")], select: Set<PortID> = [portA, portB],
        directory: URL? = nil, settingsFile: String? = nil, _ change: (inout AppSettings) -> Void = { _ in }
    ) {
        self.sources = sources
        let directory = directory ?? FileManager.default.temporaryDirectory
            .appending(path: "MidiWatchTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        // Long, so that only `saveSettings` writes.
        store = SettingsStore(directory: directory, delay: 3600)
        self.directory = directory
        let applied = AppliedPackets()
        self.applied = applied
        engine = MonitorEngine(capture: capture, onApplied: { port, _ in applied.add(port) })
        var saved = store.load()
        let first = saved
        saved.selectedPorts.formUnion(select)
        change(&saved)
        if saved != first {
            store.save(saved)
            store.flush()
        }
        if let settingsFile {
            try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try! Data(settingsFile.utf8).write(to: directory.appending(path: "settings.json"))
        }
        model = MonitorModel(
            engine: engine, sources: { [unowned self] in self.sources }, store: store,
            activity: MonitoringActivity(
                begin: { [unowned self] in
                    self.holdsBegun.append($0)
                    return NSObject()
                },
                end: { [unowned self] _ in self.holdsEnded += 1 }
            )
        )
    }

    let directory: URL

    isolated deinit { try? FileManager.default.removeItem(at: directory) }

    static func running(
        select: Set<PortID> = [portA, portB], _ change: (inout AppSettings) -> Void = { _ in }
    ) -> Rig {
        let rig = Rig(select: select, change)
        rig.model.start()
        return rig
    }

    func panel(_ port: PortID = portA) -> PanelModel? { model.panels.first { $0.id == port } }

    func section(_ section: SectionID, _ port: PortID = portA) -> SectionModel? {
        panel(port)?.sections.first { $0.id == section }
    }

    /// Delivers messages, waits until they are in the state, and refreshes the model.
    func send(_ words: UInt32..., to port: PortID = portA) async throws {
        try await deliver(words.map { ($0, mach_absolute_time()) }, to: port)
        model.refresh()
    }

    /// The same without the refresh, and with the messages' times.
    func deliver(_ messages: [(word: UInt32, time: UInt64)], to port: PortID = portA) async throws {
        guard let ring = capture.ring(port) else { throw RigError.notConnected }
        for (word, time) in messages {
            _ = ring.push(RawPacket(timestamp: time, wordCount: 1, words: (word, 0, 0, 0)))
        }
        let newest = seconds(messages.map(\.time).max() ?? 0)
        let deadline = ContinuousClock.now + .seconds(5)
        while (engine.summaries().first { $0.id == port }?.lastActivity ?? 0) < newest - 1e-8 {
            if ContinuousClock.now >= deadline { throw RigError.notApplied }
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    /// Delivers a message that may leave no trace in the state, and waits until the engine is done with it.
    func deliverSilently(_ word: UInt32, at time: UInt64, to port: PortID = portA) async throws {
        guard let ring = capture.ring(port) else { throw RigError.notConnected }
        let before = applied.count(port)
        _ = ring.push(RawPacket(timestamp: time, wordCount: 1, words: (word, 0, 0, 0)))
        let deadline = ContinuousClock.now + .seconds(5)
        while applied.count(port) == before {
            if ContinuousClock.now >= deadline { throw RigError.notApplied }
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    /// Fills the port's ring faster than the engine empties it, so that messages are lost.
    func overflow(_ port: PortID = portA) async throws {
        guard let ring = capture.ring(port) else { throw RigError.notConnected }
        let deadline = ContinuousClock.now + .seconds(5)
        while model.portStatus[port] == nil {
            if ContinuousClock.now >= deadline { throw RigError.notApplied }
            for _ in 0..<(1 << 14) {
                _ = ring.push(RawPacket(timestamp: mach_absolute_time(), wordCount: 1, words: (cc(1, 1), 0, 0, 0)))
            }
            try await Task.sleep(for: .milliseconds(5))
            model.refresh()
        }
    }

    /// One beat of clock at 120 BPM that ends now.
    func sendClock(to port: PortID = portA) async throws {
        let now = mach_absolute_time()
        try await deliver((0...24).map { (0x10F8_0000, now - hostTime(Double(24 - $0) / 48)) }, to: port)
        model.refresh()
    }
}

private final class AppliedPackets: Sendable {
    private let counts = Mutex<[PortID: Int]>([:])
    func add(_ port: PortID) { counts.withLock { $0[port, default: 0] += 1 } }
    func count(_ port: PortID) -> Int { counts.withLock { $0[port, default: 0] } }
}

enum RigError: Error { case notConnected, notApplied }

func source(_ id: PortID, _ name: String, device: String = "Device", online: Bool = true) -> MIDISourceInfo {
    MIDISourceInfo(id: id, portName: name, deviceName: device, isOnline: online)
}

func channel(_ number: UInt8) -> ChannelKey { ChannelKey(group: 0, channel: number) }
func noteOn(_ note: UInt32, channel: UInt32 = 0) -> UInt32 { 0x2090_0064 | channel << 16 | note << 8 }
func noteOff(_ note: UInt32, channel: UInt32 = 0) -> UInt32 { 0x2080_0000 | channel << 16 | note << 8 }
func cc(_ number: UInt32, _ value: UInt32, channel: UInt32 = 0) -> UInt32 {
    0x20B0_0000 | channel << 16 | number << 8 | value
}

private let hostUnit: Double = {
    var base = mach_timebase_info_data_t()
    mach_timebase_info(&base)
    return Double(base.numer) / Double(base.denom) / 1e9
}()

func seconds(_ hostTime: UInt64) -> Double { Double(hostTime) * hostUnit }
func hostTime(_ seconds: Double) -> UInt64 { UInt64(seconds / hostUnit) }
