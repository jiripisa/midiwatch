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
    /// with `didDraw`, so a dropped frame is tried again; after a failed one, call `invalidate`.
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

/// Hosts a Metal layer, or a message where Metal cannot be used.
final class RollNSView: NSView {

    static let noDeviceMessage = "Keyboards and rolls cannot be shown: there is no Metal device."
    static let pipelineMessage = "Keyboards and rolls cannot be shown: preparing the graphics failed. The system log has the details."
    private static let drawableCount = 3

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
    private let metalLayer = CAMetalLayer()
    let labels = RollLabelLayers()
    /// One drawable is on the screen.
    private let gate = FrameGate(limit: drawableCount - 1)
    private var presenter: FramePresenter?
    private var link: CADisplayLink?

    init(
        inputs: @escaping @MainActor () -> RollInputs,
        renderer: Result<RollRenderer, any Error> = Result { try RollRenderer(device: MTLCreateSystemDefaultDevice()) },
        nextTarget: (@Sendable () -> FrameTarget?)? = nil
    ) {
        pacer = RollPacer(inputs: inputs)
        super.init(frame: .zero)
        switch renderer {
        case .success(let renderer):
            hostLayer(renderer.device)
            presenter = FramePresenter(renderer, nextTarget: nextTarget ?? LayerTargets(layer: metalLayer, onDrawable: FrameLog.shared?.roll()).next)
            pacer.onWake = { [weak self] in self?.updateLink() }
        case .failure(let error):
            showMessage(error as? RollRenderer.Failure == .noDevice ? Self.noDeviceMessage : Self.pipelineMessage)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    /// Frames are coming.
    var isDrawing: Bool { link?.isPaused == false }
    // For tests: the frames that were handed over, those of them that failed, and those not finished.
    private(set) var drawnFrames = 0
    private(set) var failedFrames = 0
    var framesInFlight: Int { gate.inFlight }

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
        metalLayer.maximumDrawableCount = Self.drawableCount
        metalLayer.presentsWithTransaction = false
        // The layer is the view's own, so it is set first.
        layer = metalLayer
        wantsLayer = true
        metalLayer.addSublayer(labels.layer)
    }

    private func showMessage(_ text: String) {
        let message = NSTextField(wrappingLabelWithString: text)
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
        guard presenter != nil, window != nil else { return }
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
        guard presenter != nil else { return }
        let scale = window?.backingScaleFactor ?? 1
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        metalLayer.contentsScale = scale
        guard size.width > 0, size.height > 0 else { return }
        metalLayer.drawableSize = size
        pacer.invalidate()
    }

    // MARK: Drawing

    /// Called by the display link. Waits neither for the GPU nor for a drawable: while those lag behind,
    /// the gate is full and the frame is dropped; the next one shows the same and more.
    func drawFrame() {
        guard let presenter, bounds.width > 0, bounds.height > 0 else { return }
        // Scrolled out of sight. What is not live is drawn all the same, so that it comes to a pause.
        // (The visible part of a view that does not clip can lie outside of it.)
        if visibleRect.intersection(bounds).isEmpty, inputs().isLive { return }
        guard let scene = pacer.nextFrame(size: bounds.size, scale: metalLayer.contentsScale) else {
            return updateLink()
        }
        guard let slot = gate.begin() else { return }
        pacer.didDraw(scene)
        showLabels()
        drawnFrames += 1
        presenter.present(scene) { [weak self] outcome in
            slot.end()
            guard outcome == .failed else { return }
            Task { @MainActor in self?.frameFailed() }
        }
    }

    /// Those of now. They move only when the scene does, with its grid lines.
    func showLabels() {
        let inputs = inputs()
        labels.show(
            RollLabelSet(inputs, size: bounds.size), dim: inputs.dim, size: bounds.size, scale: metalLayer.contentsScale
        )
    }

    /// It is drawn again.
    private func frameFailed() {
        failedFrames += 1
        pacer.invalidate()
    }
}

/// `@unchecked`: drawables may be asked for on any thread.
private final class LayerTargets: @unchecked Sendable {

    private let layer: CAMetalLayer
    /// For the frame log; nil without one.
    private let onDrawable: (@Sendable (any MTLDrawable) -> Void)?

    init(layer: CAMetalLayer, onDrawable: (@Sendable (any MTLDrawable) -> Void)?) {
        self.layer = layer
        self.onDrawable = onDrawable
    }

    func next() -> FrameTarget? {
        layer.nextDrawable().map { drawable in
            onDrawable?(drawable)
            return FrameTarget(texture: drawable.texture) { $0.present(drawable) }
        }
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
