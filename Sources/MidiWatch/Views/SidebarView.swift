import MidiWatchCore
import SwiftUI

/// The port list: all sources, by device.
struct SidebarView: View {

    @Environment(MonitorModel.self) private var model
    @State private var collapsed: Set<String> = []
    @State private var renaming: PortID?

    var body: some View {
        List {
            Section("Ports") {
                ForEach(model.portGroups) { group in
                    DisclosureGroup(isExpanded: isExpanded(group)) {
                        ForEach(group.ports) { port in
                            PortRowView(port: port, renaming: $renaming)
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
            if $0 { collapsed.remove(group.id) } else { collapsed.insert(group.id) }
        }
    }
}

private struct PortRowView: View {

    @Environment(MonitorModel.self) private var model
    let port: PortRow
    /// The port whose name is edited.
    @Binding var renaming: PortID?

    var body: some View {
        HStack(spacing: 6) {
            Toggle("Monitor \(port.name)", isOn: isSelected)
                .toggleStyle(.checkbox)
                .labelsHidden()
            if renaming == port.id {
                NameField(name: port.name) { name in
                    renaming = nil
                    if let name { model.rename(port.id, to: name) }
                }
            } else {
                Text(port.name)
                    .lineLimit(1)
                    .foregroundStyle(port.isOnline ? .primary : .secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                    .onTapGesture(count: 2) { renaming = port.id }
                    .help(help)
            }
            PortStatusView(port: port.id)
            PortLamp(port: port.id)
            FilterButton(portName: port.name, enabledKinds: enabledKinds)
        }
        .opacity(port.isOnline ? 1 : 0.5)
        .contextMenu {
            Button("Rename…") { renaming = port.id }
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

/// Edits a name: Return and leaving the field take it, Escape does not (nil).
private struct NameField: View {

    let onEnd: (String?) -> Void
    @State private var text: String
    @State private var hasEnded = false
    @FocusState private var isFocused: Bool

    init(name: String, onEnd: @escaping (String?) -> Void) {
        self.onEnd = onEnd
        _text = State(initialValue: name)
    }

    var body: some View {
        TextField("Name", text: $text)
            .labelsHidden()
            .focused($isFocused)
            .onAppear { isFocused = true }
            .onSubmit { end(text) }
            .onExitCommand { end(nil) }
            .onChange(of: isFocused) { wasFocused, isFocused in
                if wasFocused, !isFocused { end(text) }
            }
    }

    private func end(_ name: String?) {
        guard !hasEnded else { return }
        hasEnded = true
        onEnd(name)
    }
}
