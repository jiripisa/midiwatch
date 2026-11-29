import AppKit
import MidiWatchCore
import MidiWatchLayout
import SwiftUI
import Synchronization
import Testing
@testable import MidiWatch

/// What changes with the messages must not change a layout, as that goes up to the canvas and all
/// panels are measured, in each frame.
@Suite("Panel layout", .serialized)
@MainActor
struct PanelLayoutTests {

    private final class Counter: Sendable {
        private let count = Mutex(0)
        var value: Int { count.withLock { $0 } }
        func add() { count.withLock { $0 += 1 } }
    }

    /// In the place of the canvas.
    private struct CountingLayout: Layout {
        let counter: Counter

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            counter.add()
            return subviews.first?.sizeThatFits(proposal) ?? .zero
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }

    @Test("Clock, notes, values and lamps change nothing in the layout")
    func messages() async throws {
        let rig = Rig.running { $0[portA].isLogOpen = true }
        rig.model.settings[portA][.all].rollOpen = true
        func send(_ i: UInt32) async throws {
            let now = mach_absolute_time()
            // Notes in the same octaves, values of one to three digits, a clock of another tempo each time.
            var messages: [(word: UInt32, time: UInt64)] = (0...24).map {
                (0x10F8_0000, now - hostTime(Double(24 - $0) / (40 + Double(i))))
            }
            messages += [
                (noteOn(60 + i % 12), now), (noteOff(60 + i % 12), now), (noteOn(60, channel: 1), now), (noteOff(60, channel: 1), now),
                (cc(74, i * 5 % 128), now), (cc(1, i % 128, channel: 1), now), (0x20E0_0000 | i % 128, now), (0x20D0_0000 | i % 128 << 8, now),
                (0x20C0_0000 | i % 128 << 8, now),
            ]
            try await rig.deliver(messages)
            rig.model.refresh()
        }
        func spin() { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.03)) }
        try await rig.send(0x10FA_0000)
        try await send(0)
        let panel = try #require(rig.panel()), counter = Counter()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 560, height: 1800), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(
            rootView: ScrollView { CountingLayout(counter: counter) { PanelContainer { PanelView(panel: panel) } } }
                .frame(width: 560, height: 900).environment(rig.model)
        )
        for i in 1...5 as ClosedRange<UInt32> {
            try await send(i)
            spin()
        }
        #expect(counter.value > 0)
        let before = counter.value
        for i in 6...30 as ClosedRange<UInt32> {
            try await send(i)
            spin()
        }
        #expect(counter.value - before <= 3, "\(counter.value - before) in 25 updates")
        // But a new knob is laid out.
        try await rig.send(cc(99, 1), cc(20, 1))
        spin()
        #expect(counter.value > before)
        window.contentViewController = nil
        window.close()
    }

    /// Of its only roll.
    private func rollHeight(_ rig: Rig, width: Double) throws -> Double {
        let panel = try #require(rig.panel()), section = try #require(rig.section(.channel(channel(0))))
        let view = NSHostingView(rootView: RollSection(panel: panel, section: section).frame(width: width).environment(rig.model))
        return Double(view.fittingSize.height)
    }

    @Test("The height of a roll follows its keys: their range and the width")
    func heights() async throws {
        let rig = Rig.running()
        try await rig.send(noteOn(60), noteOff(60))
        let key = SectionID.channel(channel(0))
        rig.model.settings[portA][key].range = .full88
        func closed(_ width: Double) -> Double { width / 52 * 150 / 23.5 }
        // The row of names, the margin for the glow; the slider and its gap.
        #expect(try abs(rollHeight(rig, width: 520) - closed(520) - 14) <= 1)
        rig.model.settings[portA][key].rollOpen = true
        #expect(try abs(rollHeight(rig, width: 520) - closed(520) - 220 - 8 - 22) <= 1)
        #expect(try abs(rollHeight(rig, width: 876) - closed(876) - 220 - 8 - 22) <= 1)
        rig.model.settings[portA][key].view = .leftToRight
        #expect(try abs(rollHeight(rig, width: 520) - 260 - 22) <= 1)
        rig.model.settings[portA][key].rollOpen = false
        #expect(try abs(rollHeight(rig, width: 520) - closed(520) - 14) <= 1)
        rig.model.settings[portA][key].range = .automatic
        let before = try rollHeight(rig, width: 426)
        try await rig.send(noteOn(71), noteOff(71), noteOn(48), noteOff(48))
        #expect(try rollHeight(rig, width: 426) == before, "within the keys that are shown")
        try await rig.send(noteOn(24))
        #expect(try rollHeight(rig, width: 426) < before, "more and shorter keys")
    }

    @Test("In a window, a keyboard is as wide as its section, to a point, at every width", arguments: [true, false], KeyRange.allCases)
    func fullWidth(isRollOpen: Bool, range: KeyRange) async throws {
        let rig = Rig.running()
        try await rig.send(noteOn(60), noteOff(60))
        rig.model.settings[portA][.channel(channel(0))].rollOpen = isRollOpen
        rig.model.settings[portA][.channel(channel(0))].range = range
        let panel = try #require(rig.panel()), section = try #require(rig.section(.channel(channel(0))))
        func roll(in view: NSView) -> RollNSView? { view as? RollNSView ?? view.subviews.lazy.compactMap(roll).first }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1400, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        for width in [396, 426, 426.5, 433.25, 480.75, 598.5, 602.5, 603.25, 603.75, 724.5, 876.25] {
            let hosting = NSHostingView(rootView: RollSection(panel: panel, section: section).frame(width: width).environment(rig.model))
            window.contentView = hosting
            window.layoutIfNeeded()
            let view = try #require(roll(in: hosting))
            let frames = view.inputs().frames(size: view.bounds.size)
            #expect(view.bounds.width > width - 1 && view.bounds.width <= width)
            let capped = frames.keyboard.keyWidth > KeyboardLayout.maximumKeyLength * 23.5 / 150 - 0.001
            #expect(capped || abs(frames.keys.width - view.bounds.width) < 0.001, "\(frames.keys) in \(view.bounds) at \(width)")
            #expect(frames.keys.maxY < view.bounds.height - 6)
        }
        window.contentView = nil
        window.close()
    }
}
