import AppKit
import MidiWatchCore
import Observation
import Synchronization
import Testing
@testable import MidiWatch

@MainActor
@Observable
private final class Source {
    var isLive = true
    var keys: [SoundingKey] = []
    @ObservationIgnored var now = 10.0
    @ObservationIgnored var asked = 0

    func inputs() -> RollInputs {
        asked += 1
        var inputs = RollInputs()
        inputs.isRollOpen = true
        inputs.isLive = isLive
        inputs.keys = keys
        inputs.now = now
        return inputs
    }
}

@MainActor
@Suite("RollPacer")
struct RollPacerTests {

    private let source = Source()
    private let pacer: RollPacer
    private let size = CGSize(width: 200, height: 200)

    init() {
        pacer = RollPacer { [source] in source.inputs() }
    }

    /// Whether the frame draws.
    private func frame(dropped: Bool = false, width: CGFloat = 200) -> Bool {
        guard let scene = pacer.nextFrame(size: CGSize(width: width, height: 200), scale: 2) else { return false }
        if !dropped { pacer.didDraw(scene) }
        return true
    }

    @Test("while live, each frame draws that differs from the one before, and it never pauses")
    func live() {
        #expect(frame())
        #expect(!frame())
        source.now = 11
        #expect(frame())
        source.keys = [sounding(60)]
        #expect(frame())
        for _ in 0..<10 { #expect(!frame()) }
        #expect(!pacer.isPaused)
    }

    @Test("not live, it draws the last change and pauses, also with a trail or a sounding note there")
    func pauses() {
        source.keys = [sounding(60)]
        #expect(frame())
        source.isLive = false
        source.now = 11
        #expect(frame())
        #expect(!pacer.isPaused)
        #expect(!frame())
        #expect(pacer.isPaused)
    }

    @Test("not live, but with a time that still moves, it keeps drawing")
    func movingTime() {
        source.isLive = false
        for _ in 0..<5 {
            source.now += 0.1
            #expect(frame())
        }
        #expect(!pacer.isPaused)
    }

    @Test("a dropped frame is drawn the next time")
    func dropped() {
        source.isLive = false
        #expect(frame(dropped: true))
        #expect(frame(dropped: true))
        #expect(!pacer.isPaused)
        #expect(frame())
        #expect(!frame())
        #expect(pacer.isPaused)
    }

    /// Brings it to a pause and counts how often it wakes.
    private func pause() -> () -> Int {
        source.isLive = false
        _ = frame()
        _ = frame()
        #expect(pacer.isPaused)
        let counter = Counter()
        pacer.onWake = { counter.count += 1 }
        return { counter.count }
    }

    private final class Counter { var count = 0 }

    @Test("a change of something observable that the inputs read ends the pause")
    func wakesOnChange() async throws {
        let woken = pause()
        source.isLive = true
        for _ in 0..<1000 where pacer.isPaused { await Task.yield() }
        #expect(!pacer.isPaused && woken() == 1)
        #expect(!frame(), "the same picture")
        source.now = 12
        #expect(frame())
    }

    @Test("nothing is asked during the pause")
    func silent() async {
        let woken = pause()
        let asked = source.asked
        for _ in 0..<100 { await Task.yield() }
        #expect(source.asked == asked && woken() == 0)
    }

    @Test("a new size draws, and ends the pause")
    func newSize() {
        let woken = pause()
        pacer.invalidate()
        #expect(!pacer.isPaused && woken() == 1)
        #expect(frame(width: 300))
    }

    @Test("an invalid picture is drawn again although nothing changed")
    func invalidate() {
        _ = pause()
        pacer.invalidate()
        #expect(frame())
        #expect(!frame())
        #expect(pacer.isPaused)
    }

    @Test("new inputs end the pause")
    func newInputs() {
        let woken = pause()
        pacer.inputs = { RollInputs() }
        #expect(!pacer.isPaused && woken() == 1)
        #expect(frame())
    }
}

@MainActor
@Suite("RollView")
struct RollViewTests {

    private func message(_ view: NSView) -> String? {
        view.subviews.lazy.compactMap { $0 as? NSTextField }.first?.stringValue
    }

    @Test("without a Metal device there is a message, also in a window")
    func noDevice() {
        let view = RollNSView(inputs: { RollInputs() }, renderer: Result { try RollRenderer(device: nil) })
        #expect(message(view) == RollNSView.noDeviceMessage)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 200), styleMask: [], backing: .buffered, defer: true)
        window.contentView = view
        #expect(!view.isDrawing)
        window.contentView = nil
    }

    @Test("with a shader that does not compile there is another message", .enabled(if: Offscreen.device != nil))
    func badShader() {
        let renderer = Result { try RollRenderer(device: Offscreen.device, source: "no shader", pipelines: RollPipelines { _ in }) }
        #expect(message(RollNSView(inputs: { RollInputs() }, renderer: renderer)) == RollNSView.pipelineMessage)
        #expect(RollNSView.pipelineMessage != RollNSView.noDeviceMessage)
        #expect(!RollNSView.pipelineMessage.contains("not available"))
    }

    @Test("the layer is sRGB, and as large as the view in pixels", .enabled(if: Offscreen.device != nil))
    func layer() throws {
        let view = RollNSView(inputs: { RollInputs() })
        #expect(message(view) == nil)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 200), styleMask: [], backing: .buffered, defer: true)
        window.contentView = view
        let layer = try #require(view.layer as? CAMetalLayer)
        #expect(layer.pixelFormat == .bgra8Unorm_srgb)
        #expect(layer.colorspace?.name == CGColorSpace.sRGB)
        #expect(!layer.presentsWithTransaction && layer.maximumDrawableCount == 3)
        func check(_ width: CGFloat, _ height: CGFloat) {
            let scale = window.backingScaleFactor
            #expect(layer.bounds.size == CGSize(width: width, height: height))
            #expect(layer.drawableSize == CGSize(width: width * scale, height: height * scale))
            #expect(layer.contentsScale == scale)
        }
        check(300, 200)
        window.setContentSize(CGSize(width: 400, height: 100))
        check(400, 100)
        // The window was never shown.
        #expect(!view.isDrawing && view.drawnFrames == 0)
        window.contentView = nil
        #expect(!view.isDrawing)
    }

    @Test("a frame draws into the layer, and the same picture is not drawn again", .enabled(if: Offscreen.device != nil))
    func frames() {
        let source = Source()
        let view = RollNSView(inputs: { source.inputs() })
        view.drawFrame()
        #expect(view.drawnFrames == 0, "it has no size")
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 200), styleMask: [], backing: .buffered, defer: true)
        window.contentView = view
        view.drawFrame()
        view.drawFrame()
        #expect(view.drawnFrames == 1)
        source.now = 11
        view.drawFrame()
        #expect(view.drawnFrames == 2)
        window.contentView = nil
    }

    /// A view in a window that is not shown, and what it draws into.
    private func view(_ source: Source, nextTarget: @escaping @Sendable () -> FrameTarget?) -> (RollNSView, NSWindow) {
        let view = RollNSView(inputs: { source.inputs() }, nextTarget: nextTarget)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 200), styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        return (view, window)
    }

    @Test("with no drawable to be had, the main thread does not wait; frames are dropped, then come again", .enabled(if: Offscreen.device != nil))
    func blockedDrawables() async {
        let source = Source()
        let mayGo = DispatchSemaphore(value: 0), asked = Mutex(0)
        let (view, window) = view(source) {
            asked.withLock { $0 += 1 }
            // Fails the test instead of hanging where the main thread does wait.
            _ = mayGo.wait(timeout: .now() + 2)
            return nil
        }
        let start = ContinuousClock.now
        for _ in 0..<10 {
            source.now += 1
            view.drawFrame()
        }
        #expect(ContinuousClock.now - start < .seconds(1))
        #expect(view.drawnFrames == 2, "the third to the tenth are dropped")
        // Both fail: the slots are free again.
        mayGo.signal()
        mayGo.signal()
        #expect(await eventually { view.framesInFlight == 0 })
        source.now += 1
        view.drawFrame()
        #expect(view.drawnFrames == 3)
        mayGo.signal()
        #expect(await eventually { view.framesInFlight == 0 })
        #expect(asked.withLock { $0 } == 3)
        window.contentView = nil
    }

    @Test("a frame that failed is drawn again, though nothing changed", .enabled(if: Offscreen.device != nil))
    func failedFrame() async {
        let source = Source()
        source.isLive = false
        let (view, window) = view(source) { nil }
        view.drawFrame()
        #expect(await eventually { view.framesInFlight == 0 && view.failedFrames == 1 })
        view.drawFrame()
        #expect(view.drawnFrames == 2)
        #expect(await eventually { view.framesInFlight == 0 })
        window.contentView = nil
    }

    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<500 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(4))
        }
        return false
    }

    @Test("a removed view is freed", .enabled(if: Offscreen.device != nil))
    func freed() {
        weak var weakView: RollNSView?
        autoreleasepool {
            let view = RollNSView(inputs: { RollInputs() })
            weakView = view
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 200), styleMask: [], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.contentView = view
            window.contentView = nil
        }
        #expect(weakView == nil)
    }

    /// Shows windows for some seconds, so only when asked for. The screen must be on and unlocked.
    @Test("in a window", .enabled(if: ProcessInfo.processInfo.environment["MIDIWATCH_WINDOW"] == "1"))
    func window() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApplication.shared.finishLaunching()
        let source = Source()
        let view = RollNSView(inputs: { source.inputs() })
        func makeWindow(_ rect: CGRect) -> NSWindow {
            let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.level = .floating
            return window
        }
        let window = makeWindow(CGRect(x: 60, y: 60, width: 300, height: 200))
        window.contentView = view
        let cover = makeWindow(CGRect(x: 40, y: 40, width: 360, height: 260))
        cover.isOpaque = true
        cover.backgroundColor = .black
        defer {
            window.contentView = nil
            window.orderOut(nil)
            cover.orderOut(nil)
        }
        /// Runs the app and returns how many frames were drawn.
        func run(_ seconds: Double, moving: Bool = true) -> Int {
            let before = view.drawnFrames, end = Date(timeIntervalSinceNow: seconds)
            while Date() < end {
                if moving { source.now += 0.01 }
                let event = NSApplication.shared.nextEvent(
                    matching: .any, until: Date(timeIntervalSinceNow: 0.004), inMode: .default, dequeue: true
                )
                if let event { NSApplication.shared.sendEvent(event) }
            }
            return view.drawnFrames - before
        }

        window.orderFrontRegardless()
        _ = run(1)
        try #require(window.occlusionState.contains(.visible), "the screen must be on and unlocked")
        #expect(view.isDrawing)
        let frames = run(1)
        #expect(frames >= 30, "\(frames) frames in a second")

        cover.orderFrontRegardless()
        _ = run(1)
        #expect(!view.isDrawing, "covered")
        #expect(run(0.5) == 0)
        cover.orderOut(nil)
        _ = run(1)
        #expect(view.isDrawing, "uncovered")
        #expect(run(0.5) > 10)

        window.orderOut(nil)
        _ = run(0.5)
        #expect(!view.isDrawing, "ordered out")
        #expect(run(0.5) == 0)
        window.orderFrontRegardless()
        _ = run(1)
        #expect(view.isDrawing, "ordered in")
        #expect(run(0.5) > 10)

        source.isLive = false
        _ = run(0.5, moving: false)
        #expect(!view.isDrawing, "not live")
        #expect(run(0.5, moving: false) == 0)
        let beforeKey = view.drawnFrames
        source.keys = [sounding(60)]
        try await Task.sleep(for: .milliseconds(30))
        _ = run(0.5, moving: false)
        #expect(view.drawnFrames - beforeKey >= 1, "a key changed")
        #expect(!view.isDrawing)
        window.setContentSize(CGSize(width: 320, height: 220))
        #expect(run(0.5, moving: false) >= 1, "a new size")
        source.isLive = true
        try await Task.sleep(for: .milliseconds(30))
        #expect(run(0.5) > 10, "live again")
    }
}
