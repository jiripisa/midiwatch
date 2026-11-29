import AppKit
import QuartzCore
import SwiftUI

/// Calls `refresh` each frame while the window can be seen and something can change: while
/// monitoring runs, and until a refresh changed nothing. `refresh` returns whether it did.
struct RefreshLink: NSViewRepresentable {

    let isRunning: Bool
    let refresh: @MainActor () -> Bool

    func makeNSView(context: Context) -> RefreshLinkView { RefreshLinkView(refresh) }

    func updateNSView(_ view: RefreshLinkView, context: Context) {
        view.refresh = refresh
        view.isRunning = isRunning
    }

    static func dismantleNSView(_ view: RefreshLinkView, coordinator: ()) { view.stop() }
}

final class RefreshLinkView: NSView {

    var refresh: @MainActor () -> Bool
    var isRunning = false {
        didSet { wake() }
    }
    private var link: CADisplayLink?

    init(_ refresh: @escaping @MainActor () -> Bool) {
        self.refresh = refresh
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    private static let windowNotifications = [
        NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
        NSWindow.didDeminiaturizeNotification,
    ]

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        stop()
        for name in Self.windowNotifications {
            if let window { NotificationCenter.default.removeObserver(self, name: name, object: window) }
            if let newWindow {
                NotificationCenter.default.addObserver(self, selector: #selector(wake), name: name, object: newWindow)
            }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        let link = displayLink(target: RefreshLinkTarget(self), selector: #selector(RefreshLinkTarget.frame))
        // Fast enough for lamps and knobs; the rolls have links of their own.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
        wake()
    }

    /// Something may have changed, also while the window could not be seen.
    @objc private func wake() {
        link?.isPaused = !isOnScreen
    }

    private var isOnScreen: Bool {
        guard let window else { return false }
        return window.occlusionState.contains(.visible) && !window.isMiniaturized
    }

    fileprivate func frame() {
        if !refresh(), !isRunning { link?.isPaused = true }
    }
}

/// A display link keeps its target, and the view its display link.
@MainActor
private final class RefreshLinkTarget: NSObject {

    private weak var view: RefreshLinkView?

    init(_ view: RefreshLinkView) {
        self.view = view
    }

    @objc func frame() {
        view?.frame()
    }
}
