/// A MIDI source as the port list shows it.
public struct MIDISourceInfo: Identifiable, Hashable, Sendable {
    public let id: PortID
    public let portName: String
    public let deviceName: String
    public let isOnline: Bool

    public init(id: PortID, portName: String, deviceName: String, isOnline: Bool) {
        self.id = id
        self.portName = portName
        self.deviceName = deviceName
        self.isOnline = isOnline
    }
}

/// Why a port could not be connected.
public enum CaptureError: Error, Equatable {
    /// MIDI could not be set up; the value is CoreMIDI's status.
    case unavailable(Int32)
    /// The source is away.
    case sourceNotFound(PortID)
}

/// How a connected port stands with its source.
public enum LinkStatus: Sendable {
    /// What the source sends arrives in the ring.
    case linked
    /// The source is away or offline; it is linked again when it comes back.
    case waiting
    /// The source is there but could not be linked, so nothing arrives. `connect` tries again.
    case failed
}

/// Where the messages of the monitored ports come from.
public protocol CaptureSource: AnyObject, Sendable {

    /// Starts capturing `port` into the returned ring. The port stays connected until
    /// `disconnect`, also while its source is away or refuses.
    ///
    /// Connecting a connected port returns its ring, whatever its link is like, after making the
    /// link match the source as it is now, if it can; a link that does so already stays untouched.
    /// Only a port that is not connected yet throws, and then it stays unconnected:
    /// `CaptureError.sourceNotFound` says that its source is away.
    ///
    /// Before the first message of any link but the first one of the ring, the ring holds a
    /// boundary: what the source sent in between, such as a note off, did not arrive.
    func connect(_ port: PortID) throws -> PacketRing

    /// Nil for a port that is not connected.
    func linkStatus(_ port: PortID) -> LinkStatus?

    /// When this returns, nothing is pushed into the port's ring any more; what it holds can still
    /// be drained. A port that is not connected is ignored.
    func disconnect(_ port: PortID)

    func disconnectAll()
}

/// CoreMIDI leaves the timestamp to the sender; 0 and times in the future become `now`.
public func clampTimestamp(_ t: UInt64, now: UInt64) -> UInt64 {
    t == 0 || t > now ? now : t
}
