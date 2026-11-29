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

    // A real piano: white keys 23.5 x 150 mm, black ones 13.7 x 95 mm.
    private static let widths = [2.5, 3.47, 5, 8.19, 12.38, 17.2333, 40] as [CGFloat]

    /// A key's place along the keyboard from its low end, its width and its length.
    private func key(_ note: UInt8, _ k: KeyboardLayout) -> (low: CGFloat, width: CGFloat, length: CGFloat) {
        let rect = k.rect(for: note)
        return k.orientation == .rising
            ? (rect.minX, rect.width, rect.height) : (k.size.height - rect.maxY, rect.height, rect.width)
    }

    private func isClose(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 1e-6 * max(1, abs(b)) }

    @Test("the keys have the proportions of a real piano at every size", arguments: widths, RollOrientation.allCases)
    func proportions(width: CGFloat, orientation: RollOrientation) {
        let k = KeyboardLayout(range: 21...108, keyWidth: width, orientation: orientation)
        for note in k.noteRange {
            let key = key(note, k)
            #expect(isClose(key.width, width * (k.isBlack(note) ? 13.7 / 23.5 : 1)))
            #expect(isClose(key.length, width * (k.isBlack(note) ? 95 : 150) / 23.5))
        }
        let length = 52 * width, across = width * 150 / 23.5
        #expect(isClose(k.size.width, orientation == .rising ? length : across))
        #expect(isClose(k.size.height, orientation == .rising ? across : length))
    }

    @Test("the white keys follow each other without a gap, their black ends equally wide in each group", arguments: widths, RollOrientation.allCases)
    func tails(width: CGFloat, orientation: RollOrientation) {
        let k = KeyboardLayout(range: 48...71, keyWidth: width, orientation: orientation)
        let whites = k.noteRange.filter { !k.isBlack($0) }
        for (index, note) in whites.enumerated() { #expect(isClose(key(note, k).low, CGFloat(index) * width)) }
        for octave in [48, 60] as [UInt8] {
            for (group, tail) in [([0, 1, 2, 3, 4], width - 2 * width * 13.7 / 23.5 / 3), ([5, 6, 7, 8, 9, 10, 11], width - 3 * width * 13.7 / 23.5 / 4)] as [([UInt8], CGFloat)] {
                // Side by side with nothing between them: white tails and black keys.
                var low = key(octave + group[0], k).low
                for step in group {
                    if k.isBlack(octave + step) { #expect(isClose(key(octave + step, k).low, low)) }
                    low += k.isBlack(octave + step) ? key(octave + step, k).width : tail
                }
                let last = key(octave + group.last!, k)
                #expect(isClose(low, last.low + last.width))
            }
        }
    }

    @Test("C# and F# lie left of their boundary, D# and A# right of it by the same, G# on it", arguments: widths, RollOrientation.allCases)
    func offsets(width: CGFloat, orientation: RollOrientation) {
        let k = KeyboardLayout(range: 21...108, keyWidth: width, orientation: orientation)
        // From the boundary between the white keys beside it, in white keys.
        func offset(_ note: UInt8) -> CGFloat {
            let black = key(note, k)
            return (black.low + black.width / 2 - key(note + 1, k).low) / width
        }
        // C#: a tail and half a black key from C's low end.
        #expect(isClose(offset(61), 1 - 2 * 13.7 / 23.5 / 3 + 13.7 / 23.5 / 2 - 1))
        #expect(isClose(offset(66), 1 - 3 * 13.7 / 23.5 / 4 + 13.7 / 23.5 / 2 - 1))
        #expect(offset(61) < -0.09 && offset(66) < -0.14)
        #expect(isClose(offset(63), -offset(61)) && isClose(offset(70), -offset(66)) && abs(offset(68)) < 1e-9)
        for note in [61, 63, 66, 68, 70] as [UInt8] { #expect(abs(offset(note) - offset(note + 24)) < 1e-9) }
        // The lowest key of 88 is A: its A#.
        #expect(isClose(offset(22), offset(70)))
    }

    @Test("black keys are at the far end from the player, which is the top, or the left")
    func blackEnd() {
        let rising = KeyboardLayout(range: 60...71, keyWidth: 10, orientation: .rising)
        #expect(rising.rect(for: 60).minY == 0 && rising.rect(for: 61).minY == 0)
        let sideways = KeyboardLayout(range: 60...71, keyWidth: 10, orientation: .leftToRight)
        #expect(sideways.rect(for: 60).minX == 0 && sideways.rect(for: 61).minX == 0)
        #expect(sideways.rect(for: 60).maxY == 70 && sideways.rect(for: 71).minY == 0, "low notes at the bottom")
    }

    @Test("a range that starts or ends on a black key expands outward to white keys")
    func rangeExpands() {
        #expect(KeyboardLayout(range: 61...70, keyWidth: 10, orientation: .rising).noteRange == 60...71)
        #expect(KeyboardLayout(range: 60...71, keyWidth: 10, orientation: .rising).noteRange == 60...71)
        #expect(KeyboardLayout.whiteKeys(in: 61...70) == 7 && KeyboardLayout.whiteKeys(in: 21...108) == 52)
        #expect(KeyboardLayout.whiteKeys(in: 0...127) == 75)
    }

    @Test("notes outside the range have an empty rect")
    func outside() {
        let k = KeyboardLayout(range: 60...71, keyWidth: 10, orientation: .rising)
        #expect(k.rect(for: 59) == .zero)
        #expect(k.rect(for: 72) == .zero)
    }

    @Test("a key sounding on several channels is cut into equal stripes ordered by channel")
    func stripes() {
        let k = KeyboardLayout(range: 60...71, keyWidth: 10, orientation: .rising)
        let s = k.stripes(for: 60, channels: [ch1, ch0])
        #expect(s.map(\.channel) == [ch0, ch1])
        let length = k.size.height
        #expect(s[0].rect == CGRect(x: 0, y: 0, width: 5, height: length))
        #expect(s[1].rect == CGRect(x: 5, y: 0, width: 5, height: length))
        let three = k.stripes(for: 60, channels: [ch2, ch1, ch0, ch1])
        #expect(three.map(\.channel) == [ch0, ch1, ch2])
        #expect(abs(three[2].rect.minX - 20.0 / 3.0) < 1e-9)
        #expect(k.stripes(for: 60, channels: []).isEmpty)
        #expect(k.stripes(for: 60, channels: [ch0]).map(\.rect) == [k.rect(for: 60)])
    }

    @Test("stripes of a vertical keyboard divide the height")
    func stripesVertical() {
        let k = KeyboardLayout(range: 60...71, keyWidth: 10, orientation: .leftToRight)
        let s = k.stripes(for: 60, channels: [ch0, ch1])
        // Rect of C is y 60...70; the stripes divide that height, the lower channel at the bottom.
        let length = k.size.width
        #expect(s[0].rect == CGRect(x: 0, y: 65, width: length, height: 5))
        #expect(s[1].rect == CGRect(x: 0, y: 60, width: length, height: 5))
    }
}
