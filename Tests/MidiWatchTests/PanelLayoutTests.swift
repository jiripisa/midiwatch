import AppKit
import MidiWatchCore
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
}
