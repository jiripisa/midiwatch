import CoreMIDI
import MidiWatchCore

public enum MIDISources {

    /// All sources in the system, virtual ones included, in CoreMIDI's order.
    public static func all() -> [MIDISourceInfo] {
        MIDINotifications.startThread()
        return (0..<MIDIGetNumberOfSources()).compactMap { info(of: MIDIGetSource($0)) }
    }

    /// Nil when the source has gone meanwhile.
    private static func info(of endpoint: MIDIEndpointRef) -> MIDISourceInfo? {
        guard let id = endpoint.integer(kMIDIPropertyUniqueID) else { return nil }
        let portName = endpoint.string(kMIDIPropertyName)
        let deviceName = device(of: endpoint)?.string(kMIDIPropertyName)
            ?? portName
            ?? endpoint.string(kMIDIPropertyManufacturer)
        return MIDISourceInfo(
            id: PortID(rawValue: id),
            portName: portName ?? deviceName ?? "MIDI source",
            deviceName: deviceName ?? "MIDI source",
            isOnline: endpoint.integer(kMIDIPropertyOffline) != 1
        )
    }

    /// Nil for virtual sources, which belong to no device.
    private static func device(of endpoint: MIDIEndpointRef) -> MIDIDeviceRef? {
        var entity = MIDIEntityRef()
        var device = MIDIDeviceRef()
        guard MIDIEndpointGetEntity(endpoint, &entity) == noErr,
              MIDIEntityGetDevice(entity, &device) == noErr else { return nil }
        return device
    }

    static func endpoint(_ port: PortID) -> MIDIEndpointRef? {
        var object = MIDIObjectRef()
        var type = MIDIObjectType.other
        guard MIDIObjectFindByUniqueID(port.rawValue, &object, &type) == noErr, type == .source else { return nil }
        return object
    }

    /// The protocol the source speaks; CoreMIDI converts what is read in the other one.
    static func nativeProtocol(of endpoint: MIDIEndpointRef) -> MIDIProtocolID {
        endpoint.integer(kMIDIPropertyProtocolID).flatMap(MIDIProtocolID.init(rawValue:)) == ._2_0 ? ._2_0 : ._1_0
    }
}

private extension MIDIObjectRef {

    func integer(_ property: CFString) -> Int32? {
        var value: Int32 = 0
        return MIDIObjectGetIntegerProperty(self, property, &value) == noErr ? value : nil
    }

    /// Nil also for an empty string.
    func string(_ property: CFString) -> String? {
        var value: Unmanaged<CFString>?
        guard MIDIObjectGetStringProperty(self, property, &value) == noErr, let value else { return nil }
        let string = value.takeRetainedValue() as String
        return string.isEmpty ? nil : string
    }
}
