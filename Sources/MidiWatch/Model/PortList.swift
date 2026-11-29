import Foundation
import MidiWatchCore

/// A port in the port list.
struct PortRow: Identifiable, Equatable {
    let id: PortID
    /// The user's name, or the source's.
    let name: String
    /// The source's name.
    let portName: String
    /// False also for a selected port whose source is away.
    let isOnline: Bool
}

/// What the port list warns of.
struct PortStatus: Equatable {
    /// The source is there but could not be connected.
    let linkFailed: Bool
    /// Messages lost since the last reset.
    let lost: Int
}

/// Of a checkbox that stands for several others.
enum CheckState {
    case off, mixed, on
}

/// The ports of a device.
struct PortGroup: Identifiable, Equatable {
    let deviceName: String
    let ports: [PortRow]
    var id: String { deviceName }

    /// Of the device's checkbox.
    func checkState(selected: Set<PortID>) -> CheckState {
        let count = ports.filter { selected.contains($0.id) }.count
        return count == 0 ? .off : count == ports.count ? .on : .mixed
    }

    /// The sources by device, and the selected ports that are away, so that they can be deselected.
    static func groups(of sources: [MIDISourceInfo], settings: AppSettings) -> [PortGroup] {
        let present = Set(sources.map(\.id))
        let away = settings.selectedPorts.subtracting(present).map { id in
            let saved = settings.ports[id]
            let name = saved?.portName ?? "MIDI source"
            return MIDISourceInfo(id: id, portName: name, deviceName: saved?.deviceName ?? name, isOnline: false)
        }
        return Dictionary(grouping: sources + away, by: \.deviceName)
            .map { deviceName, sources in
                let rows = sources.map {
                    PortRow(id: $0.id, name: settings.name(of: $0.id), portName: $0.portName, isOnline: $0.isOnline)
                }
                return PortGroup(deviceName: deviceName, ports: rows.sorted {
                    ordered($0.portName, $1.portName) ?? ($0.id.rawValue < $1.id.rawValue)
                })
            }
            .sorted { ordered($0.deviceName, $1.deviceName) ?? ($0.deviceName < $1.deviceName) }
    }

    /// As the Finder does it, "2" before "10"; nil when they are the same.
    private static func ordered(_ a: String, _ b: String) -> Bool? {
        switch a.localizedStandardCompare(b) {
        case .orderedAscending: true
        case .orderedDescending: false
        case .orderedSame: nil
        }
    }
}

extension AppSettings {
    /// The user's name for a port, or the one its source has, or had when it was last there.
    func name(of port: PortID) -> String {
        if let name = self[port].displayName, !name.isEmpty { return name }
        return ports[port]?.portName ?? "MIDI source"
    }
}
