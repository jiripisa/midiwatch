import MidiWatchCore
import SwiftUI

/// Pitch bend, channel pressure and program of a section's channels.
struct IndicatorsView: View {

    let panel: PanelModel
    let section: SectionModel

    var body: some View {
        if !section.indicators.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(section.indicators, id: \.channel) { indicators in
                    ChannelIndicatorsView(
                        indicators: indicators, showsChannel: section.id == .all, showsGroup: panel.showsGroups
                    )
                    .equatable()
                }
            }
            .padding(.horizontal, 10)
        }
    }
}

private struct ChannelIndicatorsView: View, Equatable {

    let indicators: ChannelIndicators
    let showsChannel: Bool
    let showsGroup: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if showsChannel {
                Text(Formatting.channelShort(indicators.channel, showsGroup: showsGroup))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color)
                    // Each indicator says it.
                    .accessibilityHidden(true)
            }
            if let bend = indicators.pitchBend {
                row("Pitch bend", Formatting.pitchBend(bend)) {
                    PitchBendBar(fraction: Formatting.pitchBendFraction(bend), color: color)
                }
            }
            if let pressure = indicators.pressure {
                row("Pressure", Formatting.value(pressure)) {
                    LevelBar(fraction: pressure.normalized, color: color)
                }
            }
            if let program = indicators.program {
                row("Program", Formatting.program(program)) { Spacer(minLength: 0) }
            }
        }
    }

    private var color: Color { Theme.channel(indicators.channel).color }

    private func row(_ title: String, _ value: String, @ViewBuilder _ bar: () -> some View) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .frame(width: 84, alignment: .leading)
            Color.clear.frame(height: 10)
                .overlay { bar() }
            // Its place is wide enough for all values, see `stablePlace`.
            Text("0")
                .font(.body.weight(.semibold))
                .hidden()
                .frame(width: 96)
                .overlay(alignment: .trailing) {
                    Text(value)
                        .font(.body.weight(.semibold))
                        .monospacedDigit()
                        .fixedSize()
                }
        }
        .accessibilityElement()
        .accessibilityLabel(
            showsChannel ? "\(title), \(Formatting.section(.channel(indicators.channel), showsGroup: showsGroup))" : title
        )
        .accessibilityValue(value)
    }
}

/// From the centre to the value, -1...1.
private struct PitchBendBar: View {

    let fraction: Double
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            let half = geometry.size.width / 2
            let length = half * min(abs(fraction), 1)
            Capsule().fill(Theme.lampOff.color)
            Rectangle()
                .fill(color)
                .frame(width: length)
                .offset(x: fraction < 0 ? half - length : half)
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipShape(.capsule)
            Rectangle()
                .fill(.white)
                .frame(width: 2)
                .offset(x: half - 1)
        }
    }
}

/// 0...1.
private struct LevelBar: View {

    let fraction: Double
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            Capsule().fill(Theme.lampOff.color)
            Rectangle()
                .fill(color)
                .frame(width: geometry.size.width * min(max(fraction, 0), 1))
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipShape(.capsule)
        }
    }
}
