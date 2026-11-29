import CoreGraphics
import Testing
import MidiWatchCore
@testable import MidiWatchLayout

@Suite("KeyboardLayout")
struct KeyboardLayoutTests {

    private let ch0 = ChannelKey(group: 0, channel: 0)
    private let ch1 = ChannelKey(group: 0, channel: 1)
    private let ch2 = ChannelKey(group: 1, channel: 0)

    @Test("black keys are the five pitch classes C#, D#, F#, G#, A#")
    func isBlack() {
        let blacks = (60...71).filter { KeyboardLayout.isBlack($0) }
        #expect(blacks == [61, 63, 66, 68, 70])
    }

    @Test("white keys share the length equally, one octave on 70 points gives 10 each")
    func whiteKeysHorizontal() {
        let k = KeyboardLayout(range: 60...71, size: CGSize(width: 70, height: 100), orientation: .rising)
        #expect(k.rect(for: 60) == CGRect(x: 0, y: 0, width: 10, height: 100))
        #expect(k.rect(for: 62) == CGRect(x: 10, y: 0, width: 10, height: 100))
        #expect(k.rect(for: 71) == CGRect(x: 60, y: 0, width: 10, height: 100))
    }

    @Test("a black key is 0.6 of a white wide, 0.62 of the length long and centred on the boundary")
    func blackKeysHorizontal() {
        let k = KeyboardLayout(range: 60...71, size: CGSize(width: 70, height: 100), orientation: .rising)
        #expect(k.rect(for: 61) == CGRect(x: 7, y: 0, width: 6, height: 62))
        #expect(k.rect(for: 63) == CGRect(x: 17, y: 0, width: 6, height: 62))
        // F# sits on the boundary after F (index 3), A# on the one after A (index 5).
        #expect(k.rect(for: 66) == CGRect(x: 37, y: 0, width: 6, height: 62))
        #expect(k.rect(for: 70) == CGRect(x: 57, y: 0, width: 6, height: 62))
    }

    @Test("a range that starts or ends on a black key expands outward to white keys")
    func rangeExpands() {
        let k = KeyboardLayout(range: 61...70, size: CGSize(width: 70, height: 10), orientation: .rising)
        #expect(k.noteRange == 60...71)
        let plain = KeyboardLayout(range: 60...71, size: CGSize(width: 70, height: 10), orientation: .rising)
        #expect(plain.noteRange == 60...71)
    }

    @Test("notes outside the range have an empty rect")
    func outside() {
        let k = KeyboardLayout(range: 60...71, size: CGSize(width: 70, height: 100), orientation: .rising)
        #expect(k.rect(for: 59) == .zero)
        #expect(k.rect(for: 72) == .zero)
    }

    @Test("vertical keys span the height with low notes at the bottom and black keys at the left edge")
    func vertical() {
        let k = KeyboardLayout(range: 60...71, size: CGSize(width: 100, height: 70), orientation: .leftToRight)
        #expect(k.rect(for: 60) == CGRect(x: 0, y: 60, width: 100, height: 10))
        #expect(k.rect(for: 71) == CGRect(x: 0, y: 0, width: 100, height: 10))
        #expect(k.rect(for: 61) == CGRect(x: 0, y: 57, width: 62, height: 6))
    }

    @Test("the 88 and 128 key ranges")
    func fullRanges() {
        #expect(KeyboardLayout.full88 == 21...108)
        #expect(KeyboardLayout.full128 == 0...127)
        #expect(KeyRange.full88.notes(played: nil) == 21...108)
        #expect(KeyRange.full128.notes(played: nil) == 0...127)
        #expect(KeyRange.automatic.notes(played: 60...60) == 60...83)
        #expect(KeyRange.automatic.notes(played: nil) == 48...71)
        let k88 = KeyboardLayout(range: KeyboardLayout.full88, size: CGSize(width: 520, height: 10), orientation: .rising)
        #expect(k88.rect(for: 21).width == 10)  // 52 white keys
        let k128 = KeyboardLayout(range: KeyboardLayout.full128, size: CGSize(width: 750, height: 10), orientation: .rising)
        #expect(k128.noteRange == 0...127)
        #expect(abs(k128.rect(for: 0).width - 10) < 1e-9)  // 75 white keys
    }

    @Test("autoRange rounds to whole octaves and keeps at least two")
    func autoRange() {
        #expect(KeyboardLayout.autoRange(played: nil) == 48...71)
        #expect(KeyboardLayout.autoRange(played: 60...60) == 60...83)
        #expect(KeyboardLayout.autoRange(played: 59...60) == 48...71)
        #expect(KeyboardLayout.autoRange(played: 50...80) == 48...83)
        #expect(KeyboardLayout.autoRange(played: 36...36) == 36...59)
    }

    @Test("autoRange clamps to 0...127 and still gives two octaves")
    func autoRangeEdges() {
        #expect(KeyboardLayout.autoRange(played: 0...3) == 0...23)
        #expect(KeyboardLayout.autoRange(played: 125...127) == 108...127)
        #expect(KeyboardLayout.autoRange(played: 0...127) == 0...127)
    }

    @Test("a key sounding on several channels is cut into equal stripes ordered by channel")
    func stripes() {
        let k = KeyboardLayout(range: 60...71, size: CGSize(width: 70, height: 100), orientation: .rising)
        let s = k.stripes(for: 60, channels: [ch1, ch0])
        #expect(s.map(\.channel) == [ch0, ch1])
        #expect(s[0].rect == CGRect(x: 0, y: 0, width: 5, height: 100))
        #expect(s[1].rect == CGRect(x: 5, y: 0, width: 5, height: 100))
        let three = k.stripes(for: 60, channels: [ch2, ch1, ch0, ch1])
        #expect(three.map(\.channel) == [ch0, ch1, ch2])
        #expect(abs(three[2].rect.minX - 20.0 / 3.0) < 1e-9)
        #expect(k.stripes(for: 60, channels: []).isEmpty)
        #expect(k.stripes(for: 60, channels: [ch0]).map(\.rect) == [k.rect(for: 60)])
    }

    @Test("stripes of a vertical keyboard divide the height")
    func stripesVertical() {
        let k = KeyboardLayout(range: 60...71, size: CGSize(width: 100, height: 70), orientation: .leftToRight)
        let s = k.stripes(for: 60, channels: [ch0, ch1])
        // Rect of C is y 60...70; the stripes divide that height, the lower channel at the bottom.
        #expect(s[0].rect == CGRect(x: 0, y: 65, width: 100, height: 5))
        #expect(s[1].rect == CGRect(x: 0, y: 60, width: 100, height: 5))
    }
}
