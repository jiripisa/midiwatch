import AppKit
import MidiWatchCore
import SwiftUI
import Testing
@testable import MidiWatch

@Suite("Theme")
struct ThemeTests {

    @Test("the colours of the README")
    func table() {
        #expect(Theme.background.hex == 0x10151B)
        #expect(Theme.panel.hex == 0x1A222C)
        #expect(Theme.accent.hex == 0x5DDBBD)
        #expect(Theme.channels.map(\.hex) == [
            0x5DDBBD, 0xF2B85D, 0x69B8FF, 0xF27D97, 0xA6D96A, 0xDF98E8, 0x67D9E8, 0xEE936B,
            0x91A6FF, 0xB7A0FF, 0xD6D36C, 0x82C5A2, 0xEA92C0, 0xB3C4D8, 0xC9A078, 0xF0D7AE,
        ])
    }

    @Test("a channel has the colour of its number in every group")
    func channel() {
        for group: UInt8 in [0, 7, 15] {
            for channel: UInt8 in 0..<16 {
                #expect(Theme.channel(ChannelKey(group: group, channel: channel)) == Theme.channels[Int(channel)])
            }
        }
    }

    @Test("the SwiftUI colour is the hex value in sRGB")
    func swiftUI() throws {
        let color = try #require(NSColor(Theme.channels[1].color).usingColorSpace(.sRGB))
        #expect(abs(color.redComponent - 0xF2 / 255.0) < 0.001)
        #expect(abs(color.greenComponent - 0xB8 / 255.0) < 0.001)
        #expect(abs(color.blueComponent - 0x5D / 255.0) < 0.001)
        #expect(color.alphaComponent == 1)
    }

    @Test("the Metal colour is linear: white, black, and middle grey")
    func linear() {
        #expect(ThemeColor(0xFFFFFF).linear == SIMD4(1, 1, 1, 1))
        #expect(ThemeColor(0x000000).linear == SIMD4(0, 0, 0, 1))
        #expect(abs(ThemeColor(0x808080).linear.x - 0.21586) < 0.0001)
        #expect(abs(ThemeColor(0x0A0000).linear.x - 10 / 255 / 12.92) < 0.0001)
    }
}
