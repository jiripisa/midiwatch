import MidiWatchCore
import SwiftUI

/// An sRGB colour from the hex table of the theme.
struct ThemeColor: Equatable, Sendable {
    let hex: UInt32
    /// For Metal: linear, opaque. An sRGB target shows it as the hex value.
    let linear: SIMD4<Float>

    init(_ hex: UInt32) {
        self.hex = hex
        linear = SIMD4(Self.linear(hex >> 16), Self.linear(hex >> 8), Self.linear(hex), 1)
    }

    var color: Color {
        Color(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    /// The sRGB transfer function.
    private static func linear(_ byte: UInt32) -> Float {
        let value = Float(byte & 0xFF) / 255
        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
}

/// The colours of "Night Signal", see docs/design/README.md.
enum Theme {
    static let background = ThemeColor(0x10151B)
    static let panel = ThemeColor(0x1A222C)
    /// The line around a panel.
    static let panelEdge = ThemeColor(0x2E3A47)
    static let accent = ThemeColor(0x5DDBBD)
    /// A lamp that is not lit.
    static let lampOff = ThemeColor(0x3A4754)

    /// Of the channels 1 to 16.
    static let channels = [
        0x5DDBBD, 0xF2B85D, 0x69B8FF, 0xF27D97, 0xA6D96A, 0xDF98E8, 0x67D9E8, 0xEE936B,
        0x91A6FF, 0xB7A0FF, 0xD6D36C, 0x82C5A2, 0xEA92C0, 0xB3C4D8, 0xC9A078, 0xF0D7AE,
    ].map(ThemeColor.init)

    static let whiteKey = ThemeColor(0xF4EFE3)
    static let blackKey = ThemeColor(0x14181D)
    /// Lines of the beat grid, drawn at the opacity of their strength.
    static let gridLine = ThemeColor(0x8FA3B8)

    /// The light left of a muted or offline section.
    static let dimmed = 0.3
    /// The same for what SwiftUI draws; about as dark to the eye.
    static let dimmedOpacity = 0.45

    /// A channel has the same colour in every group.
    static func channel(_ key: ChannelKey) -> ThemeColor {
        channels[Int(key.channel & 0x0F)]
    }
}
