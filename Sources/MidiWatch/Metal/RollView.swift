import AppKit
import MidiWatchCore
import Observation
import QuartzCore
import SwiftUI

/// A keyboard, with its roll when that is open.
///
/// `inputs` is asked for every frame, on the main thread. While it is not live and the picture stays
/// the same, nothing is asked or drawn any more, until something observable that `inputs` read
/// changes, SwiftUI updates the view, or its size, scale or visibility changes.
struct RollView: NSViewRepresentable {
    let inputs: @MainActor () -> RollInputs

    func makeNSView(context: Context) -> RollNSView {
        RollNSView(inputs: inputs)
    }

    func updateNSView(_ view: RollNSView, context: Context) {
        view.inputs = inputs
    }

    static func dismantleNSView(_ view: RollNSView, coordinator: ()) {
        view.stop()
    }
}

// MARK: - Pacing

/// Decides in which frames something is drawn, and when no frames are needed.
@MainActor
final class RollPacer {

    /// Setting it ends the pause.
    var inputs: @MainActor () -> RollInputs {
        didSet { wake() }
    }
    /// Nothing can move. `onWake` is called when that ends.
    private(set) var isPaused = false
    var onWake: () -> Void = {}

    private var drawn: RollScene?

    init(inputs: @escaping @MainActor () -> RollInputs) {
        self.inputs = inputs
    }

    /// What to draw in this frame, nil when it is the same as before. A scene counts as drawn only
    /// with `didDraw`, so a dropped frame is tried again.
    func nextFrame(size: CGSize, scale: CGFloat) -> RollScene? {
        let current = inputs()
        let scene = RollScene(current, size: size, scale: scale)
        guard scene == drawn else { return scene }
        // Not live, time stands still: then trails in the window do not move, nor does the grid.
        if !current.isLive { pause() }
        return nil
    }

    func didDraw(_ scene: RollScene) {
        drawn = scene
    }

    /// The picture is gone, as after a change of the size.
    func invalidate() {
        drawn = nil
        wake()
    }

    func wake() {
        guard isPaused else { return }
        isPaused = false
        onWake()
    }

    private func pause() {
        isPaused = true
        withObservationTracking {
            _ = inputs()
        } onChange: { [weak self] in
            // Called before the change.
            Task { @MainActor in self?.wake() }
        }
    }
}

// MARK: - The view

/// Hosts a Metal layer, or a message where there is no Metal.
final class RollNSView: NSView {

    static let unavailableMessage = "Keyboards and rolls cannot be shown, as Metal is not available."
    /// Frames in flight.
    private static let frameLimit = 3

    var inputs: @MainActor () -> RollInputs {
        get { pacer.inputs }
        set { pacer.inputs = newValue }
    }

    private static let windowNotifications = [
        (NSWindow.didChangeOcclusionStateNotification, #selector(visibilityChanged)),
        (NSWindow.didMiniaturizeNotification, #selector(visibilityChanged)),
        (NSWindow.didDeminiaturizeNotification, #selector(visibilityChanged)),
        (NSWindow.didChangeScreenNotification, #selector(screenChanged)),
    ]

    private let pacer: RollPacer
    private let renderer: RollRenderer?
    private let metalLayer = CAMetalLayer()
    private let framesInFlight = DispatchSemaphore(value: frameLimit)
    private var link: CADisplayLink?

    init(
        inputs: @escaping @MainActor () -> RollInputs,
        device: (any MTLDevice)? = MTLCreateSystemDefaultDevice(), shaders: String = Shaders.source
    ) {
        pacer = RollPacer(inputs: inputs)
        renderer = device.flatMap { try? RollRenderer(device: $0, source: shaders) }
        super.init(frame: .zero)
        if renderer != nil, let device {
            hostLayer(device)
            pacer.onWake = { [weak self] in self?.updateLink() }
        } else {
            showMessage()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    /// Frames are coming.
    var isDrawing: Bool { link?.isPaused == false }
    /// How many frames were drawn; for tests.
    private(set) var drawnFrames = 0

    /// Draws nothing more; called when the view is removed.
    func stop() {
        link?.invalidate()
        link = nil
    }

    private func hostLayer(_ device: any MTLDevice) {
        metalLayer.device = device
        metalLayer.pixelFormat = RollRenderer.pixelFormat
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metalLayer.framebufferOnly = true
        metalLayer.isOpaque = true
        metalLayer.maximumDrawableCount = Self.frameLimit
        metalLayer.presentsWithTransaction = false
        // The layer is the view's own, so it is set first.
        layer = metalLayer
        wantsLayer = true
    }

    private func showMessage() {
        let message = NSTextField(wrappingLabelWithString: Self.unavailableMessage)
        message.alignment = .center
        message.textColor = .secondaryLabelColor
        message.translatesAutoresizingMaskIntoConstraints = false
        addSubview(message)
        NSLayoutConstraint.activate([
            message.centerXAnchor.constraint(equalTo: centerXAnchor),
            message.centerYAnchor.constraint(equalTo: centerYAnchor),
            message.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor),
        ])
    }

    // MARK: When to draw

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        stop()
        let center = NotificationCenter.default
        for (name, action) in Self.windowNotifications {
            if let window { center.removeObserver(self, name: name, object: window) }
            if let newWindow { center.addObserver(self, selector: action, name: name, object: newWindow) }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard renderer != nil, window != nil else { return }
        let link = displayLink(target: DisplayLinkTarget(self), selector: #selector(DisplayLinkTarget.frame))
        link.add(to: .main, forMode: .common)
        self.link = link
        updateFrameRate()
        updateDrawableSize()
        updateLink()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateDrawableSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateDrawableSize()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        pacer.invalidate()
    }

    override func viewDidHide() {
        super.viewDidHide()
        updateLink()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        visibilityChanged()
    }

    @objc private func visibilityChanged() {
        // What was drawn before may be gone.
        if isOnScreen { pacer.invalidate() }
        updateLink()
    }

    @objc private func screenChanged() {
        updateFrameRate()
        pacer.invalidate()
    }

    private var isOnScreen: Bool {
        guard let window else { return false }
        return window.occlusionState.contains(.visible) && !window.isMiniaturized && !isHiddenOrHasHiddenAncestor
    }

    private func updateLink() {
        link?.isPaused = pacer.isPaused || !isOnScreen
    }

    private func updateFrameRate() {
        let maximum = Float(max(window?.screen?.maximumFramesPerSecond ?? 60, 30))
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: maximum, preferred: maximum)
    }

    private func updateDrawableSize() {
        guard renderer != nil else { return }
        let scale = window?.backingScaleFactor ?? 1
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        metalLayer.contentsScale = scale
        guard size.width > 0, size.height > 0 else { return }
        metalLayer.drawableSize = size
        pacer.invalidate()
    }

    // MARK: Drawing

    /// Called by the display link.
    func drawFrame() {
        guard let renderer, bounds.width > 0, bounds.height > 0 else { return }
        // Scrolled out of sight. What is not live is drawn all the same, so that it comes to a pause.
        if visibleRect.isEmpty, inputs().isLive { return }
        guard let scene = pacer.nextFrame(size: bounds.size, scale: metalLayer.contentsScale) else {
            return updateLink()
        }
        // Never wait for the GPU: this frame is dropped, the next one shows the same and more.
        guard framesInFlight.wait(timeout: .now()) == .success else { return }
        guard let commandBuffer = renderer.commandQueue.makeCommandBuffer(),
              let drawable = metalLayer.nextDrawable()
        else {
            framesInFlight.signal()
            return
        }
        renderer.draw(scene, into: drawable.texture, commandBuffer: commandBuffer)
        commandBuffer.addCompletedHandler { [framesInFlight] _ in framesInFlight.signal() }
        commandBuffer.present(drawable)
        commandBuffer.commit()
        pacer.didDraw(scene)
        drawnFrames += 1
    }
}

/// A display link keeps its target, and the view its display link.
@MainActor
private final class DisplayLinkTarget: NSObject {

    private weak var view: RollNSView?

    init(_ view: RollNSView) {
        self.view = view
    }

    @objc func frame() {
        view?.drawFrame()
    }
}
