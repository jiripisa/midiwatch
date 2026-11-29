import Testing
@testable import MidiWatchLayout

@Suite("ScrollBack")
struct ScrollBackTests {

    @Test("It goes back until the window begins with the oldest kept message")
    func limit() {
        #expect(ScrollBack.limit(now: 100, oldest: 40, window: 8) == 52)
        #expect(ScrollBack.limit(now: 100, oldest: 95, window: 8) == 0)
        #expect(ScrollBack.limit(now: 100, oldest: nil, window: 8) == 0)
        #expect(ScrollBack.limit(now: 100, oldest: 40, window: 100) == 28, "the roll's own clamp of the window")
    }

    @Test("The offset is kept between 0 and the limit", arguments: [(-3.0, 0.0), (0, 0), (20, 20), (60, 52), (.nan, 0), (.infinity, 52)])
    func clamped(offset: Double, expected: Double) {
        #expect(ScrollBack.clamped(offset, limit: 52) == expected)
        #expect(ScrollBack.clamped(offset, limit: 0) == 0)
    }

    @Test("A drag along the time moves what is under the pointer with it")
    func dragged() {
        #expect(ScrollBack.dragged(from: 10, by: 50, extent: 200, window: 8) == 12)
        #expect(ScrollBack.dragged(from: 10, by: -50, extent: 200, window: 8) == 8)
        #expect(ScrollBack.dragged(from: 10, by: 50, extent: 0, window: 8) == 10)
    }

    @Test("It does not go back before the first note, nor before the oldest kept message")
    func origin() {
        #expect(ScrollBack.limit(now: 100, oldest: 40, origin: 60, window: 8) == 32)
        #expect(ScrollBack.limit(now: 100, oldest: 60, origin: 40, window: 8) == 32)
        #expect(ScrollBack.limit(now: 100, oldest: 10, origin: 95, window: 8) == 0, "all of it fits")
        #expect(ScrollBack.limit(now: 100, oldest: 10, origin: 92, window: 8) == 0)
        #expect(ScrollBack.limit(now: 100, oldest: nil, origin: 40, window: 8) == 0)
    }
}
