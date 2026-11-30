import AppKit
import MidiWatchCore
import MidiWatchLayout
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
        try await add(max(count, 1))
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

    /// Waits until the log has the newest entry, as far as it takes new ones, and the window has laid it out.
    private func settle() async {
        let newest = rig.model.log(portA, limit: 1).first?.id
        let deadline = ContinuousClock.now + .seconds(4 * LogModel.interval)
        while ContinuousClock.now < deadline {
            // Lets the tasks of the log run.
            try? await Task.sleep(for: .milliseconds(5))
            spin(0.005)
            let log = window.contentView.flatMap(scrollView).flatMap { ($0 as? LogScrollView)?.log }
            if let log, log.pager.rows.last?.id == newest { break }
        }
        spin(0.03)
    }

    private func spin(_ seconds: Double) { RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds)) }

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

    @Test("Far above the end, what comes there is taken in when the end gets near")
    func fitsLater() async throws {
        let scroll = try await open(1000)
        scrollUp(scroll, by: 2000)
        let place = scroll.contentView.bounds.minY, height = try document(scroll).frame.height
        try await add(100)
        await settle()
        let grown = Double(height) + 100 * LogColumns.rowHeight
        let document = try document(scroll)
        #expect(scroll.contentView.bounds.minY == place && document.stack.height == grown)
        scrollUp(scroll, by: -1800)
        #expect(Double(document.frame.height) == grown && !isAtEnd(scroll))
        close()
    }

    private func log(_ scroll: NSScrollView) throws -> LogModel { try #require(scroll as? LogScrollView).log }

    /// At the true end, following it.
    private func expectFollowing(_ scroll: NSScrollView, _ what: Comment) async throws {
        let document = try document(scroll)
        #expect(Double(document.frame.height) == document.stack.height && isAtEnd(scroll), what)
        #expect(try log(scroll).isFollowing, what)
        try await add(30)
        await settle()
        #expect(Double(document.frame.height) == document.stack.height && isAtEnd(scroll), what)
        #expect(document.stack.height >= 200 * LogColumns.rowHeight, what)
    }

    @Test("Newest goes to the true end, also from far above and when nothing new came", arguments: [(2000.0, 100), (300, 100), (2000, 0), (300, 0)])
    func newest(distance: Double, count: Int) async throws {
        let scroll = try await open(1000)
        scrollUp(scroll, by: distance)
        await settle()
        #expect(try !log(scroll).isFollowing)
        if count > 0 { try await add(count) }
        await settle()
        try log(scroll).follow()
        try await expectFollowing(scroll, "\(distance) points, \(count) rows")
        close()
    }

    @Test("A jump to the end from far above arrives at the true end", arguments: ["scroller", "End key", "command"])
    func jumpToEnd(how: String) async throws {
        let scroll = try await open(1000)
        scrollUp(scroll, by: 2000)
        try await add(100)
        await settle()
        #expect(Double(try document(scroll).frame.height) < (try document(scroll).stack.height))
        switch how {
        case "scroller": scrollUp(scroll, by: -100_000)
        case "command": (scroll as? LogScrollView)?.scrollToEndOfDocument(nil)
        default:
            let end = String(UnicodeScalar(NSEndFunctionKey)!)
            let event = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .function, timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: end, charactersIgnoringModifiers: end, isARepeat: false, keyCode: 119
            ))
            try document(scroll).keyDown(with: event)
        }
        await settle()
        try await expectFollowing(scroll, "\(how)")
        close()
    }

    @Test("When the user begins to scroll, the document has its whole height")
    func fitsForScrolling() async throws {
        let scroll = try await open(1000)
        scrollUp(scroll, by: 2000)
        try await add(100)
        await settle()
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        #expect(Double(try document(scroll).frame.height) == (try document(scroll).stack.height))
        close()
    }

    @Test("Rows that go below leave no blank strip", arguments: [5.0, 12, 30])
    func noBlankStrip(distance: Double) async throws {
        let scroll = try await open(300)
        try await rig.deliver([(cc(99, 0), mach_absolute_time()), (cc(98, 1), mach_absolute_time())])
        rig.model.refresh()
        await settle()
        scrollUp(scroll, by: distance)
        await settle()
        #expect(try !log(scroll).isFollowing)
        // Claims the two above it: one row less.
        try await rig.deliver([(cc(6, 3), mach_absolute_time())])
        rig.model.refresh()
        await settle()
        #expect(Double(scroll.contentView.bounds.maxY) <= (try document(scroll).stack.height))
        // With the end in view it follows again.
        #expect(try log(scroll).isFollowing == isAtEnd(scroll))
        close()
    }

    @Test("A row that closes at the end leaves no blank strip")
    func noBlankStripAfterClosing() async throws {
        let scroll = try await open(300)
        try await rig.deliver([(cc(99, 0), mach_absolute_time()), (cc(98, 1), mach_absolute_time()), (cc(6, 3), mach_absolute_time())])
        rig.model.refresh()
        await settle()
        let chevron = try #require(button(scroll, "Raw messages of NRPN 1"))
        chevron.performClick(nil)
        await settle()
        scrollUp(scroll, by: -100_000)
        scrollUp(scroll, by: 10)
        await settle()
        chevron.performClick(nil)
        await settle()
        #expect(Double(scroll.contentView.bounds.maxY) <= (try document(scroll).stack.height))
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

    private func document(_ scroll: NSScrollView) throws -> LogDocument { try #require(scroll.documentView as? LogDocument) }

    private func rowElements(_ scroll: NSScrollView) throws -> [NSAccessibilityElement] {
        (try document(scroll).accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
    }

    private func spoken(_ element: NSAccessibilityElement) -> String { element.accessibilityValue() as? String ?? "" }

    private func button(_ view: NSView, _ label: String) -> NSButton? {
        if let button = view as? NSButton, button.accessibilityLabel() == label { return button }
        return view.subviews.lazy.compactMap { button($0, label) }.first
    }

    private func sendSysEx() async throws {
        _ = rig.capture.ring(portA)?.push(RawPacket(timestamp: mach_absolute_time(), wordCount: 2, words: (0x3006_7E7F, 0x0601_0203, 0, 0)))
        try await add(1)
        await settle()
    }

    @Test("A row that stays keeps what VoiceOver has of it while others come, following and scrolled up")
    func keepsElements() async throws {
        let scroll = try await open(1000)
        let last = try #require(try rowElements(scroll).last)
        let text = spoken(last), frame = last.accessibilityFrame()
        #expect(text.contains("Channel 1, CC 1, "))
        try await add(2)
        await settle()
        #expect(try rowElements(scroll).contains { $0 === last } && spoken(last) == text)
        // It has moved up by two rows.
        #expect(Double(last.accessibilityFrame().minY - frame.minY) == 2 * LogColumns.rowHeight)
        scrollUp(scroll, by: 100)
        await settle()
        let other = try rowElements(scroll)[2]
        let place = other.accessibilityFrame()
        try await add(40)
        await settle()
        #expect(try rowElements(scroll)[2] === other && other.accessibilityFrame() == place)
        close()
    }

    @Test("VoiceOver reads the rows in view from the top, where they are on the screen")
    func elementFrames() async throws {
        let scroll = try await open(1000)
        let elements = try rowElements(scroll), view = NSAccessibility.screenRect(fromView: scroll, rect: scroll.bounds)
        #expect(elements.count == 10 && elements.allSatisfy { $0.accessibilityRole() == .staticText })
        #expect(elements.map { $0.accessibilityFrame().minY } == elements.map { $0.accessibilityFrame().minY }.sorted(by: >))
        #expect(elements.allSatisfy { $0.accessibilityFrame().intersects(view) })
        #expect(abs(elements[9].accessibilityFrame().minY - view.minY) < 1)
        close()
    }

    @Test("A button that is there before an update works after it: Copy and the chevron")
    func pressedButtons() async throws {
        let scroll = try await open(0)
        try await sendSysEx()
        try await rig.deliver([(cc(99, 0), mach_absolute_time()), (cc(98, 123), mach_absolute_time()), (cc(6, 3), mach_absolute_time())])
        rig.model.refresh()
        await settle()
        let copy = try #require(button(scroll, "Copy the SysEx message")), chevron = try #require(button(scroll, "Raw messages of NRPN 123"))
        try await add(1)
        await settle()
        #expect(copy.window === window && chevron.window === window)
        let height = try #require(scroll.documentView).frame.height
        chevron.performClick(nil)
        await settle()
        #expect(Double(try document(scroll).frame.height) == Double(height) + 3 * LogColumns.rowHeight)
        #expect(chevron.window === window && chevron.accessibilityValue() as? String == "Shown")
        close()
    }

    @Test("While a button is pressed the rows stay under it, and its action comes; then the rows go on")
    func heldRows() async throws {
        let scroll = try await open(1000)
        try await sendSysEx()
        let copy = try #require(button(scroll, "Copy the SysEx message") as? LogButton)
        let place = copy.convert(copy.bounds, to: nil), height = try #require(scroll.documentView).frame.height
        copy.onHold(true)
        try await add(40)
        await settle()
        #expect(copy.convert(copy.bounds, to: nil) == place && copy.window === window && scroll.documentView?.frame.height == height)
        copy.onHold(false)
        await settle()
        #expect(scroll.documentView?.frame.height == height + 40 * LogColumns.rowHeight && isAtEnd(scroll))
        close()
    }

    @Test("A press on a row takes effect though messages came while the button was down")
    func press() async throws {
        let scroll = try await open(0)
        try await rig.deliver([(cc(99, 0), mach_absolute_time()), (cc(98, 123), mach_absolute_time()), (cc(6, 3), mach_absolute_time())])
        rig.model.refresh()
        await settle()
        let chevron = try #require(button(scroll, "Raw messages of NRPN 123") as? LogButton), document = try document(scroll)
        // As `mouseDown` does; tracking the mouse itself would end the run loop of the tests.
        chevron.onHold(true)
        try await add(3)
        await settle()
        #expect(document.stack.count == 2 && chevron.window === window)
        chevron.performClick(nil)
        chevron.onHold(false)
        #expect(chevron.window === window && chevron.accessibilityValue() as? String == "Shown")
        #expect(document.stack.count == 5 && document.stack.height == 8 * LogColumns.rowHeight)
        close()
    }

    @Test("An opened row grows, what is above it stays, and it closes again")
    func expand() async throws {
        let scroll = try await open(0)
        try await rig.deliver([(cc(99, 0), mach_absolute_time()), (cc(98, 123), mach_absolute_time()), (cc(6, 3), mach_absolute_time())])
        rig.model.refresh()
        await settle()
        let document = try document(scroll), chevron = try #require(button(scroll, "Raw messages of NRPN 123"))
        let place = chevron.frame
        chevron.performClick(nil)
        #expect(document.stack == RowStack(heights: [1, 4].map { $0 * LogColumns.rowHeight }) && chevron.frame == place)
        #expect(try rowElements(scroll).map(spoken)[1].contains("CC 98"))
        chevron.performClick(nil)
        #expect(document.stack.height == 2 * LogColumns.rowHeight)
        close()
    }

    @Test("Claimed rows above those in view go, and those in view stay")
    func claims() async throws {
        let scroll = try await open(300)
        // 299 is the newest row: 300 to 302 are the select pair and a controller.
        try await rig.deliver([(cc(99, 0), mach_absolute_time()), (cc(98, 1), mach_absolute_time())])
        try await add(100)
        await settle()
        scrollUp(scroll, by: 50)
        await settle()
        let element = try #require(try rowElements(scroll).first), frame = element.accessibilityFrame()
        try await rig.deliver([(cc(6, 3), mach_absolute_time())])
        rig.model.refresh()
        await settle()
        #expect(try rowElements(scroll).first === element && element.accessibilityFrame() == frame)
        let rows = try document(scroll).stack.count
        #expect(rows == 200 + 102 - 2 + 1)
        close()
    }

    @Test("The line of an interruption says so, and that of a loss how much was lost")
    func markers() {
        var history = History()
        history.append(.start, at: 0)
        history.appendGap(at: 0)
        history.appendLoss(1234, at: 0)
        let texts = history.entries(matching: Set(MessageKind.allCases), limit: 3, before: nil)
            .map { LogRowText($0, raw: nil, showsGroup: false, date: { _ in nil }) }
        #expect(texts.map(\.marker) == ["1234 messages lost", "Interruption", nil])
        #expect(texts.map(\.isLoss) == [true, false, false])
        #expect(texts.prefix(2).map(\.spoken) == ["1234 messages lost", "Interruption"])
    }

    @Test("A row is as high as what it shows", arguments: [0, 4, 14, 15, 62, 63, 78])
    func rowHeight(bytes: Int) throws {
        var history = History()
        history.append(.sysEx([UInt8](repeating: 1, count: bytes)), at: 0)
        history.append(.start, at: 0)
        for entry in history.entries(matching: Set(MessageKind.allCases), limit: 2, before: nil) {
            let raw = entry.id == 1 ? [entry, entry] : nil
            let content = LogRowText(entry, raw: raw, showsGroup: true, date: { _ in .now })
            let hex = content.hex.isEmpty ? 0 : Double(content.hex.count) * LogColumns.hexLineHeight + LogColumns.hexMargin
            #expect(LogRowText.height(entry, rawCount: raw?.count ?? 0) == Double(content.lines.count) * LogColumns.rowHeight + hex)
            #expect(content.lines.count == (raw == nil ? 1 : 3) && content.hex.isEmpty == (entry.id == 1))
        }
    }
}
