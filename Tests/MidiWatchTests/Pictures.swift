import AppKit
import SwiftUI
import Testing
@testable import MidiWatch

/// Pictures of views without a screen, for `MIDIWATCH_PICTURES`, the directory they go to. Materials
/// and the toolbar look different than on a screen.
@MainActor
enum Pictures {

    nonisolated static let directory = ProcessInfo.processInfo.environment["MIDIWATCH_PICTURES"]
        .map { URL(filePath: $0, directoryHint: .isDirectory) }

    /// `size` may leave the height to the view. `prepare` is called with the window before the picture is taken.
    static func write(
        _ view: some View, _ rig: Rig, _ name: String, width: Double, height: Double? = nil,
        prepare: (NSWindow) -> Void = { _ in }
    ) throws {
        let hosting = NSHostingController(rootView: view.environment(rig.model).preferredColorScheme(.dark))
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: width, height: height ?? 100),
            styleMask: [.titled, .resizable, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentViewController = hosting
        let ideal = NSHostingController(
            rootView: view.frame(width: width).fixedSize(horizontal: false, vertical: true).environment(rig.model).preferredColorScheme(.dark)
        )
        let fitting = height ?? Double(ideal.view.fittingSize.height)
        window.setContentSize(CGSize(width: width, height: fitting))
        window.layoutIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.5))
        prepare(window)
        // A view's content only, unless it is the whole window.
        let content = try #require(window.contentView)
        let frame = height == nil ? content : content.superview ?? content
        frame.layoutSubtreeIfNeeded()
        try drawRolls(in: frame, scale: window.backingScaleFactor)
        let bitmap = try #require(frame.bitmapImageRepForCachingDisplay(in: frame.bounds))
        frame.cacheDisplay(in: frame.bounds, to: bitmap)
        let directory = try #require(Self.directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: directory.appending(path: "\(name).png"))
        window.contentViewController = nil
        window.close()
    }

    /// What Metal draws is not in a view's cached display, so it is put there as an image.
    private static func drawRolls(in view: NSView, scale: CGFloat) throws {
        if let roll = view as? RollNSView {
            guard roll.bounds.width > 0, roll.bounds.height > 0 else { return }
            let scene = RollScene(roll.inputs(), size: roll.bounds.size, scale: scale)
            let drawn = try Offscreen().image(scene).nsImage(size: roll.bounds.size)
            roll.showLabels()
            let withLabels = NSImage(size: roll.bounds.size, flipped: false) { rect in
                drawn.draw(in: rect)
                if let context = NSGraphicsContext.current?.cgContext {
                    // `render` takes no notice of the layer's own flipped geometry.
                    context.translateBy(x: 0, y: rect.height)
                    context.scaleBy(x: 1, y: -1)
                    roll.labels.layer.render(in: context)
                }
                return true
            }
            let image = NSImageView(image: withLabels)
            image.imageScaling = .scaleNone
            image.frame = roll.bounds
            roll.addSubview(image)
        } else {
            for subview in view.subviews { try drawRolls(in: subview, scale: scale) }
        }
    }
}
