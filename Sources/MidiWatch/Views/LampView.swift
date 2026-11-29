import SwiftUI

/// An activity lamp.
struct LampView: View {

    let isLit: Bool
    var size = 9.0

    var body: some View {
        Circle()
            .fill(isLit ? Theme.accent.color : Theme.lampOff.color)
            .frame(width: size, height: size)
            .shadow(color: isLit ? Theme.accent.color.opacity(0.8) : .clear, radius: size / 2)
            .accessibilityElement()
            .accessibilityLabel("Activity")
            .accessibilityValue(Self.value(isLit: isLit))
    }

    /// What it shows, in words.
    static func value(isLit: Bool) -> String { isLit ? "Receiving" : "Quiet" }
}

extension PanelModel {
    /// What the lamp and the dimming show, in words.
    var lampValue: String { isOnline ? LampView.value(isLit: isActive) : "Offline" }
}
