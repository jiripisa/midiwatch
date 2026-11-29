import CoreGraphics
import MidiWatchCore

/// One channel's share of a key that sounds on several channels.
public struct KeyStripe: Equatable, Sendable {
    public let channel: ChannelKey
    public let rect: CGRect

    public init(channel: ChannelKey, rect: CGRect) {
        self.channel = channel
        self.rect = rect
    }
}

/// A piano keyboard with the proportions of a real one, laid out in points, origin top left, y down.
///
/// All sizes follow from the width of a white key. A black key covers parts of its neighbours; what is
/// left of them at that end is equally wide for C, D and E, and for F, G, A and B.
///
/// Horizontal (`.rising`): the keys run along the width, low notes on the left, black keys at the top
/// (the side facing the roll). Vertical (`.leftToRight`): the same geometry turned onto the height, low
/// notes at the bottom and black keys at the left (outer) edge.
public struct KeyboardLayout: Equatable, Sendable {
    public static let full88: ClosedRange<UInt8> = 21...108
    public static let full128: ClosedRange<UInt8> = 0...127

    /// No key gets longer, whatever the room.
    public static let maximumKeyLength: CGFloat = 110

    // A white key is 23.5 mm wide, a black one 13.7; they are 150 and 95 mm long.
    static let blackWidth: CGFloat = 13.7 / 23.5
    /// Of a white key, in its widths.
    static let keyLength: CGFloat = 150 / 23.5
    /// Of a black key, in white keys' lengths.
    static let blackLength: CGFloat = 95 / 150

    /// Where each black pitch class begins within an octave, in white keys.
    private static let blackStarts: [CGFloat] = {
        let first = (3 - 2 * blackWidth) / 3, second = (4 - 3 * blackWidth) / 4
        var starts = [CGFloat](repeating: 0, count: 12)
        starts[1] = first
        starts[3] = 2 * first + blackWidth
        starts[6] = 3 + second
        starts[8] = 3 + 2 * second + blackWidth
        starts[10] = 3 + 3 * second + 2 * blackWidth
        return starts
    }()

    /// White keys before each pitch class within an octave.
    private static let whitesBefore: [Int] = [0, 1, 1, 2, 2, 3, 4, 4, 5, 5, 6, 6]

    /// The notes shown, always starting and ending on a white key.
    public let noteRange: ClosedRange<UInt8>
    public let orientation: RollOrientation
    /// Of a white key, with half the gaps beside it.
    public let keyWidth: CGFloat
    public let size: CGSize

    private let firstWhite: Int

    /// A black bound expands outward to the white key next to it.
    public init(range: ClosedRange<UInt8>, keyWidth: CGFloat, orientation: RollOrientation) {
        noteRange = Self.expanded(range)
        self.orientation = orientation
        self.keyWidth = keyWidth
        firstWhite = Self.whiteCount(below: noteRange.lowerBound)
        let along = CGFloat(Self.whiteKeys(in: range)) * keyWidth, across = keyWidth * Self.keyLength
        size = orientation == .rising ? CGSize(width: along, height: across) : CGSize(width: across, height: along)
    }

    private static func expanded(_ range: ClosedRange<UInt8>) -> ClosedRange<UInt8> {
        let low = range.lowerBound, high = range.upperBound
        return (isBlack(low) ? low - 1 : low)...(isBlack(high) ? high + 1 : high)
    }

    /// How many white keys a keyboard of the range has.
    public static func whiteKeys(in range: ClosedRange<UInt8>) -> Int {
        let range = expanded(range)
        return whiteCount(below: range.upperBound) - whiteCount(below: range.lowerBound) + 1
    }

    /// Between two white keys.
    public static func gap(keyWidth: CGFloat) -> CGFloat { min(1, keyWidth * 0.08) }

    public static func isBlack(_ note: UInt8) -> Bool {
        switch note % 12 {
        case 1, 3, 6, 8, 10: true
        default: false
        }
    }

    public func isBlack(_ note: UInt8) -> Bool { Self.isBlack(note) }

    public func contains(_ note: UInt8) -> Bool { noteRange.contains(note) }

    private static func whiteCount(below note: UInt8) -> Int {
        Int(note / 12) * 7 + whitesBefore[Int(note % 12)]
    }

    /// The key's rectangle, or `.zero` for a note outside `noteRange`.
    public func rect(for note: UInt8) -> CGRect {
        guard noteRange.contains(note) else { return .zero }
        let black = Self.isBlack(note)
        let place = black
            ? CGFloat(Int(note / 12) * 7 - firstWhite) + Self.blackStarts[Int(note % 12)]
            : CGFloat(Self.whiteCount(below: note) - firstWhite)
        let along = place * keyWidth, width = black ? keyWidth * Self.blackWidth : keyWidth
        let length = keyWidth * Self.keyLength * (black ? Self.blackLength : 1)
        switch orientation {
        case .rising:
            return CGRect(x: along, y: 0, width: width, height: length)
        case .leftToRight:
            return CGRect(x: 0, y: size.height - along - width, width: length, height: width)
        }
    }

    /// Equal sub-rects of the key's lane, one per distinct channel, ordered by `ChannelKey`
    /// (left to right, or bottom to top on a vertical keyboard).
    public func stripes(for note: UInt8, channels: [ChannelKey]) -> [KeyStripe] {
        stripes(of: rect(for: note), channels: channels)
    }

    /// The same for a part of a key.
    public func stripes(of key: CGRect, channels: [ChannelKey]) -> [KeyStripe] {
        let sorted = Set(channels).sorted()
        guard !sorted.isEmpty else { return [] }
        return sorted.enumerated().map { index, channel in
            KeyStripe(channel: channel, rect: Self.slice(key, index: index, of: sorted.count, orientation: orientation))
        }
    }

    /// The `index`-th of `count` equal parts of a key's lane.
    static func slice(_ key: CGRect, index: Int, of count: Int, orientation: RollOrientation) -> CGRect {
        guard count > 1 else { return key }
        let n = CGFloat(count)
        let i = CGFloat(index)
        switch orientation {
        case .rising:
            return CGRect(x: key.minX + key.width * i / n, y: key.minY, width: key.width / n, height: key.height)
        case .leftToRight:
            // Low channels at the bottom, like low notes.
            return CGRect(x: key.minX, y: key.maxY - key.height * (i + 1) / n, width: key.width, height: key.height / n)
        }
    }
}
