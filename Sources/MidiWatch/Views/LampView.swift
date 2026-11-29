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
            .accessibilityValue(isLit ? "Receiving" : "Quiet")
    }
}
