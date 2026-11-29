import SwiftUI

/// A button with only an icon, for the headers of panels and sections.
struct IconButton: View {

    /// For accessibility.
    let title: String
    let systemImage: String
    let help: String
    /// Of a switch, whether it is on; nil for a plain button.
    var isOn: Bool?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .foregroundStyle(isOn == true ? AnyShapeStyle(Theme.accent.color) : AnyShapeStyle(.secondary))
                .frame(minWidth: 20, minHeight: 20)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(title)
        .accessibilityValue(isOn.map { $0 ? "On" : "Off" } ?? "")
    }
}

/// Edits a name: Return and leaving the field take it, as does its going away; Escape does not.
struct RenameField: View {

    let title: String
    @Binding var text: String
    let commit: () -> Void
    let cancel: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(title, text: $text)
            .labelsHidden()
            .accessibilityLabel(title)
            .focused($isFocused)
            .onAppear {
                // It cannot take the focus before it is in the window.
                DispatchQueue.main.async { isFocused = true }
            }
            .onDisappear(perform: commit)
            .onSubmit(commit)
            .onExitCommand(perform: cancel)
            .onChange(of: isFocused) { wasFocused, isFocused in
                if wasFocused, !isFocused { commit() }
            }
    }
}
