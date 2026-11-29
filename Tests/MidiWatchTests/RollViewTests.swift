import AppKit
import MidiWatchCore
import Observation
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
        let view = RollNSView(inputs: { RollInputs() }, device: nil)
        #expect(message(view) == RollNSView.unavailableMessage)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 200), styleMask: [], backing: .buffered, defer: true)
        window.contentView = view
        #expect(!view.isDrawing)
        window.contentView = nil
    }

    @Test("with a shader that does not compile there is the same message")
    func badShader() {
        #expect(message(RollNSView(inputs: { RollInputs() }, shaders: "no shader")) == RollNSView.unavailableMessage)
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

    /// Shows a window for some seconds, so only when asked for.
    @Test("in a window", .enabled(if: ProcessInfo.processInfo.environment["MIDIWATCH_WINDOW"] != nil))
    func window() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let source = Source()
        let view = RollNSView(inputs: { source.inputs() })
        let window = NSWindow(contentRect: CGRect(x: 40, y: 40, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFrontRegardless()
        func run(_ seconds: Double, moving: Bool = true) {
            let end = Date(timeIntervalSinceNow: seconds)
            while Date() < end {
                if moving { source.now += 0.01 }
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.004))
            }
        }
        run(1)
        print("window: visible \(window.occlusionState.contains(.visible)), \(view.drawnFrames) frames in 1 s, live and moving")
        source.isLive = false
        run(0.3, moving: false)
        var frames = view.drawnFrames
        run(0.5, moving: false)
        print("not live: drawing \(view.isDrawing), \(view.drawnFrames - frames) frames in 0.5 s")
        frames = view.drawnFrames
        source.keys = [sounding(60)]
        run(0.5, moving: false)
        print("a key changed: \(view.drawnFrames - frames) frames, drawing \(view.isDrawing)")
        frames = view.drawnFrames
        window.setContentSize(CGSize(width: 320, height: 220))
        run(0.5, moving: false)
        print("resized: \(view.drawnFrames - frames) frames, drawing \(view.isDrawing)")
        source.isLive = true
        run(0.5)
        print("live again: drawing \(view.isDrawing)")
        window.orderOut(nil)
        run(0.3)
        frames = view.drawnFrames
        run(0.5)
        print("ordered out: drawing \(view.isDrawing), \(view.drawnFrames - frames) frames in 0.5 s")
        window.contentView = nil
    }
}
