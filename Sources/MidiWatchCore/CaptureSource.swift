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

/// Where the messages of the monitored ports come from.
public protocol CaptureSource: AnyObject, Sendable {

    /// Starts capturing `port` into the returned ring. The port stays connected until
    /// `disconnect`, also while its source is away. Connecting a connected port returns its ring.
    func connect(_ port: PortID) throws -> PacketRing

    /// When this returns, nothing is pushed into the port's ring any more; what it holds can still
    /// be drained. A port that is not connected is ignored.
    func disconnect(_ port: PortID)

    func disconnectAll()
}

/// CoreMIDI leaves the timestamp to the sender; 0 and times in the future become `now`.
public func clampTimestamp(_ t: UInt64, now: UInt64) -> UInt64 {
    t == 0 || t > now ? now : t
}
