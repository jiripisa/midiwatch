import AppKit
import SwiftUI

/// Runs `action` when the space bar is pressed in the window this view is in.
///
/// Not a menu shortcut: that would take the space bar away from text fields, too.
struct SpaceKey: NSViewRepresentable {

    let action: @MainActor () -> Void

    func makeNSView(context: Context) -> SpaceKeyView { SpaceKeyView(action) }

    func updateNSView(_ view: SpaceKeyView, context: Context) { view.action = action }

    static func dismantleNSView(_ view: SpaceKeyView, coordinator: ()) { view.stop() }

    /// The space bar is left to texts that are edited, and to a control that was reached with the
    /// keyboard. A list is a control as well, but does nothing with it.
    static func isFree(for responder: NSResponder?) -> Bool {
        switch responder {
        case is NSText: false
        case is NSTableView: true
        case is NSControl: false
        default: true
        }
    }
}

final class SpaceKeyView: NSView {

    private static let space: UInt16 = 49

    var action: @MainActor () -> Void
    private var monitor: Any?

    init(_ action: @escaping @MainActor () -> Void) {
        self.action = action
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        guard window != nil else { return }
        // Local event monitors are called on the main thread.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.handles(event) == true } ? nil : event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// Popovers and sheets are windows of their own.
    private func handles(_ event: NSEvent) -> Bool {
        guard event.keyCode == Self.space, let window, event.window === window, window.attachedSheet == nil,
              event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]),
              SpaceKey.isFree(for: window.firstResponder) else { return false }
        if !event.isARepeat { action() }
        return true
    }
}
