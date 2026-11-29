import AppKit
import SwiftUI

/// A checkbox that can be mixed; SwiftUI's would set each of its sources by itself.
struct MixedCheckbox: NSViewRepresentable {

    let title: String
    let state: CheckState
    let action: @MainActor () -> Void

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(checkboxWithTitle: title, target: context.coordinator, action: #selector(Coordinator.clicked))
        button.allowsMixedState = true
        button.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        button.lineBreakMode = .byTruncatingTail
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.action = action
        context.coordinator.state = state
        button.title = title
        button.state = state.controlState
    }

    func makeCoordinator() -> Coordinator { Coordinator(state: state, action: action) }

    @MainActor
    final class Coordinator: NSObject {
        var state: CheckState
        var action: @MainActor () -> Void

        init(state: CheckState, action: @escaping @MainActor () -> Void) {
            self.state = state
            self.action = action
        }

        @objc func clicked(_ button: NSButton) {
            // The button has gone to its next state by itself; what it shows comes from the model.
            button.state = state.controlState
            action()
        }
    }
}

private extension CheckState {
    var controlState: NSControl.StateValue {
        switch self {
        case .off: .off
        case .mixed: .mixed
        case .on: .on
        }
    }
}
