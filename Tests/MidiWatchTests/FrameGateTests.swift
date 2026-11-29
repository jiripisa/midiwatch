import CoreGraphics
import Foundation
import Metal
import Synchronization
import Testing
@testable import MidiWatch

@Suite("FrameGate")
struct FrameGateTests {

    @Test("when it is full, the frame is dropped, at once")
    func full() throws {
        let gate = FrameGate(limit: 2)
        let slots = [gate.begin(), gate.begin()]
        #expect(slots.allSatisfy { $0 != nil })
        #expect(gate.inFlight == 2)
        for _ in 0..<5 { #expect(gate.begin() == nil) }
        #expect(gate.inFlight == 2)
    }

    @Test("a slot that ends is free again, in any order")
    func ends() throws {
        let gate = FrameGate(limit: 2)
        let first = try #require(gate.begin()), second = try #require(gate.begin())
        second.end()
        #expect(gate.inFlight == 1)
        let third = try #require(gate.begin())
        #expect(gate.begin() == nil)
        first.end()
        third.end()
        #expect(gate.inFlight == 0)
    }

    @Test("a slot that ends twice frees only itself")
    func endsTwice() throws {
        let gate = FrameGate(limit: 1)
        let first = try #require(gate.begin())
        first.end()
        let second = try #require(gate.begin())
        first.end()
        #expect(gate.begin() == nil)
        _ = second
    }

    @Test("a completion that never comes, as it was thrown away, frees its slot too")
    func thrownAway() {
        let gate = FrameGate(limit: 1)
        do {
            let slot = gate.begin()
            let completion = { slot?.end() }
            _ = completion
        }
        #expect(gate.inFlight == 0)
        #expect(gate.begin() != nil)
    }

    @Test("ends from many threads")
    func threads() {
        let gate = FrameGate(limit: 1000)
        let slots = (0..<1000).compactMap { _ in gate.begin() }
        #expect(slots.count == 1000)
        DispatchQueue.concurrentPerform(iterations: 2000) { slots[$0 / 2].end() }
        #expect(gate.inFlight == 0)
    }
}

@Suite("FramePresenter", .enabled(if: Offscreen.device != nil))
struct FramePresenterTests {

    private let offscreen: Offscreen
    private let scene: RollScene

    init() throws {
        offscreen = try Offscreen()
        var scene = RollScene(size: CGSize(width: 8, height: 8), scale: 1)
        scene.trails = [RectInstance(CGRect(x: 0, y: 0, width: 8, height: 8), color: Theme.accent.linear)]
        self.scene = scene
    }

    /// Nil when none comes within a second.
    private static func outcome(_ presenter: FramePresenter, _ scene: RollScene) async -> FrameOutcome? {
        let result = Outcome()
        presenter.present(scene) { outcome in result.value.withLock { $0 = outcome } }
        for _ in 0..<250 {
            if let outcome = result.value.withLock({ $0 }) { return outcome }
            try? await Task.sleep(for: .milliseconds(4))
        }
        return nil
    }

    private final class Outcome: Sendable {
        let value = Mutex<FrameOutcome?>(nil)
    }

    @Test("draws into the target, shows it, and is done")
    func done() async {
        let texture = Texture(metal: offscreen.texture(for: scene))
        let presenter = FramePresenter(offscreen.renderer) { FrameTarget(texture: texture.metal) { _ in } }
        #expect(await Self.outcome(presenter, scene) == .done)
        var pixel = [UInt8](repeating: 0, count: 4)
        texture.metal.getBytes(&pixel, bytesPerRow: 4, from: MTLRegionMake2D(4, 4, 1, 1), mipmapLevel: 0)
        #expect(Pixel(red: Int(pixel[2]), green: Int(pixel[1]), blue: Int(pixel[0])).isClose(to: Pixel(Theme.accent)))
    }

    @Test("without a target it failed")
    func noTarget() async {
        #expect(await Self.outcome(FramePresenter(offscreen.renderer) { nil }, scene) == .failed)
    }

    @Test("asks for the target on another thread, also from the main one, which goes on meanwhile")
    @MainActor
    func thread() async {
        let wasMain = Mutex<Bool?>(nil), mayGo = DispatchSemaphore(value: 0)
        let presenter = FramePresenter(offscreen.renderer) {
            wasMain.withLock { $0 = Thread.isMainThread }
            _ = mayGo.wait(timeout: .now() + 2)
            return nil
        }
        presenter.present(scene) { _ in }
        // Only now, after `present` returned.
        mayGo.signal()
        mayGo.signal()
        _ = await Self.outcome(presenter, scene)
        #expect(wasMain.withLock { $0 } == false)
    }

    private struct Texture: @unchecked Sendable {
        let metal: any MTLTexture
    }
}
