import Testing
@testable import MidiWatchLayout

@Suite("KnobLayout")
struct KnobLayoutTests {

    @Test("the angle spans 270 degrees with 0.5 at 12 o'clock")
    func angle() {
        #expect(KnobLayout.angle(0) == -135)
        #expect(KnobLayout.angle(0.5) == 0)
        #expect(KnobLayout.angle(1) == 135)
        #expect(KnobLayout.angle(0.25) == -67.5)
    }

    @Test("values outside 0...1 are clamped")
    func clamped() {
        #expect(KnobLayout.angle(-3) == -135)
        #expect(KnobLayout.angle(7) == 135)
        #expect(KnobLayout.angle(.nan) == -135)
    }
}
