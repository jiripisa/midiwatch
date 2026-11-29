import MidiWatchCore
import SwiftUI

extension MessageKind {
    var title: String {
        switch self {
        case .notes: "Notes"
        case .controllers: "CC / NRPN"
        case .pitchBend: "Pitch bend"
        case .aftertouch: "Aftertouch"
        case .program: "Program change"
        case .clock: "Clock"
        case .transport: "Transport"
        case .sysEx: "SysEx"
        case .other: "Other"
        }
    }
}

/// Opens the filter of a port. Used in the port list and in the header of a panel.
struct FilterButton: View {

    /// For accessibility.
    let portName: String
    @Binding var enabledKinds: Set<MessageKind>
    @State private var isOpen = false

    var body: some View {
        Button {
            isOpen = true
        } label: {
            Image(systemName: isFiltering ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                .foregroundStyle(isFiltering ? AnyShapeStyle(Theme.accent.color) : AnyShapeStyle(.secondary))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(isFiltering ? "Some message types are not shown" : "Choose the message types to show")
        .accessibilityLabel("Filter of \(portName)")
        .accessibilityValue(isFiltering ? "Some message types are not shown" : "All message types are shown")
        .popover(isPresented: $isOpen, arrowEdge: .trailing) {
            FilterPopover(enabledKinds: $enabledKinds)
        }
    }

    private var isFiltering: Bool { enabledKinds.count < MessageKind.allCases.count }
}

/// The message types a port shows. What is off is captured nevertheless.
struct FilterPopover: View {

    @Binding var enabledKinds: Set<MessageKind>

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Show")
                .font(.headline)
            ForEach(MessageKind.allCases, id: \.self) { kind in
                Toggle(kind.title, isOn: isEnabled(kind))
            }
            HStack {
                Button("All") { enabledKinds = Set(MessageKind.allCases) }
                    .disabled(enabledKinds.count == MessageKind.allCases.count)
                Button("None") { enabledKinds = [] }
                    .disabled(enabledKinds.isEmpty)
            }
            .controlSize(.small)
            .padding(.top, 4)
        }
        .toggleStyle(.checkbox)
        .padding()
    }

    private func isEnabled(_ kind: MessageKind) -> Binding<Bool> {
        Binding {
            enabledKinds.contains(kind)
        } set: {
            if $0 { enabledKinds.insert(kind) } else { enabledKinds.remove(kind) }
        }
    }
}
