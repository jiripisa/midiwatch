import AppKit
import MidiWatchCore
import Observation
import SwiftUI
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

@Suite("RollLabelLayers")
@MainActor
struct RollLabelLayersTests {

    private func inputs(now: Double = 12) -> RollInputs {
        var clock = ClockTracker()
        clock.start(at: 0)
        for tick in 0...(24 * 12) { clock.tick(at: Double(tick) / 24) }
        var inputs = RollInputs()
        inputs.isRollOpen = true
        inputs.grid = clock
        inputs.now = now
        return inputs
    }

    private let size = CGSize(width: 400, height: 300)

    private func shown(_ labels: RollLabelLayers) -> [CATextLayer] {
        (labels.layer.sublayers ?? []).compactMap { $0 as? CATextLayer }.filter { !$0.isHidden }
    }

    @Test("the texts of a frame: octaves on the keys, beats in an open roll with a clock")
    func set() {
        var inputs = inputs()
        let set = RollLabelSet(inputs, size: size)
        #expect(set.octaves.map(\.text) == ["C3", "C4"] && set.beats.count >= 4)
        inputs.grid = nil
        #expect(RollLabelSet(inputs, size: size).beats.isEmpty)
        inputs = self.inputs()
        inputs.isRollOpen = false
        #expect(RollLabelSet(inputs, size: size).beats.isEmpty)
    }

    @Test("each text has a layer at its place; a text that only moves is not set again")
    func layers() {
        let labels = RollLabelLayers()
        let first = RollLabelSet(inputs(), size: size)
        labels.show(first, dim: 1, size: size, scale: 2)
        let layers = shown(labels)
        #expect(layers.count == first.octaves.count + first.beats.count)
        #expect(Set(layers.map(\.position)) == Set((first.octaves + first.beats).map(\.position)))
        let strings = layers.map { $0.string as? String }
        let moved = RollLabelSet(inputs(now: 12.1), size: size)
        labels.show(moved, dim: 1, size: size, scale: 2)
        #expect(moved != first && shown(labels) == layers && layers.map { $0.string as? String } == strings)
        #expect(layers.allSatisfy { $0.contentsScale == 2 } && labels.layer.bounds.size == size)
    }

    @Test("in a SwiftUI window a text is where it was laid out from the top left")
    func geometry() throws {
        let inputs = inputs()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 500, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(
            rootView: VStack(spacing: 0) {
                Color.clear.frame(height: 70)
                RollView(inputs: { inputs }).frame(width: size.width, height: size.height)
                Spacer(minLength: 0)
            }.frame(width: 500, height: 500)
        )
        window.setContentSize(CGSize(width: 500, height: 500))
        window.layoutIfNeeded()
        func roll(in view: NSView) -> RollNSView? { view as? RollNSView ?? view.subviews.lazy.compactMap(roll).first }
        let content = try #require(window.contentView), view = try #require(roll(in: content))
        view.showLabels()
        let layer = try #require(view.layer), set = RollLabelSet(inputs, size: view.bounds.size)
        let text = try #require(shown(view.labels).first), label = try #require(set.octaves.first)
        #expect(text.string as? String == label.text)
        // By the view, and by the layers.
        let inView = view.convertToLayer(CGPoint(x: label.position.x, y: view.bounds.height - label.position.y))
        let inLayers = text.convert(CGPoint(x: text.bounds.midX, y: text.bounds.midY), to: layer)
        #expect(abs(inView.x - inLayers.x) < 0.5 && abs(inView.y - inLayers.y) < 0.5)
        window.contentViewController = nil
        window.close()
    }

    @Test("what is no longer there is hidden, and dimmed texts are darker")
    func hides() {
        let labels = RollLabelLayers()
        labels.show(RollLabelSet(inputs(), size: size), dim: 1, size: size, scale: 2)
        let bright = shown(labels).map(\.opacity)
        var closed = inputs()
        closed.isRollOpen = false
        labels.show(RollLabelSet(closed, size: size), dim: 0.3, size: size, scale: 2)
        #expect(shown(labels).map { $0.string as? String } == ["C3", "C4"])
        #expect(zip(shown(labels).map(\.opacity), bright).allSatisfy { $0 < $1 })
    }

    @Test("a roll that does not draw does not move its texts")
    func noFrames() {
        let view = RollNSView(inputs: { [self] in inputs() })
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // Live, and scrolled out of sight.
        let scroll = NSScrollView(frame: CGRect(x: 0, y: 0, width: 100, height: 100)), document = NSView(frame: CGRect(x: 0, y: 0, width: 400, height: 2000))
        scroll.documentView = document
        window.contentView?.addSubview(scroll)
        view.frame = CGRect(origin: CGPoint(x: 0, y: 1000), size: size)
        document.addSubview(view)
        view.drawFrame()
        #expect(view.drawnFrames == 0 && shown(view.labels).isEmpty)
        view.showLabels()
        #expect(!shown(view.labels).isEmpty)
    }
}
