import AppKit
import MidiWatchCore
import SwiftUI
import Testing
@testable import MidiWatch

/// What an open log costs the main thread. Release numbers:
/// `MIDIWATCH_BENCHMARK=1 swift test -c release -Xswiftc -enable-testing --filter LogBenchmark`.
@Suite("LogBenchmark", .serialized, .enabled(if: ProcessInfo.processInfo.environment["MIDIWATCH_BENCHMARK"] != nil))
@MainActor
struct LogBenchmark {

    private static let updates = 100

    private func threadTime() -> Double {
        Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6
    }

    private func spin() { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.005)) }

    private func scrollView(in view: NSView) -> NSScrollView? {
        view as? NSScrollView ?? view.subviews.lazy.compactMap(scrollView).first
    }

    /// Main thread time in ms per 0.1 s at 1,000 messages/s, all of them; with the log, or an empty view in its place.
    private func cost(isOpen: Bool, scrolledUp: Bool = false) async throws -> Double {
        let rig = Rig.running()
        for _ in 0..<10 { try await rig.deliver((0..<100).map { (cc(1, $0), mach_absolute_time()) }) }
        rig.model.refresh()
        let panel = try #require(rig.panel())
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 420, height: 206), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = isOpen ? AnyView(LogView(panel: panel)) : AnyView(Color.clear)
        window.contentViewController = NSHostingController(rootView: view.frame(width: 420, height: 206).environment(rig.model))
        for _ in 0..<5 { try await Task.sleep(for: .seconds(0.1)); spin() }
        if scrolledUp, let scroll = window.contentView.flatMap(scrollView) {
            scroll.contentView.scroll(to: CGPoint(x: 0, y: scroll.contentView.bounds.minY - 1000))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        for _ in 0..<5 { try await Task.sleep(for: .seconds(0.1)); spin() }
        var used = 0.0
        for _ in 0..<Self.updates {
            try await rig.deliver((0..<100).map { (cc(1, $0), mach_absolute_time()) })
            let start = threadTime()
            rig.model.refresh()
            try await Task.sleep(for: .seconds(0.11))
            spin()
            window.layoutIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
            used += threadTime() - start
        }
        window.contentViewController = nil
        window.close()
        return used / Double(Self.updates)
    }

    /// The updates alone, timed one by one: asking for the entries, the rows, layout and drawing.
    private func updateCost(scrolledUp: Bool) async throws -> (median: Double, worst: Double) {
        let rig = Rig.running()
        for _ in 0..<10 { try await rig.deliver((0..<100).map { (cc(1, $0), mach_absolute_time()) }) }
        rig.model.refresh()
        let log = LogModel(try #require(rig.panel()), rig.model), scroll = LogScrollView(log, showsGroup: false)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 420, height: 180), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = scroll
        window.layoutIfNeeded()
        // So that only this asks.
        log.hold()
        if scrolledUp {
            scroll.contentView.scroll(to: CGPoint(x: 0, y: scroll.contentView.bounds.minY - 1000))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        window.displayIfNeeded()
        CATransaction.flush()
        var times: [Double] = []
        for _ in 0..<40 {
            try await rig.deliver((0..<100).map { (cc(1, $0), mach_absolute_time()) })
            rig.model.refresh()
            let start = threadTime()
            log.release()
            window.layoutIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
            times.append(threadTime() - start)
            log.hold()
        }
        #expect(log.isFollowing == !scrolledUp && log.pager.rows.count >= 200 && log.pager.rows.count <= (scrolledUp ? 4200 : 500))
        window.close()
        times.sort()
        return (times[times.count / 2], times[times.count - 1])
    }

    @Test("cost")
    func cost() async throws {
        for scrolledUp in [false, true] {
            let cost = try await updateCost(scrolledUp: scrolledUp)
            print(String(format: "LOG BENCHMARK: update %@: median %.3f ms, worst %.3f ms", scrolledUp ? "scrolled up" : "following", cost.median, cost.worst))
        }
        let none = try await cost(isOpen: false)
        let following = try await cost(isOpen: true)
        let scrolledUp = try await cost(isOpen: true, scrolledUp: true)
        print(String(
            format: "LOG BENCHMARK: in all, with idle time between: without %.3f ms, following +%.3f ms, scrolled up +%.3f ms per 0.1 s",
            none, following - none, scrolledUp - none
        ))
    }
}
