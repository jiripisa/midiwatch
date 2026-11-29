import Dispatch
import Metal
import Synchronization

/// Limits how many frames are handed over and not finished. Never waits: a frame that gets no slot
/// is dropped.
final class FrameGate: Sendable {

    private let limit: Int
    private let count = Mutex(0)

    init(limit: Int) {
        self.limit = limit
    }

    var inFlight: Int { count.withLock { $0 } }

    /// Nil when it is full.
    func begin() -> FrameSlot? {
        let isFree = count.withLock { count in
            guard count < limit else { return false }
            count += 1
            return true
        }
        return isFree ? FrameSlot(self) : nil
    }

    fileprivate func free() {
        count.withLock { $0 -= 1 }
    }
}

/// A frame's place in the gate. It is free again once the frame ends, however it does, at the
/// latest when nothing refers to the slot any more.
final class FrameSlot: Sendable {

    private let gate: FrameGate
    private let hasEnded = Mutex(false)

    fileprivate init(_ gate: FrameGate) {
        self.gate = gate
    }

    deinit {
        end()
    }

    func end() {
        let isFirst = hasEnded.withLock { hasEnded in
            defer { hasEnded = true }
            return !hasEnded
        }
        if isFirst { gate.free() }
    }
}

/// How a frame ended.
enum FrameOutcome: Sendable {
    /// The GPU has drawn it; the system shows it, or drops it for a newer one.
    case done
    /// There was nothing to draw into, or the GPU reported an error.
    case failed
}

/// What a frame is drawn into, and how it is shown.
struct FrameTarget {
    let texture: any MTLTexture
    let present: (any MTLCommandBuffer) -> Void
}

/// Draws frames on a queue of its own, in order, as getting a drawable can block for up to a second,
/// and getting a command buffer while the GPU is behind.
final class FramePresenter: Sendable {

    private let renderer: RollRenderer
    private let nextTarget: @Sendable () -> FrameTarget?
    private let queue = DispatchQueue(label: "MidiWatch.roll", qos: .userInteractive, autoreleaseFrequency: .workItem)

    /// `nextTarget` is called on that queue and may wait.
    init(_ renderer: RollRenderer, nextTarget: @escaping @Sendable () -> FrameTarget?) {
        self.renderer = renderer
        self.nextTarget = nextTarget
    }

    /// Returns at once. `completion` is called once, on any thread.
    func present(_ scene: RollScene, completion: @escaping @Sendable (FrameOutcome) -> Void) {
        queue.async { [renderer, nextTarget] in
            guard let target = nextTarget(), let commandBuffer = renderer.commandQueue.makeCommandBuffer() else {
                return completion(.failed)
            }
            renderer.draw(scene, into: target.texture, commandBuffer: commandBuffer)
            commandBuffer.addCompletedHandler { completion($0.status == .error ? .failed : .done) }
            target.present(commandBuffer)
            commandBuffer.commit()
        }
    }
}
