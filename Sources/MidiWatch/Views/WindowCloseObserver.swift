import AppKit
import SwiftUI

/// Calls `onClose` when the window this view is in closes.
struct WindowCloseObserver: NSViewRepresentable {

    let onClose: @MainActor () -> Void

    func makeNSView(context: Context) -> WindowCloseView { WindowCloseView(onClose) }

    func updateNSView(_ view: WindowCloseView, context: Context) { view.onClose = onClose }
}

final class WindowCloseView: NSView {

    var onClose: @MainActor () -> Void

    init(_ onClose: @escaping @MainActor () -> Void) {
        self.onClose = onClose
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        let center = NotificationCenter.default, name = NSWindow.willCloseNotification
        if let window { center.removeObserver(self, name: name, object: window) }
        if let newWindow { center.addObserver(self, selector: #selector(windowCloses), name: name, object: newWindow) }
    }

    @objc private func windowCloses() {
        onClose()
    }
}
