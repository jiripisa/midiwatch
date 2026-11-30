import Foundation
import MidiWatchCore
import SwiftUI
import Testing
@testable import MidiWatch

/// Panels in their states, to look at without a screen.
@Suite("Panel pictures", .serialized, .enabled(if: Pictures.directory != nil))
@MainActor
struct PanelPictures {

    private let width = 560.0

    private func picture(_ rig: Rig, _ name: String, _ port: PortID = portA, width: Double? = nil) throws {
        let panel = try #require(rig.panel(port))
        let view = PanelContainer { PanelView(panel: panel) }
            .padding(12)
            .background(Theme.background.color)
        try Pictures.write(view, rig, "panel-\(name)", width: width ?? self.width)
    }

    private func rig(_ change: (inout AppSettings) -> Void = { _ in }) -> Rig {
        let rig = Rig(sources: [source(portA, "Hapax"), source(portB, "TEO-5")]) { settings in
            settings[portA][.all].rollOpen = true
            change(&settings)
        }
        rig.model.start()
        return rig
    }

    /// Notes of the last seconds on three channels, some of them sounding, and a beat of clock and Start.
    private func play(_ rig: Rig) async throws {
        let now = mach_absolute_time()
        func at(_ ago: Double) -> UInt64 { now - hostTime(ago) }
        var messages: [(word: UInt32, time: UInt64)] = [(0x10FA_0000, at(6.1))]
        for tick in 0...288 { messages.append((0x10F8_0000, at(6 - Double(tick) / 48))) }
        for (index, note) in ([48, 52, 55, 60, 64, 67, 72] as [UInt32]).enumerated() {
            let channel = [UInt32(0), 1, 9][index % 3]
            let start = 6 - 0.8 * Double(index)
            messages.append((noteOn(note, channel: channel), at(start)))
            messages.append((noteOff(note, channel: channel), at(start - 0.6)))
        }
        messages += [
            (noteOn(60), at(1)), (noteOn(60, channel: 1), at(0.8)), (noteOn(66, channel: 9), at(0.5)), (noteOn(52), at(0.3)),
        ]
        try await rig.deliver(messages.sorted { $0.time < $1.time })
        rig.model.refresh()
    }

    private func turn(_ rig: Rig, to port: PortID = portA) async throws {
        try await rig.send(
            cc(1, 24), cc(71, 52), cc(99, 0), cc(98, 123), cc(6, 3), cc(38, 72), cc(74, 60), 0x20E0_0048, 0x20D0_4000, 0x20C0_0400,
            cc(74, 88), to: port
        )
    }

    @Test("pictures")
    func pictures() async throws {
        let notes = rig()
        try await play(notes)
        try await turn(notes)
        try picture(notes, "rising")
        try picture(notes, "narrow", width: 444)
        notes.model.settings[portA][.all].view = .leftToRight
        notes.model.settings[portA][.all].range = .full88
        notes.model.settings[portA][.channel(channel(0))].isHidden = true
        notes.model.settings[portA][.channel(channel(1))].isHidden = true
        notes.model.settings[portA][.channel(channel(9))].isMuted = true
        notes.model.settings[portA][.channel(channel(9))].rollOpen = true
        try picture(notes, "left-to-right")
        notes.model.settings[portA][.channel(channel(9))].window = 32
        notes.model.settings[portA][.channel(channel(9))].view = .leftToRight
        notes.model.settings[portA].displayName = "Hapax on the left of the desk, USB"
        _ = notes.capture.ring(portA)?.push(RawPacket(timestamp: mach_absolute_time(), wordCount: 1, words: (noteOn(40, channel: 9) | 1 << 24, 0, 0, 0)))
        try await notes.send(noteOff(40, channel: 9) | 1 << 24)
        try picture(notes, "narrow-long-names", width: 444)
        notes.model.settings[portA].isMuted = true
        try picture(notes, "muted")
        notes.model.settings[portA].isMuted = false
        notes.model.settings[portA].enabledKinds = [.controllers, .clock]
        try picture(notes, "filtered")
        notes.model.settings[portA].enabledKinds = Set(MessageKind.allCases)
        notes.model.settings[portA][.channel(channel(9))].rollOpen = false
        notes.sources = [source(portB, "TEO-5")]
        notes.model.sourcesChanged()
        try picture(notes, "offline")

        let stopped = rig()
        try await play(stopped)
        try await stopped.send(0x10FC_0000)
        stopped.model.stop()
        stopped.model.settings[portA][.all].window = 2
        let section = try #require(stopped.section(.all))
        section.scroll(to: 2.5)
        try picture(stopped, "scrolled-back")
    }

    /// The keys in their ranges, sizes and views, lit at several velocities and on two channels.
    @Test("keyboards", arguments: [450.0, 900])
    func keyboards(panelWidth: Double) async throws {
        let rig = rig()
        try await play(rig)
        for (note, velocity, channel) in [(53, 20, 0), (54, 127, 0), (55, 70, 0), (57, 127, 1), (58, 50, 1), (60, 30, 1), (61, 100, 0), (61, 100, 1), (64, 127, 0)] as [(UInt32, UInt32, UInt32)] {
            try await rig.send(0x2090_0000 | channel << 16 | note << 8 | velocity)
        }
        for number in [0, 1, 9] as [UInt8] { rig.model.settings[portA][.channel(channel(number))].isHidden = true }
        for range in KeyRange.allCases {
            rig.model.settings[portA][.all].range = range
            for view in RollOrientation.allCases {
                rig.model.settings[portA][.all].view = view
                rig.model.settings[portA][.all].rollOpen = true
                try picture(rig, "keys-\(Int(panelWidth))-\(view)-\(range)", width: panelWidth + 24)
            }
            rig.model.settings[portA][.all].rollOpen = false
            try picture(rig, "keys-\(Int(panelWidth))-closed-\(range)", width: panelWidth + 24)
        }
    }

    /// 33 notes of three channels within 4 s, in chords of neighbouring semitones; some notes touch, the last ones sound.
    @Test("dense")
    func dense() async throws {
        for range in [KeyRange.automatic, .full88] {
            for view in RollOrientation.allCases {
                let rig = rig()
                let now = mach_absolute_time()
                var messages: [(word: UInt32, time: UInt64)] = []
                func play(_ note: UInt32, _ channel: UInt32, _ velocity: UInt32, _ from: Double, _ to: Double?) {
                    messages.append((0x2090_0000 | channel << 16 | note << 8 | velocity, now - hostTime(from)))
                    if let to { messages.append((noteOff(note, channel: channel), now - hostTime(to))) }
                }
                for (chord, base) in ([48, 55, 60, 64, 67, 50, 57, 62, 65, 60] as [UInt32]).enumerated() {
                    let from = 4 - 0.4 * Double(chord)
                    for (index, channel) in ([0, 1, 9] as [UInt32]).enumerated() {
                        let velocity = UInt32(20 + (chord * 3 + index) * 37 % 108)
                        play(base + UInt32(index), channel, velocity, from, chord == 9 ? nil : from - [0.15, 0.4, 0.8][(chord + index) % 3])
                    }
                }
                // One key, three times without a pause.
                for step in 0..<3 { play(72, 0, UInt32(120 - 30 * step), 3 - Double(step), 2 - Double(step) + 0.000001) }
                try await rig.deliver(messages.sorted { $0.time < $1.time })
                rig.model.refresh()
                rig.model.settings[portA][.all].range = range
                rig.model.settings[portA][.all].view = view
                for number in [0, 1, 9] as [UInt8] { rig.model.settings[portA][.channel(channel(number))].isHidden = true }
                try picture(rig, "dense-\(view)-\(range)", width: 474)
            }
        }
    }

    /// The first seconds of a roll that fills, whose first note was a little after a beat.
    @Test("filling")
    func filling() async throws {
        let rig = rig {
            $0[portA][.channel(channel(0))].view = .leftToRight
            $0[portA][.channel(channel(0))].rollOpen = true
        }
        let first = mach_absolute_time() - hostTime(2)
        func at(_ after: Double) -> UInt64 { first + hostTime(after) }
        var messages: [(word: UInt32, time: UInt64)] = [(0x10FA_0000, first - hostTime(0.001))]
        for tick in 0...96 { messages.append((0x10F8_0000, at(Double(tick) / 48))) }
        for step in 0..<8 {
            messages.append((noteOn(UInt32(60 + step * 5 % 12)), at(0.004 + Double(step) * 0.25)))
            if step < 7 { messages.append((noteOff(UInt32(60 + step * 5 % 12)), at(0.15 + Double(step) * 0.25))) }
        }
        try await rig.deliver(messages.sorted { $0.time < $1.time })
        rig.model.refresh()
        try picture(rig, "filling", width: 646)
    }

    /// Wider than any keyboard.
    @Test("a very wide panel")
    func wide() async throws {
        let rig = rig { $0[portA][.all].range = .full88 }
        try await play(rig)
        for number in [0, 1, 9] as [UInt8] { rig.model.settings[portA][.channel(channel(number))].isHidden = true }
        try picture(rig, "keys-1500-rising-full88", width: 1524)
    }

    @Test("controls and log")
    func controls() async throws {
        let rig = rig {
            $0[portB].isLogOpen = true
            $0[portB][KnobKey(channel: channel(0), control: .cc(71))] = "My resonance"
        }
        try await rig.send(cc(7, 100), to: portB)
        try await turn(rig, to: portB)
        rig.model.stop()
        rig.model.start()
        // SysEx of 78 bytes, and one of 4.
        for index in 0..<13 as Range<UInt32> {
            let status: UInt32 = index == 0 ? 1 : index == 12 ? 3 : 2
            rig.capture.ring(portB).map { ring in
                _ = ring.push(RawPacket(timestamp: mach_absolute_time(), wordCount: 2, words: (0x3006_0000 | status << 20 | index, 0x0102_0304, 0, 0)))
            }
        }
        _ = rig.capture.ring(portB)?.push(RawPacket(timestamp: mach_absolute_time(), wordCount: 2, words: (0x3004_7E7F, 0x0601_0000, 0, 0)))
        try await rig.send(0x10FA_0000, to: portB)
        try await rig.send(cc(99, 0), cc(98, 123), cc(6, 3), cc(38, 73), 0x10F2_1400, cc(74, 89), to: portB)
        try picture(rig, "controls-and-log", portB)
        rig.model.beginRename(KnobKey(channel: channel(0), control: .cc(74)), in: .channel(channel(0)), on: portB)
        try await rig.send(cc(74, 90, channel: 1), to: portB)
        try await rig.send(0x20E1_0030, noteOn(50, channel: 1) | 0x0100_0000, to: portB)
        rig.model.settings[portB].isLogOpen = false
        rig.model.settings[portB][.all].rollOpen = true
        try picture(rig, "all-knobs-groups", portB)

        // 32-bit values and an empty log.
        let wide = self.rig()
        _ = wide.capture.ring(portA)?.push(RawPacket(timestamp: mach_absolute_time(), wordCount: 2, words: (0x40B0_4A00, 0xFFFF_FFFF, 0, 0)))
        _ = wide.capture.ring(portA)?.push(RawPacket(timestamp: mach_absolute_time(), wordCount: 2, words: (0x40E0_0000, 0x1234_5678, 0, 0)))
        _ = wide.capture.ring(portA)?.push(RawPacket(timestamp: mach_absolute_time(), wordCount: 2, words: (0x4030_017B, 0x8000_0000, 0, 0)))
        try await wide.send(0x20D0_4000)
        wide.model.settings[portA].isLogOpen = true
        try picture(wide, "midi-2")
        wide.model.settings[portA].enabledKinds = [.aftertouch, .notes]
        try await wide.overflow()
        try picture(wide, "lost")

        // What did not complete, and what was lost.
        let broken = self.rig { $0[portA] = PortSettings(enabledKinds: [.sysEx, .other], isLogOpen: true) }
        try await broken.overflow()
        for words in [(0x3026_0102, 0x0304_0506), (0x3032_0708, 0), (0x3016_7E7F, 0x0102_0304)] as [(UInt32, UInt32)] {
            _ = broken.capture.ring(portA)?.push(RawPacket(timestamp: mach_absolute_time(), wordCount: 2, words: (words.0, words.1, 0, 0)))
        }
        try await broken.send(0x10F3_0500, 0x10F1_3500, 0x10F6_0000)
        broken.model.stop()
        try picture(broken, "broken")
    }

    @Test("window")
    func window() async throws {
        let rig = Rig(sources: [source(portA, "Hapax"), source(portB, "TEO-5"), source(PortID(rawValue: 3), "Faderfox PC12")],
                      select: [portA, portB, PortID(rawValue: 3)]) {
            $0[portA][.all].rollOpen = true
            $0[portB].isLogOpen = true
            $0[PortID(rawValue: 3)].isHidden = true
        }
        rig.model.start()
        try await play(rig)
        try await turn(rig, to: portB)
        try await rig.send(cc(1, 1), to: PortID(rawValue: 3))
        try await rig.overflow(PortID(rawValue: 3))
        rig.model.settings.sidebarVisible = false
        try Pictures.write(MainView(), rig, "panel-window", width: 1280, height: 900)
    }
}
