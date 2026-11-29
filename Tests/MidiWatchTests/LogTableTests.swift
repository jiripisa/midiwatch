import AppKit
import MidiWatchCore
import SwiftUI
import Testing
@testable import MidiWatch

/// The log in a window that is not on the screen.
@Suite("LogTable", .serialized)
@MainActor
struct LogTableTests {

    private let rig = Rig.running()
    private let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 420, height: 260), styleMask: [.titled], backing: .buffered, defer: false
    )

    /// With the log of so many messages.
    private func open(_ count: Int) async throws -> NSScrollView {
        try await add(count)
        rig.model.refresh()
        let panel = try #require(rig.panel())
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: LogView(panel: panel).environment(rig.model))
        window.setContentSize(CGSize(width: 420, height: 260))
        await settle()
        return try #require(window.contentView.flatMap(scrollView))
    }

    private func close() {
        window.contentViewController = nil
        window.close()
    }

    private func add(_ count: Int) async throws {
        for start in stride(from: 0, to: count, by: 500) {
            try await rig.deliver((start..<min(start + 500, count)).map { (cc(1, UInt32($0 % 128)), mach_absolute_time()) })
        }
        rig.model.refresh()
    }

    /// Lets the log ask for what is new, and the window lay it out.
    private func settle() async {
        for _ in 0..<3 {
            try? await Task.sleep(for: .seconds(LogModel.interval))
            spin()
        }
    }

    private func spin() { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05)) }

    private func scrollView(in view: NSView) -> NSScrollView? {
        view as? NSScrollView ?? view.subviews.lazy.compactMap(scrollView).first
    }

    /// As the user would; down with a negative distance.
    private func scrollUp(_ scroll: NSScrollView, by distance: Double) {
        let clip = scroll.contentView
        let end = (scroll.documentView?.frame.height ?? 0) - clip.bounds.height
        clip.scroll(to: CGPoint(x: 0, y: min(max(0, clip.bounds.minY - distance), end)))
        scroll.reflectScrolledClipView(clip)
    }

    private func isAtEnd(_ scroll: NSScrollView) -> Bool {
        abs((scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.maxY) < 1
    }

    @Test("It begins at its end and follows it, also past rows of other heights")
    func follows() async throws {
        let scroll = try await open(1000)
        #expect(scroll.contentView.bounds.height == LogView.height && isAtEnd(scroll) && scroll.contentView.bounds.minY > 1000)
        try await add(50)
        await settle()
        #expect(isAtEnd(scroll))
        let before = try #require(scroll.documentView).frame.height
        _ = rig.capture.ring(portA)?.push(RawPacket(timestamp: mach_absolute_time(), wordCount: 2, words: (0x3006_7E7F, 0x0601_0000, 0, 0)))
        try await add(1)
        await settle()
        #expect(isAtEnd(scroll) && scroll.documentView?.frame.height == before + 2 * LogColumns.rowHeight + 18)
        close()
    }

    @Test("Scrolled up, the rows in view stay while new ones come, and back at the end it follows")
    func staysScrolledUp() async throws {
        let scroll = try await open(1000)
        scrollUp(scroll, by: 400)
        let place = scroll.contentView.bounds.minY, height = try #require(scroll.documentView).frame.height
        try await add(50)
        await settle()
        #expect(scroll.contentView.bounds.minY == place && scroll.documentView?.frame.height == height + 50 * LogColumns.rowHeight)
        scrollUp(scroll, by: -100_000)
        await settle()
        try await add(50)
        await settle()
        #expect(isAtEnd(scroll))
        close()
    }

    @Test("At the top an older page comes, and the rows in view stay")
    func older() async throws {
        let scroll = try await open(1000)
        scrollUp(scroll, by: 100_000)
        await settle()
        #expect(Double(scroll.contentView.bounds.minY) == Double(LogPager.pageSize) * LogColumns.rowHeight)
        for _ in 0..<10 {
            scrollUp(scroll, by: 100_000)
            await settle()
        }
        #expect(scroll.contentView.bounds.minY == 0 && scroll.documentView?.frame.height == 1000 * LogColumns.rowHeight)
        close()
    }

    @Test("Rows are as high as the table takes them for", arguments: [0, 4, 16, 17, 64, 78])
    func rowHeight(bytes: Int) {
        let message = MIDIMessage.sysEx([UInt8](repeating: 1, count: bytes))
        var history = History()
        history.append(message, at: 0)
        history.append(.start, at: 0)
        for entry in history.entries(matching: Set(MessageKind.allCases), limit: 2, before: nil) {
            let row = LogRow(entry: entry, raw: entry.id == 1 ? [entry, entry] : nil, showsGroup: true, date: { _ in .now }, toggle: {})
            let height = Double(NSHostingView(rootView: row.frame(width: 380)).fittingSize.height)
            #expect(height == LogRow.height(entry, rawCount: entry.id == 1 ? 2 : 0))
        }
    }
}
