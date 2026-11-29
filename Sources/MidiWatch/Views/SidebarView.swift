import MidiWatchCore
import SwiftUI

/// The port list: all sources, by device.
struct SidebarView: View {

    @Environment(MonitorModel.self) private var model
    @State private var collapsed: Set<String> = []

    var body: some View {
        List {
            Section("Ports") {
                ForEach(model.portGroups) { group in
                    DisclosureGroup(isExpanded: isExpanded(group)) {
                        ForEach(group.ports) { port in
                            PortRowView(port: port)
                        }
                    } label: {
                        MixedCheckbox(
                            title: group.deviceName, state: group.checkState(selected: model.settings.selectedPorts)
                        ) {
                            model.toggle(group)
                        }
                        .help("Select all ports of \(group.deviceName), or none")
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if model.portGroups.isEmpty {
                ContentUnavailableView(
                    "No MIDI Sources", systemImage: "pianokeys",
                    description: Text("Connect a device, or start an app that sends MIDI.")
                )
            }
        }
    }

    private func isExpanded(_ group: PortGroup) -> Binding<Bool> {
        Binding {
            !collapsed.contains(group.id)
        } set: {
            if $0 {
                collapsed.remove(group.id)
            } else {
                model.commitRename(in: group)
                collapsed.insert(group.id)
            }
        }
    }
}

private struct PortRowView: View {

    @Environment(MonitorModel.self) private var model
    let port: PortRow

    var body: some View {
        HStack(spacing: 6) {
            Toggle("Monitor \(port.name)", isOn: isSelected)
                .toggleStyle(.checkbox)
                .labelsHidden()
            if model.renaming?.port == port.id {
                NameField(port: port.id)
            } else {
                Text(port.name)
                    .lineLimit(1)
                    .foregroundStyle(port.isOnline ? .primary : .secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                    .onTapGesture(count: 2) { model.beginRename(port.id) }
                    .help(help)
            }
            PortStatusView(port: port.id)
            PortLamp(port: port.id)
            FilterButton(portName: port.name, enabledKinds: enabledKinds)
        }
        .opacity(port.isOnline ? 1 : 0.5)
        .contextMenu {
            Button("Rename…") { model.beginRename(port.id) }
            Button("Use Original Name") { model.rename(port.id, to: "") }
                .disabled(port.name == port.portName)
        }
    }

    private var help: String {
        let original = port.name == port.portName ? nil : port.portName
        return [original, port.isOnline ? nil : "Offline", "Double-click to rename"].compactMap(\.self).joined(separator: "\n")
    }

    private var isSelected: Binding<Bool> {
        Binding {
            model.settings.selectedPorts.contains(port.id)
        } set: {
            model.setSelected([port.id], $0)
        }
    }

    private var enabledKinds: Binding<Set<MessageKind>> {
        Binding {
            model.settings[port.id].enabledKinds
        } set: {
            model.settings[port.id].enabledKinds = $0
        }
    }
}

/// A view of its own, so that only it is updated when the lamps change.
private struct PortLamp: View {

    @Environment(MonitorModel.self) private var model
    let port: PortID

    var body: some View {
        LampView(isLit: model.activePorts.contains(port))
    }
}

private struct PortStatusView: View {

    @Environment(MonitorModel.self) private var model
    let port: PortID

    var body: some View {
        if let status = model.portStatus[port] {
            if status.lost > 0 {
                Text("\(status.lost) lost")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.orange)
                    .fixedSize()
                    .help("Messages lost since the last reset, because they came faster than they could be taken in")
            }
            if status.linkFailed {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                    .help("The port could not be connected, so its messages do not arrive. MidiWatch keeps trying.")
                    .accessibilityLabel("Not connected")
            }
        }
    }
}

/// Edits the name of a port: Return and leaving the field take it, as does its going away; Escape does not.
private struct NameField: View {

    @Environment(MonitorModel.self) private var model
    let port: PortID
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("Name", text: text)
            .labelsHidden()
            .focused($isFocused)
            .onAppear { isFocused = true }
            .onDisappear { model.commitRename(port) }
            .onSubmit { model.commitRename(port) }
            .onExitCommand { model.cancelRename() }
            .onChange(of: isFocused) { wasFocused, isFocused in
                if wasFocused, !isFocused { model.commitRename(port) }
            }
    }

    private var text: Binding<String> {
        Binding {
            model.renaming?.text ?? ""
        } set: {
            // The field may still report its text when the rename is over.
            if model.renaming?.port == port { model.renaming?.text = $0 }
        }
    }
}
