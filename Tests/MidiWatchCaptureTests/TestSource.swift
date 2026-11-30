import CoreMIDI
import Foundation
import MidiWatchCore
@testable import MidiWatchCapture

/// A virtual source created by a test. It is private (hidden from other applications and from
/// source lists) unless told otherwise, so what it sends reaches only the test that connects to
/// its ID, and never an application that could pass it on to hardware.
final class TestSource: @unchecked Sendable {

    /// One client for the test process: CoreMIDI discourages disposing of clients.
    private static let client: MIDIClientRef = {
        MIDINotifications.startThread()
        var client = MIDIClientRef()
        let status = MIDIClientCreateWithBlock("MidiWatch tests" as CFString, &client, nil)
        precondition(status == noErr, "no MIDI client: \(status)")
        return client
    }()

    let name: String
    let id: PortID
    private let protocolID: MIDIProtocolID
    private let endpoint: MIDIEndpointRef
    private var isDisposed = false

    /// `id` gives the source an earlier source's unique ID, as an application that comes back does.
    init(_ protocolID: MIDIProtocolID, isPrivate: Bool = true, id: PortID? = nil) {
        name = "MidiWatch test \(UUID().uuidString)"
        self.protocolID = protocolID
        var endpoint = MIDIEndpointRef()
        let status = MIDISourceCreateWithProtocol(Self.client, name as CFString, protocolID, &endpoint)
        precondition(status == noErr, "no virtual source: \(status)")
        if isPrivate {
            let hidden = MIDIObjectSetIntegerProperty(endpoint, kMIDIPropertyPrivate, 1)
            precondition(hidden == noErr, "virtual source cannot be hidden: \(hidden)")
        }
        if let id {
            let renamed = MIDIObjectSetIntegerProperty(endpoint, kMIDIPropertyUniqueID, id.rawValue)
            precondition(renamed == noErr, "unique ID not taken: \(renamed)")
        }
        var uniqueID: Int32 = 0
        MIDIObjectGetIntegerProperty(endpoint, kMIDIPropertyUniqueID, &uniqueID)
        self.id = PortID(rawValue: uniqueID)
        self.endpoint = endpoint
    }

    var isMIDI2: Bool { protocolID == ._2_0 }

    deinit { dispose() }

    func dispose() {
        guard !isDisposed else { return }
        isDisposed = true
        MIDIEndpointDispose(endpoint)
    }

    /// Sends one event list; each element of `packets` is added as one event (one or more UMPs).
    func send(_ packets: [[UInt32]], timestamp: UInt64 = mach_absolute_time(), as listProtocol: MIDIProtocolID? = nil) {
        let size = 65_536
        let memory = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { memory.deallocate() }
        let list = memory.assumingMemoryBound(to: MIDIEventList.self)
        var current = MIDIEventListInit(list, listProtocol ?? protocolID)
        for words in packets {
            // Imported as non-optional although it returns null when the list is full;
            // the tests stay far below that.
            current = MIDIEventListAdd(list, size, current, timestamp, words.count, words)
        }
        let status = MIDIReceivedEventList(endpoint, list)
        precondition(status == noErr, "event list not sent: \(status)")
    }

    /// Sends MIDI 1.0 bytes as one packet, as a driver of an older kind does it; CoreMIDI converts them.
    func send(bytes: [UInt8]) {
        var list = MIDIPacketList()
        let packet = MIDIPacketListInit(&list)
        _ = MIDIPacketListAdd(&list, MemoryLayout<MIDIPacketList>.size, packet, mach_absolute_time(), bytes.count, bytes)
        let status = MIDIReceived(endpoint, &list)
        precondition(status == noErr, "bytes not sent: \(status)")
    }

    /// Sends one message as an event list of its own, as cheaply as a driver does it.
    func send(message words: (UInt32, UInt32), count: Int) {
        var list = MIDIEventList()
        let packet = MIDIEventListInit(&list, protocolID)
        withUnsafeBytes(of: words) {
            _ = MIDIEventListAdd(
                &list, MemoryLayout<MIDIEventList>.size, packet, mach_absolute_time(),
                count, $0.bindMemory(to: UInt32.self).baseAddress!
            )
        }
        let status = MIDIReceivedEventList(endpoint, &list)
        precondition(status == noErr, "event list not sent: \(status)")
    }

    func setProtocol(_ value: MIDIProtocolID) {
        let status = MIDIObjectSetIntegerProperty(endpoint, kMIDIPropertyProtocolID, value.rawValue)
        precondition(status == noErr, "protocol not set: \(status)")
    }

    /// What a driver does with the endpoints of a device that is unplugged: they stay, and are offline.
    func setOffline(_ isOffline: Bool) {
        let status = MIDIObjectSetIntegerProperty(endpoint, kMIDIPropertyOffline, isOffline ? 1 : 0)
        precondition(status == noErr, "not set offline: \(status)")
    }
}
